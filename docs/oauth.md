# OAuth

[Back to README](../README.md)

This page describes the engine's OAuth 2.1 authorization server: what it needs, how a client
connects, its limits, how to turn it off, and how to rate limit it.

- [What you get](#what-you-get)
- [What it needs](#what-it-needs)
- [The flow](#the-flow)
- [Dynamic Client Registration](#dynamic-client-registration)
- [Tokens](#tokens)
- [Turning the server off](#turning-the-server-off)
- [Rate limiting](#rate-limiting)

## What you get

Dynamic Client Registration, a consent screen, PKCE, refresh tokens and the two discovery documents
that clients read to find all of it. It is on by default.

- Clients are public: there is no client secret
  (`token_endpoint_auth_methods_supported: ["none"]`).
- PKCE uses `S256` only.
- Grant types are `authorization_code` and `refresh_token`.

## What it needs

| Setting | Why |
| --- | --- |
| `issuer` | The MCP origin, named in the discovery documents. |
| `admin_origin` | Where the consent screen lives. |
| `current_admin` | Says who is signed in on the consent screen. |
| `sign_in` | Sends an anonymous visitor to sign in. Without it, the consent screen answers 401. |

Draw both route helpers, as in [Routes](routes.md), and run the engine's migrations.

## The flow

1. The client reads `/.well-known/oauth-protected-resource` and
   `/.well-known/oauth-authorization-server` on the MCP origin.
2. It registers with `POST /oauth/register`.
3. It sends the user to `GET /mcp/oauth/authorize` on the admin origin, with `client_id`,
   `redirect_uri`, `code_challenge`, `state` and, to ask for write access, `scope=write`. All but
   `state` and `scope` are required.
4. The signed-in admin approves or denies on the consent screen.
5. It exchanges the code at `POST /oauth/token` with its `client_id` and its `code_verifier`.

The consent screen shows the client's name, the redirect URI and the access requested. A request
without a `scope` is shown, and granted, as read-only. See
[Customising the consent screen](admin-integration.md#customising-the-consent-screen).

With Claude Code, add the server without a header and authenticate from `/mcp`:

```sh
claude mcp add --transport http example-admin https://admin-mcp.example.com/
```

## Dynamic Client Registration

| Field | Rule |
| --- | --- |
| `client_name` | Optional; `default_client_name` otherwise. HTML is stripped. At most 255 characters. |
| `redirect_uris` | Required, at most 5. Each must use `https`, or `http` on a loopback host. |

A registration that breaks a rule answers 400 `invalid_client_metadata`.

The loopback hosts are `localhost`, `127.0.0.1`, `::1` and any `*.localhost` subdomain, which covers
parallel development checkouts on different subdomains. The match is made on the parsed hostname, so
a host such as `localhost.attacker.com` is rejected.

At the consent step, the redirect URI must be one the client registered. For an `http` loopback URI,
only the path and the query have to match: a client that registered `http://localhost:3000/callback`
may use another port or another loopback host, such as `http://127.0.0.1:54321/callback`. A client that
registered no loopback URI cannot use one.

Set `allow_localhost_redirects = false` to refuse new `http` loopback registrations and to compare every
redirect URI exactly.

## Tokens

`POST /oauth/token` requires the `client_id`, and the `code` or the `refresh_token` of its grant type.
Without one of them, the answer is 400 `invalid_request`. A code or a refresh token issued to another
client, or whose admin is [no longer active](authentication.md#taking-access-away), answers 400
`invalid_grant` and stays unspent.

| Token | Lifetime |
| --- | --- |
| Authorization code | 10 minutes, single use. |
| Access token | 1 week. |
| Refresh token | Single use, and valid only as long as the access token it came with. |

Refreshing revokes the old access token and returns a new pair. A client that does not refresh within
the week sends the user through consent again.

There is no revocation endpoint. To cut a token off, call `revoke!` on its
`Administrate::MCP::OAuthAccessToken` row, or reject the admin with
[`admin_active`](authentication.md#taking-access-away).

## Turning the server off

The server does not fit a deployment where something in front of the application already does this.
Cloudflare Access managed OAuth, for instance, serves both discovery documents at its own edge and
points clients at `<team>.cloudflareaccess.com` for authorization, token, registration and
revocation. The engine's endpoints are then unreachable, and advertising them only gives clients a
second, broken answer. Turn the server off:

```ruby
Administrate::MCP.configure do |c|
  c.oauth = false
end
```

With `oauth` set to `false`:

- `Routes.draw_mcp_origin` draws the JSON-RPC endpoint only: no `/.well-known/*`, no
  `/oauth/register`, no `/oauth/token`.
- `Routes.draw_admin_origin` does nothing, so you can leave both calls in place.
- API keys keep working.
- An OAuth token is a bearer token that the engine does not recognise, and goes to
  `identity_fallback` like any other.
- The models and migrations still ship, and the tables are never queried, so an application that
  never ran that migration boots and serves normally.
- `default_client_name` and `allow_localhost_redirects` have nothing to act on.

To authenticate callers at the edge instead, see
[Identity fallback](authentication.md#identity-fallback).

## Rate limiting

Client registration is open to anyone who can reach the MCP origin, so rate limit the OAuth
endpoints. The gem does not depend on rack-attack. If you use it, call
`Administrate::MCP::RackAttack.throttles` from your own initializer.

```ruby
# config/initializers/rack_attack.rb
Administrate::MCP::RackAttack.throttles(host: 'admin-mcp')
```

Requests are counted by the IP that Rails resolves (`action_dispatch.remote_ip`), or the one Rack
reads when Rails has not resolved it. If your application defines `remote_ip` on
`Rack::Attack::Request`, that method is used instead.

`host:` is the MCP host, matched as a substring of the request's host. It registers these throttles:

| Name | Request | Limit |
| --- | --- | --- |
| `mcp_oauth/register/ip` | `POST /oauth/register` on the MCP host | 5 per minute per IP |
| `mcp_oauth/register/ip-day` | `POST /oauth/register` on the MCP host | 50 per day per IP |
| `mcp_oauth/token/ip` | `POST /oauth/token` on the MCP host | 10 per minute per IP |
| `mcp_oauth/authorize/ip` | `GET /mcp/oauth/authorize` | 20 per minute per IP |

The last one is not limited to a host, and matches that fixed path only.
