# administrate-mcp

A Rails engine that exposes [Administrate](https://github.com/thoughtbot/administrate) dashboards
over the [Model Context Protocol](https://modelcontextprotocol.io), so an MCP client such as Claude
can list, show and search your admin data, and run the write actions you opt in, with the same
permissions the admin UI enforces.

[![Gem Version](https://img.shields.io/gem/v/administrate-mcp.svg)](https://rubygems.org/gems/administrate-mcp)
[![CI](https://github.com/sorare/administrate-mcp/actions/workflows/ci.yml/badge.svg)](https://github.com/sorare/administrate-mcp/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE.txt)
[![Ruby](https://img.shields.io/badge/ruby-%3E%3D%203.2-CC342D.svg)](administrate-mcp.gemspec)

## Table of contents

- [Why](#why)
- [Features](#features)
- [Demo](#demo)
- [Requirements](#requirements)
- [Installation](#installation)
- [Quick start](#quick-start)
- [Configuration](#configuration)
- [Routes](#routes)
- [Dashboard declarations](#dashboard-declarations)
- [Declaring actions](#declaring-actions)
- [Creating and updating records](#creating-and-updating-records)
- [Presigned uploads](#presigned-uploads)
- [Tool views](#tool-views)
- [Authentication](#authentication)
- [OAuth](#oauth)
- [Improving the server from its own use](#improving-the-server-from-its-own-use)
- [Rate limiting](#rate-limiting)
- [Admin integration](#admin-integration)
- [Development](#development)
- [Security](#security)
- [Contributing](#contributing)
- [Changelog](#changelog)
- [Licence](#licence)

## Why

Administrate dashboards are built for a person clicking through a browser. This gem reads the same
dashboard declarations, the same Pundit policies and the same scoped queries, and publishes them as
MCP tools, so an LLM client can answer questions about your admin data and, where you allow it, act
on it, without a second implementation of your authorization rules. Nothing in the engine knows
about your application; everything host-specific goes through `Administrate::MCP.configure`.

## Features

- Three generic tools built from every Administrate dashboard: `admin_resource_list_resources`,
  `admin_resource_list`, `admin_resource_show`.
- Custom admin actions declared per dashboard with `mcp_action`, all served by one tool,
  `admin_resource_action`, in two calls: a preview that runs nothing, then the run with the
  preview's single-use token. An action without a `run` block goes through its own admin controller
  action, so the controller's policy and logic stay the only logic; one with a `run` block runs the
  block. Gated by the `write` scope (an API key with write access, or an OAuth token granted it) and
  the authorization predicate. A coverage helper lets a spec fail on a new custom route nobody
  decided about. See [Declaring actions](#declaring-actions).
- Create and update through each resource's own Administrate form, opt-in, with
  `admin_resource_write`: a preview that saves nothing and shows the record or the before/after of
  each change, with the name of the record each `belongs_to` points to, then the write with the preview's single-use token. See
  [Creating and updating records](#creating-and-updating-records).
- Presigned uploads for Shrine attachments, opt-in: `uploads_prepare` hands out presigned `POST`
  URLs for one action or write and one attribute, and an action declared with `uploads:`, or
  `admin_resource_write` for an attachment its form sets, takes an `<attribute>_upload_id`. The file's owner, target, expiry, real size
  and real content type are checked on a copy the client cannot overwrite before the action or write runs.
  See [Presigned uploads](docs/uploads.md).
- Tool views, opt-in: MCP Apps clients render list and show results as a browsable table and
  record page, actions as their preview and outcome, and Sidekiq results as a panel, and a host can
  attach views of its own to a tool. The model's text result is unchanged. See [Tool views](docs/tool-views.md).
- Three ways to authenticate a caller: API keys stored as a digest, an external identity provider
  through `identity_fallback` (a Cloudflare Access verifier ships with the gem), and an optional
  built-in OAuth 2.1 server with Dynamic Client Registration, PKCE and refresh tokens, on by default
  and disabled with one setting.
- Pundit-aware authorization by default: reads run through the same `index?` and `show?` predicates
  as the admin UI, so a resource an admin cannot see in the browser is not exposed over MCP either.
- Search, filters and field selection built from the dashboard's own declarations, plus foreign key
  filters that need no declaration at all.
- A feedback tool, `report_mcp_improvement`, so the client can tell you which of your descriptions,
  filters and fields let it down, and you can fix them. See
  [Improving the server from its own use](#improving-the-server-from-its-own-use). The signal is
  always available through `config.on_feedback`; storing it, the dashboard and the clean-up service
  are a batteries-included option a host turns on with `config.persist_feedback`.
- The admin console for its own tables, as two dashboards and two controller concerns you include
  in controllers of your own: issuing an API key, revoking one, and reading the feedback, without
  giving up your base controller, your authentication or your policies.
- Optional Sidekiq introspection tools, `sidekiq_stats` and `sidekiq_retries`, wired to a stats
  provider object you supply.
- No reference to a constant it does not own: field serializers are keyed on class names, dashboards
  opt in per attribute, and every host-specific behaviour is configuration, not a subclass.

## Demo

A `tools/list` call against the JSON-RPC endpoint, authenticated with an API key:

```sh
curl https://admin-mcp.example.com/ \
  -H 'Authorization: Bearer amcp_xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx' \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  -d '{"jsonrpc": "2.0", "method": "tools/list", "id": 1}'
```

returns the generic tools built from your dashboards, plus `admin_resource_action` for a key with
write access once a dashboard declares an `mcp_action`, among them:

```json
{
  "result": {
    "tools": [
      { "name": "admin_resource_list_resources" },
      { "name": "admin_resource_list" },
      { "name": "admin_resource_show" },
      { "name": "report_mcp_improvement" }
    ]
  }
}
```

A `tools/call` against `admin_resource_list`, restricted to three fields:

```json
{
  "jsonrpc": "2.0",
  "method": "tools/call",
  "id": 2,
  "params": {
    "name": "admin_resource_list",
    "arguments": { "resource": "widget", "fields": ["id", "name", "status"] }
  }
}
```

returns columns, rows and pagination metadata built from the dashboard's `COLLECTION_ATTRIBUTES`:

```json
{
  "columns": ["url", "id", "name", "status"],
  "rows": [
    [
      "https://admin.example.com/admin/widgets/1",
      "1",
      "Turbo encabulator",
      "published"
    ],
    [
      "https://admin.example.com/admin/widgets/2",
      "2",
      "Flux capacitor",
      "draft"
    ]
  ],
  "meta": { "page": 1, "per_page": 10, "total_count": 2, "total_pages": 1 }
}
```

## Requirements

- Ruby 3.2 or newer.
- Rails 8.1 or newer.
- Administrate 1.0.0.beta3 or newer, below 2.0 (the search implementation calls methods
  `Administrate::Search` treats as internal, see [Search](docs/dashboards.md#search)).
- PostgreSQL. The migrations create uuid primary keys defaulted with `gen_random_uuid()` and store
  the OAuth `redirect_uris` and `grant_types` as array columns.

## Installation

```ruby
# Gemfile
gem 'administrate-mcp'
```

Copy the migrations and run them. When your admin class is not called `Administrator`, first set
`config.admin_class_name` as in the [Quick start](#quick-start): the migrations read its primary key.

```sh
bundle install
bin/rails administrate_mcp:install:migrations
bin/rails db:migrate
```

The tables are `administrate_mcp_api_keys`, `administrate_mcp_feedbacks`,
`administrate_mcp_oauth_applications`, `administrate_mcp_oauth_access_grants`,
`administrate_mcp_oauth_access_tokens` and `administrate_mcp_upload_batches`. They use uuid primary keys and a column, `admin_id` by
default, that takes the type of your admin table's own primary key (`bigint`, `uuid`, ...). It is indexed but
carries no foreign key constraint, so the engine works with any admin
table. Set `config.admin_foreign_key` before running the migrations if the host's own admin table
already uses a different column name and renaming it is not an option, for example a live
credentials table.

`administrate_mcp_feedbacks` is only needed when `config.persist_feedback` is `true`; leave it
`false`, the default, and the migration ships but the table is never read from or written to.
Likewise, `administrate_mcp_upload_batches` is only used once `config.uploads.enabled` is `true`.

## Quick start

The smallest configuration that works. Save it as `config/initializers/administrate_mcp.rb`; it
must run before the engine's models load, because the `admin` association reads `admin_class_name`
and `admin_foreign_key`:

```ruby
Administrate::MCP.configure do |c|
  c.admin_class_name = 'Administrator'
  c.current_admin = ->(controller) { controller.send(:warden)&.authenticate(scope: :administrator) }
  c.issuer = 'https://admin-mcp.example.com'
  c.admin_origin = 'https://admin.example.com'
end
```

Then draw the routes, split across the MCP origin and the admin origin (see [Routes](#routes) for
why):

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

This draws a full OAuth 2.1 server by default (see [OAuth](#oauth) to turn it off) and grants every
authenticated admin access to every dashboard until you set `c.authorization`. For the full picture,
including hooks, authorization adapters, field serializers and identity fallback, see the reference
sections below.

## Configuration

The full `Configuration` object, the settings table, the authorization adapters, and how to
register, skip or reclassify a field class: [docs/configuration.md](docs/configuration.md). Which
refusals answer HTTP 401 or 403 and which come back as a tool error, and what an adapter or a tool
of your own raises: [Errors](docs/configuration.md#errors).

## Routes

Why the consent screen and the JSON-RPC endpoint are drawn on separate origins, and what each route
helper adds: [docs/routes.md](docs/routes.md).

## Dashboard declarations

`MCP_DESCRIPTION`, `MCP_BASE_SCOPE`, `MCP_SKIPPED_ATTRIBUTES`, `MCP_EXPOSED` and
`COLLECTION_FILTERS`, the constants that turn one dashboard into an MCP resource with its own
readable fields, and the data an action sends back: [docs/dashboards.md](docs/dashboards.md).

## Declaring actions

A dashboard declares the custom admin actions an MCP client may run, such as a button, an upload or
a batch action, with `mcp_action`. Every declared action is served by one tool,
`admin_resource_action`, published to callers granted the `write` scope once at least one dashboard
declares an action. An action no dashboard declares is never run.

An action takes one of two forms:

- **Routed** (no `run` block): the engine runs the admin controller action of the same name, as the
  admin's button would. The controller's own policy, parameters and logic stay the only logic.
- **Custom** (a `run` block): the engine runs the block.

```ruby
class OrderDashboard < Administrate::BaseDashboard
  mcp_action :refund, reversible: false do
    description <<~TEXT
      Refund the order to the card it was paid with, and email the customer.
    TEXT
    param :reason, :string, description: 'Why the order is refunded.', enum: %w[damaged late other]
    param :note, :string, optional: true, description: 'A note for the customer.'
  end

  mcp_action :import_invoices, on: :collection, predicate: :create?, reversible: true do
    description 'Create one invoice per row of a CSV export from the accounting system.'
    param :file, :file, description: 'CSV with one invoice per row.', filename: 'invoices.csv'
    run do |admin:, params:|
      Invoices::Import.call(admin:, csv: params[:file].read)
    end
  end

  mcp_excluded_action :purge, reason: 'Deletes every cancelled order; only done from the admin.'
end
```

### Options

| Option | Default | What it does |
| --- | --- | --- |
| `reversible:` | required | `true` when another action undoes this one. The preview tells the person when nothing does |
| `description` | required | What the action does, as a word in the block or a `description:` option. A heredoc's trailing newline is dropped |
| `on:` | `:member` | `:member` (takes an `id`) or `:collection` (takes none). Only for an action with `run`; a routed action reads it from its route |
| `predicate:`, `pundit:` | `<name>?` | The authorization predicate checked through `config.authorization` |
| `controller:` | the dashboard's controller | The controller path of a routed action, such as `'admin/orders'`, when it is not the controller whose dashboard declares it |
| `uploads:` | `false` | Presigned uploads for attachment attributes, for an action with `run`. See [Presigned uploads](docs/uploads.md) |
| `excluded_envs:` | `[]` | Environment names where the action is neither listed nor run, compared with `config.actions.environment` |

`mcp_excluded_action name, reason:` records a custom route you keep out of the MCP on purpose, with
the reason. It does nothing at run time; the [coverage helper](#keeping-every-custom-route-decided)
reads it.

A dashboard's actions and exclusions are its own: a dashboard that subclasses another does not
inherit them.

### Params

`param name, type, **options` declares one parameter. The tool closes the object, so a parameter
the declaration does not name is refused before anything runs. Each value must have its declared
JSON type, and an array's elements the type of its `items:`: a value of another type, an object
included, is refused rather than converted, so a controller never receives nested params it did not
declare. Only an `:object` param takes an object, with any keys: permit only the keys the action
uses in the controller, as for a form.

| Type | The client sends | A routed action's controller receives | A `run` block receives |
| --- | --- | --- | --- |
| `:string` | a string | the string | the string |
| `:integer`, `:number` | a number | its text, as a form posts it | the number |
| `:boolean` | `true` or `false` | `"true"` or `"false"` | `true` or `false` |
| `:array` | an array, of `items:` | an array of texts | the array |
| `:object` | a JSON object, whose shape the description gives | a nested hash of texts, as a form posts nested fields | the hash |
| `:file` | the text of the file, or `{ "filename": ..., "content": ... }` or `{ "filename": ..., "base64": ... }` | an `ActionDispatch::Http::UploadedFile` | an `ActionDispatch::Http::UploadedFile` |

| Option | What it does |
| --- | --- |
| `description:` | Shown to the client in the action's schema |
| `optional: true` | The parameter may be left out; parameters are required by default |
| `nullable: true` | The parameter takes `null`: its schema type becomes `[type, "null"]`, and an `enum:` includes `null`. A `run` block receives `nil`, and a routed action's controller an empty value, as a form posts a cleared field. A nullable parameter that is not `optional:` must still be given, as a value or `null`. Any other parameter refuses `null`, an `optional:` one included: leave it out instead. Not for `:file` |
| `enum:` | The values the parameter accepts; any other is refused |
| `items:` | The type of an array's elements: `items: :string`, or `items: { type: :string, enum: %w[a b] }`. `items: :file` takes several files |
| `filename:` | For a `:file` parameter, the file name given to a file sent as plain text (`<param>.txt` by default) |
| `schema:` | More JSON Schema for the parameter, such as `{ minimum: 1 }`, `{ format: 'date-time' }`, `{ maxItems: 2 }` or an object's `properties`. It is published to the client and enforced: a value it rejects is refused before anything runs. It cannot redefine the `type`, `description` or `enum` the declaration gives, nor `items` when `items:` is given; `schema: { items: ... }` lets an array hold objects |

`id` and `admin` are reserved and cannot name a parameter.

### Calling an action: preview, then run

The client calls `admin_resource_action` with `resource`, and optionally `action`, `id`, `params`
and `preview_token`.

1. **List.** Without `action`, the tool lists the resource's actions: name, description, whether it
   runs on one record or on the resource, `reversible`, the JSON schema of its params, and
   `allowed`, what `config.authorization` says for this admin (`false` with an `allowed_reason`
   when the adapter cannot decide the predicate, see [Authorization](#authorization)). With an `id`, it lists only the actions on one record.
   Without an `id`, a member action's predicate gets the model class; a predicate that needs a
   record and raises on the class is listed as `allowed: null` with an `allowed_reason`, and the
   other actions are listed as usual. The preview, which takes the `id`, checks it on the record.
2. **Preview.** With `action` and without `preview_token`, nothing runs. The tool checks the target
   (an `id` for a member action, none for a collection action), the params and the authorization,
   and answers what will run:

   ```json
   {
     "status": "preview",
     "environment": "production",
     "resource": "order",
     "action": "refund",
     "description": "Refund the order to the card it was paid with, and email the customer.",
     "record": { "id": "8f1c…", "name": "Order #1042" },
     "params": { "reason": "damaged" },
     "reversible": false,
     "instruction": "Nothing was run. Tell the person what this action does, … No other action undoes this one: say so in the question.",
     "preview_token": "eyJfcmFpbHMi…",
     "expires_in_minutes": 30
   }
   ```

   The instruction tells the client to show the preview and wait for an explicit yes. A text file
   param longer than five lines is shown by its `lines`, `characters` and `first_lines`, and a
   binary one by its `bytes`; the run still receives the whole file.
3. **Run.** The client calls again with the exact same arguments and the `preview_token`. The token
   is signed for this admin, this action and these arguments (the order of the top-level arguments
   may differ, nothing else), expires after `config.actions.preview_ttl`, and runs once: it is
   marked used in `config.actions.token_store` before the action runs. Any change to the arguments
   needs a new preview.

   ```json
   {
     "status": "done",
     "resource": "order",
     "action": "refund",
     "record": { "id": "8f1c…", "name": "Order #1042" },
     "messages": ["Order refunded"]
   }
   ```

   A routed action answers its flash notices as `messages`, the `file` it sends (`filename`,
   `content_type`, `size`, and `content` for a text file up to 20 KB), or the text of the `page` it
   renders: its first and last 2,000 characters, with the count of those left out between them,
   when it is longer. A `run` block answers the `data` of an `ActionResult`; see
   [Returning data from an action](docs/dashboards.md#returning-data-from-an-action).

Every call, previews included, goes through `config.on_tool_call` and `config.instrument` like any
other tool call. A file param reaches `on_tool_call` as its filename and size, not its content.

The `page`, the `file` and the error of a failed action carry what the controller rendered, sent or
raised, as they are: the field filters of the read tools (`MCP_SKIPPED_ATTRIBUTES`, password fields)
do not apply to them. Declare routed actions whose page or file shows data the MCP should not, such
as secrets, with `run` instead, and return only what the client needs.

### Routed actions: what the controller must do

A routed action is found in the host's routes: a route whose action has the declared name, on an
Administrate controller whose dashboard is the dashboard that declares it (or on `controller:`).
The route gives the HTTP method and the path, and a route with an `:id` makes it a member action.

```ruby
# config/routes.rb
namespace :admin do
  resources :orders do
    post :refund, on: :member
  end
end
```

The engine builds the request in memory and hands it to the controller, in the same process:

- on the route's path and method, with `config.actions.host` as the host and `Accept: text/html`;
- with the params as a browser form posts them, and file params as uploaded files;
- with the admin signed in by `config.actions.sign_in`, and no session;
- with `request.env['administrate_mcp.action']` set to `true`, so the controller can tell a request
  from the MCP from one from the browser, for example to record where a decision came from;
- with the log filters of your application (`config.filter_parameters` and `config.filter_redirect`);
- without the CSRF check, for that request only.

The route's constraints are checked against that request before the controller gets it: a route
behind a constraint the request does not meet (a subdomain, an IP list, an `authenticate` block)
answers an error, and nothing runs. The Rack middleware stack does not run, since the request never
goes through it: a check that lives only in a middleware (a rate limit, an IP allowlist, a second
factor kept in the session) does not apply to routed actions. Put such checks in the controller or
in a route constraint. When two controllers of the dashboard route the action, the engine refuses
to pick one: name it with `controller:`.

The engine then reads the response:

| The controller | The tool answers |
| --- | --- |
| sets `flash[:alert]` or `flash[:error]` | a failure, with the messages. The token is spent, since the action may have done part of its work |
| answers a 401 | an authorization error |
| answers any other 4xx or 5xx status | a refusal with the status. The token is spent, since the controller may have done part of its work before answering |
| sends a file (`send_data`, `send_file`, or any non-HTML body) | done, with the file |
| renders an HTML page | done, with the text of its `<main>`, or of its `<body>` |
| redirects, with or without `flash[:notice]` or `flash[:success]` | done, with the notices and the path it redirected to, as `redirected_to` |

So a controller must report a failure with `alert` (or `error`), never with `notice`: a failure
reported as a notice reads as done, and the client tells the person the action worked.
A redirect without any flash also reads as done. If `sign_in` does not sign the admin in where your
controllers look, their authentication redirects to the sign-in page, nothing runs, and the answer
is done with that page as `redirected_to`: check it once, on the first routed action you declare.

```ruby
class Admin::OrdersController < Admin::ApplicationController
  def refund
    authorize requested_resource, :refund?
    result = Orders::Refund.call(order: requested_resource, reason: params.require(:reason), note: params[:note])

    if result.success?
      redirect_to [:admin, requested_resource], notice: 'Order refunded'
    else
      redirect_to [:admin, requested_resource], alert: result.error
    end
  end
end
```

### Actions with a `run` block

The block receives `admin:` and `params:`, and `record:` for a member action, which the engine loads
by id, or by its current FriendlyId slug, from the resource's `MCP_BASE_SCOPE`. Unlike the read
tools, an action never follows slug history: a former slug that now belongs to nothing, or that
another record took over, does not find the record that had it. `params` holds only the declared parameters, with their JSON types, file params as
uploaded files and uploads resolved; read it with symbol or string keys. The block runs with the
declaration as `self`, so call your services by their constant.

Its result decides the answer:

- `false`, as a failed `update` or an aborted `destroy` return, is a failure, with the record's
  validation messages for a member action;
- an Active Record object that was never saved or has errors is a failure, with its validation
  messages;
- a result answering `success? == false` is a failure, with its `error`;
- anything else is done. A collection action answers the record its block returns, when it returns
  a saved one, so the client can act on it.

To send data back, return an `Administrate::MCP::ActionResult`, or any result answering `mcp_data`:
see [Returning data from an action](docs/dashboards.md#returning-data-from-an-action).

### Authorization

- The caller needs the `write` scope: an API key with write access, or an OAuth token granted it.
- An action with `run` is checked through `config.authorization` with its predicate, against the
  record for a member action, or against a new instance of the model for a collection action, as
  Administrate does for `new` and `create`. A refusal is a tool error, at the preview and at the
  run, never an HTTP 403: see [Errors](docs/configuration.md#errors).
- A routed action is authorized by its controller, and by the engine first: it checks the predicate
  through the adapter, against the record or the model class. When the adapter cannot decide it,
  such as `Authorization::Pundit` with a policy that does not define the predicate, the engine
  refuses the action at the preview and at the run, and the listing says `allowed: false` with the
  reason. Define the predicate on the policy, or name the one that decides it with `predicate:`. A
  custom adapter answers `defines?(admin, record_or_class, predicate)` to say which predicates it
  decides.

### Action settings

```ruby
Administrate::MCP.configure do |c|
  # How the admin is signed into the request a routed action's controller gets. Required for routed
  # actions. With Devise, sign the admin into a Warden proxy for the scope your controllers use:
  c.actions.sign_in = lambda do |env, admin|
    env['warden'] = Warden::Proxy.new(env, Warden::Manager.new(nil, &Devise.warden_config)).tap do |warden|
      warden.set_user(admin, scope: :administrator, store: false, run_callbacks: false)
    end
  end

  c.actions.host = 'admin.example.com' # default: the host of admin_origin
  c.actions.token_store = Rails.cache  # default; any store answering write(unless_exist:, expires_in:) and exist?
  c.actions.environment = ENV.fetch('DEPLOY_ENV', Rails.env) # default: Rails.env
  c.actions.preview_ttl = 30 * 60      # seconds; default 30 minutes
end
```

`sign_in` is called with the Rack env of the request and the admin; whatever your controllers read
the current admin from, set it there. Until it is set, running a routed action is refused with a
configuration error, rather than dispatching a request that a sign-in redirect would answer as done.
Previews and actions with `run` do not need it.

The token store must keep its entries and be shared by every process that serves the MCP endpoint,
so that a token used on one cannot run again on another: a cache in memory does for one process
only. Outside development and test, a `MemoryStore` or a `FileStore` fails every run with a
configuration error, and so does a store that keeps nothing, such as `ActiveSupport::Cache::NullStore`,
rather than let a token run twice.

### Excluded environments

`excluded_envs: %w[production]` keeps an action out of the listing and refuses it in those
environments, for an action meant for a staging or test environment only. The environment is
`config.actions.environment`, `Rails.env` by default; set it when several deployments share a Rails
environment. The same name is the `environment` of every preview and result of
`admin_resource_action` and `admin_resource_write`, and the server's `instructions` start with it,
so a client connected to several deployments can tell them apart: give each a distinct name.

### Keeping every custom route decided

`Administrate::MCP::Actions::Coverage` compares your routes with your dashboards. A custom route is a
non-GET route of an Administrate controller whose action is not `create`, `update` or `destroy`,
written `<controller path>#<action>`, such as `admin/orders#refund`. It is decided when the
controller's dashboard declares it with `mcp_action` or excludes it with `mcp_excluded_action`.

A spec in the host application keeps a new custom route from being forgotten:

```ruby
# spec/mcp/admin_actions_coverage_spec.rb
RSpec.describe 'Custom admin actions and the MCP' do
  let(:baseline_path) { Rails.root.join('spec/support/undecided_admin_actions.yml') }
  let(:coverage) { Administrate::MCP::Actions::Coverage.new(baseline: YAML.load_file(baseline_path)) }

  it 'declares or excludes every new custom admin action' do
    expect(coverage.undecided).to be_empty, <<~MESSAGE
      Declare each with mcp_action on its dashboard, or exclude it with mcp_excluded_action and the reason
      it stays in the admin only: #{coverage.undecided.join(', ')}
    MESSAGE
  end

  it 'keeps the baseline to routes still undecided' do
    expect(coverage.stale_baseline).to be_empty, "Remove from #{baseline_path}: #{coverage.stale_baseline.join(', ')}"
  end

  it 'routes every declared action and every exclusion' do
    expect(coverage.unrouted_declarations + coverage.unrouted_exclusions).to be_empty
  end
end
```

The baseline lists the routes still undecided when you add the spec, so it can pass on day one:

```ruby
File.write('spec/support/undecided_admin_actions.yml', Administrate::MCP::Actions::Coverage.new.undecided.to_yaml)
```

Remove an entry once its route is declared or excluded; `stale_baseline` fails until you do.
`unrouted_declarations` names a routed action no route serves (`order#refund`), and
`unrouted_exclusions` an exclusion no route serves, both usually left behind by a renamed or removed
route.

## Creating and updating records

`admin_resource_write` creates and updates records through their Administrate form, in two calls, once
`config.writes.enabled` is set. See [docs/writes.md](docs/writes.md).

## Presigned uploads

How a client uploads a file to a presigned URL and sets it on an attachment through an action or
`admin_resource_write`, the checks on the uploaded file, and the storage it goes to:
[docs/uploads.md](docs/uploads.md).

## Tool views

Interactive views an MCP Apps client renders in place of a tool's text result: a table of records
with paging, sorting, search and association links for `admin_resource_list` and
`admin_resource_show`, a Sidekiq panel, and a base class for views of your own. Off until
`config.tool_views` is set: [docs/tool-views.md](docs/tool-views.md).

## Skills

Agent Skills served next to the tools, through the MCP Skills extension, so every client connected
to the server gets the instructions with the tools they explain. Off until `config.skill_paths` is
set: [docs/skills.md](docs/skills.md).

## Authentication

How a request is authenticated (API key, then OAuth token, then `identity_fallback`), how to issue
and rotate API keys, and the `identity_fallback` recipe for an identity resolved in front of the
application: [docs/authentication.md](docs/authentication.md). A Cloudflare Access verifier ships
with the gem for hosts that run edge-managed OAuth in front of the application:
[docs/authentication.md#identity-fallback](docs/authentication.md#identity-fallback).

## OAuth

The built-in OAuth 2.1 server, what turning it off with `c.oauth = false` changes, and when a host
should: [docs/oauth.md](docs/oauth.md).

## Improving the server from its own use

Every tool here is built from your dashboards: the resource names, the field lists, the filters and
the `MCP_DESCRIPTION` you wrote. The client calling those tools is the one that gets misled when any
of it is wrong, and it is the only party that knows which call it was trying to make. The engine has
no way to detect this on its own: a vague description is not an error, it is a successful call that
returned the wrong thing or a query the caller gave up on.

`report_mcp_improvement` is how the client tells you. Its categories are deliberately not free text.
Each one names a change you make in a dashboard:

| Category | What it points at |
| --- | --- |
| `description` | `MCP_DESCRIPTION` is missing, vague or actively misleading |
| `missing_filter` | the query needed a filter the dashboard does not declare |
| `missing_field` | a field the caller needed is not on the show page |
| `missing_resource` | a dashboard is not exposed, or does not exist |
| `serialization` | a field came back unreadable and needs a serializer registered |
| `missing_view` | a result the person needed to browse, compare or act on would be better as a [tool view](docs/tool-views.md) |
| `write_rejected` | a write tool refused a change the person needed: an attribute missing from the form, a role, an action the admin does not route |
| `write_mismatch` | a write tool previewed or saved something other than what the caller asked for |
| `missing_action` | the person asked for an admin action no tool offers, such as a button, an upload or a batch action |
| `other` | anything the categories above do not cover |

A report arrives with the category, the resource it concerns and the client's own account of what it
wanted, which is most of a change request already. Wire `config.on_feedback` to somewhere your team
will actually read, work through what arrives, and the next caller gets a server that describes
itself better. Turning on `config.persist_feedback` keeps the reports in a table so you can triage a
batch at a time rather than react to each one.

This is the loop the tool exists for. It is worth running deliberately rather than waiting for
complaints: point a client at the server, give it real tasks, and collect what it could not do.

## Rate limiting

The rack-attack throttles recommended for the OAuth endpoints, and the helper that registers them
for you: [docs/oauth.md#rate-limiting](docs/oauth.md#rate-limiting).

## Admin integration

Including the API key and feedback consoles the engine ships, what a host overrides in them,
listing the engine's own tables over the protocol, customising the consent screen, and cleaning up
old feedback: [docs/admin-integration.md](docs/admin-integration.md).

## Development

```sh
bundle install
bundle exec rspec
bundle exec rubocop
```

Needs a reachable PostgreSQL server; the test suite creates its own database on first run. See
[docs/development.md](docs/development.md) for the dummy application and the Postgres environment
variables.

## Security

See [SECURITY.md](SECURITY.md) for how to report a vulnerability.

The JSON-RPC endpoint authenticates by bearer token only. It never falls back to a session cookie,
so a browser signed into the admin UI cannot drive the protocol endpoint. API keys, OAuth access and
refresh tokens, and OAuth authorization codes are all stored as SHA-256 digests, never in plaintext.
The Cloudflare Access verifier fails closed: a blank team domain or audience makes it refuse every
request rather than admit an unverified one. A credential does not outlive the admin who holds it,
because `admin_active` is checked on every call, whether the credential is an API key, an OAuth
token, or an identity resolved through `identity_fallback`.

## Contributing

Bug reports and pull requests are welcome on GitHub. See [CONTRIBUTING.md](CONTRIBUTING.md) for the
development workflow, and [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) for how we expect people to treat
each other in this project's spaces.

## Changelog

See [CHANGELOG.md](CHANGELOG.md) for a history of releases.

## Licence

MIT. See [LICENSE.txt](LICENSE.txt). Copyright Sorare.
