# Authentication

[Back to README](../README.md)

This page describes how a request is authenticated, how to issue API keys, how to take access away,
and how to authenticate callers that something in front of your application already identified.

- [Order of credentials](#order-of-credentials)
- [API keys](#api-keys)
- [Taking access away](#taking-access-away)
- [OAuth 2.1](#oauth-21)
- [Identity fallback](#identity-fallback)

## Order of credentials

A request is authenticated in this order:

1. an API key: a bearer token that starts with `api_key_token_prefix`;
2. the engine's own OAuth access token, when `oauth` is `true`;
3. `identity_fallback`.

The first credential that the engine recognises settles the call. `identity_fallback` is consulted only
when nothing the engine issued matched: an absent `Authorization` header, or a bearer token that is
neither an API key by prefix nor a row in the OAuth tokens table. A key or token that is recognised
and then fails (revoked, expired, unknown digest) is refused and never reaches the fallback, so a
revoked credential cannot be laundered into an external identity.

The JSON-RPC endpoint authenticates by bearer token only and never reads the session cookie. Hosts
often share a session across sibling subdomains, and a browser signed into the admin UI must not be
able to drive the protocol endpoint.

The HTTP statuses and error codes of a refusal are in [Errors](configuration.md#errors).

## API keys

Create a key and hand the plaintext to its owner once:

```ruby
admin = Administrator.find_by!(email: 'ada@example.com')
token = Administrate::MCP::ApiKey.generate_token
Administrate::MCP::ApiKey.create!(admin:, name: 'Laptop', token_digest: Administrate::MCP::ApiKey.digest_token(token),
                                  token_prefix: token[0, 13])
puts token
```

- Only the SHA-256 digest is stored, with the first 13 characters in `token_prefix`.
- A key is read-only unless `write_access` is `true`.
- `last_used_at` is updated at most once a minute.
- `revoke!` revokes a key.

For a screen that issues and revokes keys, include the
[API key console](admin-integration.md#the-api-key-and-feedback-consoles).

If you are migrating keys issued before you adopted this gem, set `api_key_token_prefix` to the
prefix that those keys already carry. The plaintext cannot be recovered, so after a change of prefix
every existing key stops matching, and its holder needs a new one.

## Taking access away

**A credential outlives the access of the admin who holds it.** Removing someone's admin role, or
deactivating or anonymizing their account, does nothing to a key or a token they already have, and a
tool such as `sidekiq_retries` never consults the authorization adapter. Set `admin_active` so that
every call checks the person, not only the credential:

```ruby
Administrate::MCP.configure do |c|
  c.admin_active = ->(admin) { admin.admin? && admin.deactivated_at.nil? }
  c.write_access_allowed = ->(admin) { AdministratorPolicy.new(admin, admin).mcp_write? }
end
```

| Setting | Asked | When it answers `false` |
| --- | --- | --- |
| `admin_active` | on every call, for API keys, OAuth tokens and fallback identities, and when a client exchanges an authorization code or a refresh token | The call is refused with 401 `inactive_admin`, and the exchange with `invalid_grant`. |
| `write_access_allowed` | on every call | The `write` scope is removed from the call. |

Both answer `true` by default.

A key's `write_access`, a token's scopes and a fallback identity's scopes say what the credential was
granted, not what its admin may do today. So taking write permission away with `write_access_allowed`
also disarms the keys and tokens the admin already holds. Answer it from the same permission that
decides who may create a write-enabled key (`mcp_write_access_allowed?`, see
[Admin integration](admin-integration.md#what-a-host-overrides)).

### Deleted admins

Destroying an admin, as the Destroy button of Administrate does, deletes their API keys, authorization
codes and OAuth tokens in the same transaction. Their stored feedback is kept, without its link to the
key.

`delete`, `delete_all` and raw SQL run no callbacks, so they leave the credentials in the database, and
so does destroying an admin whose class the application does not autoload. The credentials of an admin
whose record is gone are refused anyway, with 401 `inactive_admin` and without asking `admin_active`.

With soft deletion, what happens depends on how it is set up:

| Soft deletion | The admin's credentials |
| --- | --- |
| runs the destroy callbacks | Deleted, and not restored with the admin. |
| hides the record with a default scope | Refused. |
| does neither | **Still accepted**, until `admin_active` refuses the admin. |

For the last one, include the column in your rule:

```ruby
c.admin_active = ->(admin) { admin.deleted_at.nil? }
```

## OAuth 2.1

Clients register themselves, send the user to the consent screen on the admin origin, and exchange
the code with PKCE. See [OAuth](oauth.md) for the flow, the lifetimes and how to turn it off.

## Identity fallback

Some deployments authenticate the caller before the request reaches Rails. Cloudflare Access managed
OAuth is the common case: Access resolves the client's bearer token at its own edge and forwards an
assertion, so the application only ever sees a token that no row of yours matches.
`identity_fallback` is where you turn that assertion into an admin:

```ruby
c.identity_fallback = lambda do |request|
  email = ProxyAssertion.email(request) # your own verification of the assertion
  next nil unless email

  admin = Administrator.find_by(email:)
  unless admin
    raise Administrate::MCP::Authentication::ExternalIdentityError.new(
      "No admin account for #{email}",
      auth_error_type: 'proxy'
    )
  end

  Administrate::MCP::Authentication::Identity.new(admin:, scopes: ['write'])
end
```

The callable receives the request and answers one of:

| Answer | Result |
| --- | --- |
| an `Authentication::Identity` (`admin`, `scopes`) | The call runs as that admin with those scopes. |
| `nil` | The refusal stands. |
| raises `ExternalIdentityError` | "I know who this is and they have no account": 401 with your `auth_error_type` as `X-Auth-Error`, JSON-RPC code `-32001`. |

`admin_active` applies to fallback identities too, and an identity without an `admin` is refused with
401 `inactive_admin`.

### Cloudflare Access

The gem ships a verifier for Cloudflare Access, `Administrate::MCP::CloudflareAccess`, which
implements the contract above. Use it as a template for another provider.

It needs the `jwt` gem, which `administrate-mcp` does not install: add `gem 'jwt', '>= 2.7'` to your
Gemfile.

It answers `call(request)`, so assign it to `identity_fallback` directly, in
`config/initializers/administrate_mcp.rb`. No `to_prepare` wrapper is needed: the class can be
required as soon as the gem is, because it lives in `lib/`, like `Routes` and `RackAttack`.

```ruby
Administrate::MCP.configure do |c|
  c.oauth = false
  c.identity_fallback = Administrate::MCP::CloudflareAccess.new(
    team_domain: -> { ENV.fetch('CLOUDFLARE_ACCESS_TEAM_DOMAIN', nil) },
    audience: -> { ENV.fetch('CLOUDFLARE_ACCESS_MCP_AUD', nil) },
    find_admin: ->(email) { Administrator.find_by(email:) },
    scopes_for: ->(admin) { admin.mcp_write_access? ? ['write'] : [] }
  )
end
```

| Argument | Meaning |
| --- | --- |
| `team_domain` | Your Access team URL. A value or a callable. |
| `audience` | The Access application's audience tag. A value or a callable. |
| `find_admin` | Receives the lowercased email and returns the admin. |
| `scopes_for` | Receives that admin and returns the scopes. None by default. |

What it does:

- reads the `Cf-Access-Jwt-Assertion` header;
- verifies the RS256 signature against the JWKS at `<team_domain>/cdn-cgi/access/certs`;
- checks the issuer and the audience;
- raises `ExternalIdentityError` with `X-Auth-Error: cloudflare_access` when `find_admin` returns no
  admin.

The keys are cached in `Rails.cache` for an hour. An unknown key id, which is what a key rotation
looks like, refetches them at most once a minute, so forged key ids cannot flood Cloudflare through
your server.

Pass lambdas for `team_domain` and `audience`, as above. The object is built once, in an initializer,
and reads both settings again on every call. A plain `ENV.fetch` at construction is read once at
boot: where those variables are set later, or not at all, the object would stay unconfigured and
refuse every request. A lambda also lets a spec change them.

**A blank `team_domain` or `audience` means the verifier accepts nothing.** It returns `nil` for every
assertion without calling Cloudflare. It does not fall through to an unverified assertion, and it
does not skip the audience check. So you can configure it everywhere and enable it per environment. A
typo in the audience variable refuses all callers rather than admitting assertions issued for another
Access application.

Access must be in front of the JSON-RPC origin for this to mean anything: the assertion is
trustworthy only because nothing reaches the application without passing through Access.
