# administrate-mcp

Ask your admin panel questions from an MCP client such as Claude. This Rails engine exposes your
[Administrate](https://github.com/thoughtbot/administrate) dashboards over the
[Model Context Protocol](https://modelcontextprotocol.io). Clients can list, search and show records,
and run only the write actions you opt in, with your admin UI's authorization rules.

[![Gem Version](https://img.shields.io/gem/v/administrate-mcp.svg)](https://rubygems.org/gems/administrate-mcp)
[![CI](https://github.com/sorare/administrate-mcp/actions/workflows/ci.yml/badge.svg)](https://github.com/sorare/administrate-mcp/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE.txt)
[![Ruby](https://img.shields.io/badge/ruby-%3E%3D%203.2-CC342D.svg)](administrate-mcp.gemspec)

[What it looks like](#what-it-looks-like) · [Features](#features) ·
[What is exposed](#what-is-exposed) · [Quick start](#quick-start) ·
[Declaring actions](#declaring-actions) · [Documentation](#documentation) · [Security](#security)

## What it looks like

An illustrative exchange, for an application with an `Order` dashboard. You ask:

> Which unpaid orders came in most recently?

The client calls a tool. `unpaid` is a filter that the dashboard declares:

```json
{ "name": "admin_resource_list",
  "arguments": { "resource": "order", "filters": { "unpaid": true }, "sort": "created_at",
                 "fields": ["id", "total_cents", "created_at"] } }
```

The server answers with rows, each with a link to the record in your admin:

```json
{
  "columns": ["url", "id", "total_cents", "created_at"],
  "rows": [
    ["https://admin.example.com/admin/orders/1042", 1042, 8950, "2026-03-14T16:04:00Z"],
    ["https://admin.example.com/admin/orders/1037", 1037, 2400, "2026-03-12T09:31:00Z"]
  ],
  "meta": { "page": 1, "per_page": 10, "total_count": 2, "total_pages": 1 }
}
```

And the client replies: "Two orders are unpaid. The latest is order 1042, placed on 14 March."

You write no tool per model and no second set of permissions: the gem reads your dashboards, your
Pundit policies and your scoped queries. It references no constant of your application; anything
specific goes through `Administrate::MCP.configure` and your dashboards.

## Features

**Read**

- [Catalog, search, filters, sorting and record pages](docs/tools.md) for every dashboard.
- [Sidekiq retries and stats](docs/tools.md#sidekiq-tools), when your application uses Sidekiq.

**Write, opt-in**

- [Custom admin actions](#declaring-actions) declared with `mcp_action`, previewed before they run.
- [Create and update](docs/writes.md) through each resource's own Administrate form.
- [Presigned uploads](docs/uploads.md) for Shrine attachments.

**Access**

- [API keys](docs/authentication.md#api-keys), or a built-in [OAuth 2.1 server](docs/oauth.md).
- [An identity provider in front of your application](docs/authentication.md#identity-fallback). A
  Cloudflare Access verifier ships with the gem.
- [Authorization](docs/configuration.md#authorization-adapters) through your Pundit policies when
  Pundit is loaded.
- [Admin consoles](docs/admin-integration.md) for API keys and feedback.

**Extend**

- [Tools of your own](docs/custom-tools.md), with the same authentication and audit.
- [Skills](docs/skills.md) served next to the tools, and [tool views](docs/tool-views.md) for MCP Apps
  clients (both opt-in).
- [Feedback](docs/feedback.md) from the client about your descriptions, filters and fields.

## What is exposed

| Tools | Available |
| --- | --- |
| List resources, list and search records, show records | By default. |
| `report_mcp_improvement` (feedback, changes none of your records) | By default. |
| `sidekiq_retries`, `sidekiq_stats` | When Sidekiq is loaded; `sidekiq_stats` also needs `config.sidekiq_stats_provider` ([details](docs/tools.md#which-tools-are-published)). No policy applies, only roles. |
| `admin_resource_action` | When a dashboard declares an action. Needs the `write` scope. |
| `admin_resource_write` | When `config.writes.enabled` is `true`. Needs the `write` scope. |
| `uploads_prepare` | When uploads are enabled. Needs the `write` scope. |

API keys are read-only unless you create them with write access. Check these defaults before you
connect real data:

- Every dashboard in `app/dashboards` is exposed, with its show page attributes except password
  fields. [Dashboard declarations](docs/dashboards.md) such as `MCP_EXPOSED = false` and
  `MCP_SKIPPED_ATTRIBUTES` hide more. Others describe a resource, add filters or change its scope.
- **Without Pundit, every authenticated admin can read every exposed dashboard** until you set
  `config.authorization`.
- The OAuth server is on. [Turn it off](docs/oauth.md#turning-the-server-off) if you do not need it.

## Requirements

- Ruby 3.2 or newer.
- Rails 8.1 or newer.
- Administrate 1.0.0.beta3 or newer, below 2.0. Search calls methods that `Administrate::Search`
  treats as internal (see [Search](docs/tools.md#search)).
- PostgreSQL. The migrations create uuid primary keys defaulted with `gen_random_uuid()` and store
  the OAuth `redirect_uris` and `grant_types` as array columns.

## Quick start

The example uses Devise and two subdomains: `admin.example.com` for your admin UI and
`admin-mcp.example.com` for the MCP server. The MCP endpoint is `/`, so give it a host name of its
own (see [Routes](docs/routes.md)).

To try it on your machine, set `config.action_dispatch.tld_length = 0` in
`config/environments/development.rb`, so that Rails reads a subdomain in `admin-mcp.localhost`. Then
replace the two origins with `http://admin-mcp.localhost:3000` and `http://admin.localhost:3000`.

### 1. Add the gem

```ruby
# Gemfile
gem 'administrate-mcp'
```

```sh
bundle install
```

### 2. Configure

Do this before the migrations, which read the admin settings.

```ruby
# config/initializers/administrate_mcp.rb
Administrate::MCP.configure do |c|
  c.admin_class_name = 'Administrator'
  c.current_admin = ->(controller) { controller.send(:warden)&.authenticate(scope: :administrator) }
  c.admin_active = ->(admin) { admin.deactivated_at.nil? }
  c.issuer = 'https://admin-mcp.example.com'
  c.admin_origin = 'https://admin.example.com'
end
```

Set `admin_active` to your own rule. By default it accepts every admin whose record exists, so a key
or token keeps working after its owner is deactivated or loses their admin role. See
[Taking access away](docs/authentication.md#taking-access-away).

### 3. Run the migrations

```sh
bin/rails administrate_mcp:install:migrations
bin/rails db:migrate
```

This creates tables prefixed `administrate_mcp_`: `api_keys`; `oauth_applications`,
`oauth_access_grants` and `oauth_access_tokens` for the OAuth server; `feedbacks`, used only when
`config.persist_feedback` is `true`; and `upload_batches`, used only when `config.uploads.enabled` is
`true`. They use uuid primary keys. The column for the owning admin, `admin_id` by default, takes the
type of your admin table's primary key (`bigint`, `uuid`, ...). It is indexed but has no foreign key,
so any admin table works. If a table of yours that the engine takes over already uses another column
name, set `config.admin_foreign_key` before you migrate.

### 4. Draw the routes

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

This draws the MCP endpoint and the OAuth server. Restart your application, then check that the
endpoint answers. Without a token, expect a 401 with `Missing Authorization header`:

```sh
curl -i -X POST https://admin-mcp.example.com/
```

### 5. Create an API key

In `bin/rails console`:

```ruby
admin = Administrator.find_by!(email: 'ada@example.com')
token = Administrate::MCP::ApiKey.generate_token
Administrate::MCP::ApiKey.create!(admin:, name: 'Laptop', token_digest: Administrate::MCP::ApiKey.digest_token(token),
                                  token_prefix: token[0, 13])
puts token
```

The key is read-only. Only its digest is stored, so copy the token now. To issue keys from your
admin UI, add the [API key console](docs/admin-integration.md#the-api-key-and-feedback-consoles).

### 6. Call the server

Ask which resources this admin can list:

```sh
export MCP_TOKEN=amcp_...

curl https://admin-mcp.example.com/ \
  -H "Authorization: Bearer $MCP_TOKEN" \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  -d '{"jsonrpc": "2.0", "method": "tools/call", "id": 1,
       "params": {"name": "admin_resource_list_resources", "arguments": {}}}'
```

The result is JSON, as a string in `result.content[0].text`: an array with the `name` of each resource,
and its `description` when the dashboard has one. With Pundit, a resource is listed only if its
policy allows `index?`, and `admin_resource_show` also needs `show?`.

### 7. Connect a client

With Claude Code:

```sh
claude mcp add --transport http example-admin https://admin-mcp.example.com/ \
  --header "Authorization: Bearer $MCP_TOKEN"
```

Then ask it which admin resources it can see. `tools/list` shows
[which tools](docs/tools.md#which-tools-are-published) the key gets. Other clients that speak
Streamable HTTP take the same URL and header.

A client that supports [OAuth](docs/oauth.md#the-flow) needs only the URL. For that, also set
[`config.sign_in`](docs/oauth.md#what-it-needs), or an admin who is not signed in gets a 401 on the
consent screen.

## Declaring actions

A dashboard declares the custom admin actions a client may run with `mcp_action`. They are all served
by one tool, `admin_resource_action`, for callers with the `write` scope (for an API key,
`write_access: true`): a preview that runs nothing, then the run with the preview's single-use token.
An action that no dashboard declares is never run.

Without a `run` block, the engine runs the admin controller action of the same name, so its policy
and logic stay the only logic. This needs [`config.actions.sign_in`](docs/actions.md#action-settings).
With a `run` block, it runs the block:

```ruby
class OrderDashboard < Administrate::BaseDashboard
  mcp_action :import_invoices, on: :collection, predicate: :create?, reversible: true do
    description 'Create one invoice per row of a CSV export from the accounting system.'
    param :file, :file, description: 'CSV with one invoice per row.', filename: 'invoices.csv'
    run do |admin:, params:|
      Invoices::Import.call(admin:, csv: params[:file].read)
    end
  end
end
```

The full reference covers the options, params, routed controllers, settings and the coverage spec:
[docs/actions.md](docs/actions.md).

## Documentation

- Setup: [Configuration](docs/configuration.md), [Routes](docs/routes.md),
  [Authentication](docs/authentication.md), [OAuth](docs/oauth.md),
  [Admin integration](docs/admin-integration.md).
- Tools: [Built-in tools](docs/tools.md), [Dashboard declarations](docs/dashboards.md),
  [Declaring actions](docs/actions.md), [Creating and updating records](docs/writes.md),
  [Presigned uploads](docs/uploads.md), [Feedback](docs/feedback.md).
- Extending: [Writing your own tool](docs/custom-tools.md), [Skills](docs/skills.md),
  [Tool views](docs/tool-views.md).

## Security

- The JSON-RPC endpoint authenticates by bearer token only. It never falls back to a session cookie,
  so a browser signed into the admin UI cannot drive it.
- API keys, OAuth access and refresh tokens and OAuth authorization codes are stored as SHA-256
  digests, never in plaintext.
- A recognised credential that fails (revoked, expired) never falls back to `identity_fallback`.
- `admin_active` is checked on every call, for API keys, OAuth tokens and fallback identities. Until
  you set it, it accepts every admin whose record exists. A credential whose admin was deleted is
  always refused.
- The Cloudflare Access verifier fails closed: with a blank team domain or audience it refuses every
  request rather than admit an unverified one.
- Client registration is open, so [rate limit the OAuth endpoints](docs/oauth.md#rate-limiting).

To report a vulnerability, see [SECURITY.md](SECURITY.md).

## Contributing

Bug reports and pull requests are welcome on GitHub. See [CONTRIBUTING.md](CONTRIBUTING.md) for the
development workflow, and [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) for how we expect people to treat
each other in this project's spaces. To run the tests, see [docs/development.md](docs/development.md).

## Changelog

See [CHANGELOG.md](CHANGELOG.md) for a history of releases.

## Licence

MIT. See [LICENSE.txt](LICENSE.txt). Copyright Sorare.
