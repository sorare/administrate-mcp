# Routes

[Back to README](../README.md)

This page explains why the engine's routes are split across two origins and what each route helper
draws.

## Two origins

The consent screen must be served on the admin origin, where the admin's session lives. The JSON-RPC
and metadata endpoints live on a dedicated MCP origin. Draw each set inside your own constraints:

```ruby
# config/routes.rb
Rails.application.routes.draw do
  constraints ->(request) { request.subdomain == 'admin-mcp' } do
    Administrate::MCP::Routes.draw_mcp_origin(self)
  end

  constraints subdomain: 'admin' do
    Administrate::MCP::Routes.draw_admin_origin(self)
  end
end
```

These constraints are also what restricts the host names that reach the JSON-RPC endpoint.

## What each helper draws

| Helper | Routes |
| --- | --- |
| `draw_mcp_origin` | `GET /.well-known/oauth-protected-resource`, `GET /.well-known/oauth-authorization-server`, `POST /oauth/register`, `POST /oauth/token`, and the JSON-RPC endpoint at `/` (`GET`, `POST`, `DELETE`). |
| `draw_admin_origin` | `GET` and `POST /mcp/oauth/authorize`. |

With `config.oauth` set to `false`, only the JSON-RPC endpoint is drawn. See
[OAuth](oauth.md#turning-the-server-off).

## Keep the default paths

The discovery documents name the endpoints as fixed absolute paths: `/oauth/token`,
`/oauth/register`, `/`, and `<admin_origin>/mcp/oauth/authorize`. The rate limit on the consent
screen uses that authorize path too.

- `draw_admin_origin` takes a `path:`, but the discovery document and the rate limit do not follow it.
  Keep the default, unless you route `/mcp/oauth/authorize` to the new path yourself.
- Both sets must sit at the root of their origin. Do not mount the engine under a prefix: it would
  advertise paths that do not answer.
- Mounting the engine also draws the consent screen at `/oauth/authorize`, not at the advertised
  path, so OAuth does not work that way.
- To serve everything on a single origin, call both helpers on that origin.
