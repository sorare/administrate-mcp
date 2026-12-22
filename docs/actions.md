# Declaring actions

[Back to README](../README.md)

This page is the reference for custom admin actions: how a dashboard declares them with
`mcp_action`, how a client previews and runs them through `admin_resource_action`, and how to keep
every custom admin route decided.

- [The two forms of an action](#the-two-forms-of-an-action)
- [Options](#options)
- [Params](#params)
- [Calling an action: preview, then run](#calling-an-action-preview-then-run)
- [Routed actions](#routed-actions)
- [Actions with a `run` block](#actions-with-a-run-block)
- [Authorization](#authorization)
- [Action settings](#action-settings)
- [Excluded environments](#excluded-environments)
- [Keeping every custom route decided](#keeping-every-custom-route-decided)

## The two forms of an action

A dashboard declares the custom admin actions an MCP client may run, such as a button, an upload or
a batch action. One tool, `admin_resource_action`, serves all of them. An action that no dashboard
declares is never run.

An action takes one of two forms:

- **Routed** (no `run` block): the engine runs the admin controller action of the same name, as the
  admin's button would. The controller's own policy, parameters and logic stay the only logic. It
  needs [`config.actions.sign_in`](#action-settings).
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

`admin_resource_action` is published to callers with the `write` scope, once at least one dashboard
declares an action available in the current environment.

## Options

| Option | Default | What it does |
| --- | --- | --- |
| `reversible:` | required | `true` when another action undoes this one. The preview tells the person when nothing does. |
| `description` | required | What the action does, as a word in the block or a `description:` option. Surrounding whitespace, such as a heredoc's trailing newline, is dropped. |
| `on:` | `:member` | `:member` (takes an `id`) or `:collection` (takes none). Only for an action with `run`; a routed action reads it from its route. |
| `predicate:`, `pundit:` | `<name>?` | The authorization predicate checked through `config.authorization`. |
| `controller:` | the dashboard's controller | The controller path of a routed action, such as `'admin/orders'`, when it is not the controller whose dashboard declares it. |
| `uploads:` | `false` | Presigned uploads for attachment attributes, for an action with `run`. See [Presigned uploads](uploads.md). |
| `excluded_envs:` | `[]` | Environment names where the action is neither listed nor run. See [Excluded environments](#excluded-environments). |

A wrong declaration raises `ArgumentError` when the dashboard class loads. This covers a missing
description, `reversible:` that is not a boolean, `on:` or `uploads:` on a routed action, an action
declared twice and a `mcp_excluded_action` with no reason.

`mcp_excluded_action name, reason:` records a custom route that you keep out of the MCP on purpose.
It does nothing at run time. The [coverage helper](#keeping-every-custom-route-decided) reads it.

A dashboard's actions and exclusions are its own: a dashboard that subclasses another does not
inherit them.

## Params

`param name, type, **options` declares one parameter. `id` and `admin` are reserved names.

The tool closes the params object, so a parameter that the declaration does not name is refused
before anything runs. Each value must have its declared JSON type, and an array's elements the type
of its `items:`. A value of another type, an object included, is refused rather than converted, so a
controller never receives nested params that it did not declare. Only an `:object` param takes an
object, with any keys: in the controller, permit only the keys the action uses, as for a form.

| Type | The client sends | A routed action's controller receives | A `run` block receives |
| --- | --- | --- | --- |
| `:string` | a string | the string | the string |
| `:integer`, `:number` | a number | its text, as a form posts it | the number |
| `:boolean` | `true` or `false` | `"true"` or `"false"` | `true` or `false` |
| `:array` | an array, of `items:` | an array of texts | the array |
| `:object` | a JSON object, whose shape the description gives | a nested hash of texts, as a form posts nested fields | the hash |
| `:file` | the text of the file, or `{ "filename": ..., "content": ... }`, or `{ "filename": ..., "base64": ... }` | an `ActionDispatch::Http::UploadedFile` | an `ActionDispatch::Http::UploadedFile` |

| Option | What it does |
| --- | --- |
| `description:` | Shown to the client in the action's schema. |
| `optional: true` | The parameter may be left out. Parameters are required by default. |
| `nullable: true` | The parameter takes `null`. See below. |
| `enum:` | The values the parameter accepts; any other is refused. |
| `items:` | The type of an array's elements: `items: :string`, or `items: { type: :string, enum: %w[a b] }`. `items: :file` takes several files. |
| `filename:` | For a `:file` parameter, the file name given to a file sent as plain text (`<param>.txt` by default). |
| `schema:` | More JSON Schema for the parameter, published to the client and enforced. See below. |

**`nullable:`** turns the schema type into `[type, "null"]`, and an `enum:` then includes `null`. A
`run` block receives `nil`; a routed action's controller receives an empty value, as a form posts a
cleared field. A nullable parameter that is not `optional:` must still be given, as a value or
`null`. Every other parameter refuses `null`, an `optional:` one included: leave it out instead. A
`:file` parameter cannot be nullable.

**`schema:`** takes keys such as `{ minimum: 1 }`, `{ format: 'date-time' }`, `{ maxItems: 2 }` or an
object's `properties`. A value it rejects is refused before anything runs. It cannot redefine the
`type`, `description` or `enum` that the declaration gives, nor `items` when `items:` is given.
`schema: { items: ... }` lets an array hold objects.

## Calling an action: preview, then run

The client calls `admin_resource_action` with `resource`, and optionally `action`, `id` (an id or
the record's current FriendlyId slug), `params` and `preview_token`.

### 1. List

Without `action`, the tool lists the resource's actions. For each one it gives the name, the
description, whether it runs on one record or on the resource, `reversible`, the JSON schema of its
params, and `allowed`: what `config.authorization` says for this admin. With an `id`, it lists only
the actions on one record.

- `allowed: false` comes with an `allowed_reason` when the adapter cannot decide the predicate. See
  [Authorization](#authorization).
- Without an `id`, a member action's predicate receives the model class. A predicate that needs a
  record and raises on the class is listed as `allowed: null` with an `allowed_reason`, and the
  other actions are listed as usual. The preview, which takes the `id`, checks it on the record.
- A routed action that no route serves is not listed. Previewing it answers an error.

### 2. Preview

With `action` and without `preview_token`, nothing runs. The tool checks the target (an `id` for a
member action, none for a collection action), the params and the authorization, and answers what
will run:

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
  "instruction": "Nothing was run. Tell the person what this action does, … No other action undoes this one: say so in the question. …",
  "preview_token": "eyJfcmFpbHMi…",
  "expires_in_minutes": 30
}
```

The instruction tells the client to show the preview and wait for an explicit yes. A text file
param longer than five lines is shown by its `lines`, `characters` and `first_lines`, and a binary
one by its `bytes`. The run still receives the whole file.

A wrong target or wrong params answer a tool error that carries the action's params schema.

### 3. Run

The client calls again with the exact same arguments and the `preview_token`. The token:

- is signed for this admin, this action and these arguments (the order of the top-level arguments
  may differ, nothing else);
- expires after `config.actions.preview_ttl`;
- runs once: it is marked used in `config.actions.token_store` before the action runs.

Any change to the arguments needs a new preview.

```json
{
  "status": "done",
  "environment": "production",
  "resource": "order",
  "action": "refund",
  "record": { "id": "8f1c…", "name": "Order #1042" },
  "messages": ["Order refunded"]
}
```

What else the answer holds depends on the form of the action:

- A routed action answers its flash notices as `messages`, the path it redirected to as
  `redirected_to`, the `file` it sends, or the text of the `page` it renders. See
  [What the engine reads from the response](#what-the-engine-reads-from-the-response).
- A `run` block answers the `data` of an `ActionResult`. See
  [Returning data from an action](dashboards.md#returning-data-from-an-action).

Every call, previews included, goes through `config.on_tool_call` and `config.instrument`, like any
other tool call. A file param reaches `on_tool_call` as its filename and length, not its content.

The `page`, the `file` and the error of a failed action carry what the controller rendered, sent or
raised, as they are: the field filters of the read tools (`MCP_SKIPPED_ATTRIBUTES`, password fields)
do not apply to them. When a routed action's page or file shows data that the MCP should not, such as
secrets, declare the action with `run` instead and return only what the client needs.

## Routed actions

A routed action is found in the host's routes: a route whose action has the declared name, on an
Administrate controller whose dashboard is the dashboard that declares it (or on `controller:`).
The route gives the HTTP method and the path, and a route with an `:id` makes it a member action.
When two controllers of the dashboard route the action, the engine refuses to pick one: name it with
`controller:`.

```ruby
# config/routes.rb
namespace :admin do
  resources :orders do
    post :refund, on: :member
  end
end
```

### The request the controller receives

The engine builds the request in memory and hands it to the controller, in the same process:

- on the route's path and method, with `config.actions.host` as the host and `Accept: text/html`;
- with the params as a browser form posts them, and file params as uploaded files;
- with the admin signed in by `config.actions.sign_in`, and no session;
- with `request.env['administrate_mcp.action']` set to `true`, so the controller can tell a request
  from the MCP from one from the browser, for example to record where a decision came from;
- with the log filters of your application (`config.filter_parameters` and
  `config.filter_redirect`);
- without the CSRF check, for that request only.

The route's constraints are checked against that request before the controller gets it. A route
behind a constraint that the request does not meet (a subdomain, an IP list, an `authenticate`
block) answers an error, and nothing runs.

The Rack middleware stack does not run, since the request never goes through it. A check that lives
only in a middleware (a rate limit, an IP allowlist, a second factor kept in the session) does not
apply to routed actions. Put such checks in the controller or in a route constraint.

### What the engine reads from the response

| The controller | The tool answers |
| --- | --- |
| sets `flash[:alert]` or `flash[:error]` | A failure, with the messages. The token is spent, since the action may have done part of its work. |
| answers a 401 | A tool error that says the admin's roles do not allow the action. |
| answers any other 4xx or 5xx status | A refusal with the status. The token is spent, since the controller may have done part of its work before answering. |
| sends a file (`send_data`, `send_file`, or any successful non-HTML body) | Done, with the file: `filename`, `content_type`, `size`, and `content` for a text file of at most 20,000 bytes. |
| renders an HTML page | Done, with the text of its `<main>`, or of its `<body>`. A long text keeps its first and last 2,000 characters, with the count of those left out between them. |
| redirects, with or without `flash[:notice]` or `flash[:success]` | Done, with the notices and the path it redirected to. |

So a controller must report a failure with `alert` (or `error`), never with `notice`. A failure
reported as a notice reads as done, and the client tells the person that the action worked. A
redirect without any flash also reads as done.

If `sign_in` does not sign the admin in where your controllers look, their authentication redirects
to the sign-in page, nothing runs, and the answer is done with that page as `redirected_to`. Check
this once, on the first routed action you declare.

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

## Actions with a `run` block

The block receives `admin:` and `params:`, and `record:` for a member action. The engine loads the
record by id, or by its current FriendlyId slug, from the resource's `MCP_BASE_SCOPE` and the
adapter's `scope`. Unlike `admin_resource_show`, an action never follows slug history: a former slug
that now belongs to nothing, or that another record took over, does not find the record that had it.

`params` holds only the declared parameters, with their JSON types, file params as uploaded files and
uploads resolved. Read it with symbol or string keys. The block does not run with the dashboard as
`self`, so call your services by their constant.

The block's result decides the answer:

- `false`, as a failed `update` or an aborted `destroy` returns, is a failure, with the record's
  validation messages for a member action;
- an Active Record object that was never saved, or that has errors, is a failure, with its
  validation messages;
- a result answering `success? == false` is a failure, with its `error`;
- anything else is done. A collection action answers the record its block returns, when it returns a
  saved one, so the client can act on it.

To send data back, return an `Administrate::MCP::ActionResult`, or any result answering `mcp_data`.
See [Returning data from an action](dashboards.md#returning-data-from-an-action).

## Authorization

- The caller needs the `write` scope: an API key with write access, or an OAuth token granted it.
- The `default_required_roles` apply to `admin_resource_action`, as to every tool.
- An action with `run` is checked through `config.authorization` with its predicate, against the
  record for a member action, or against a new instance of the model for a collection action, as
  Administrate does for `new` and `create`.
- A routed action is authorized by the engine first, then by its controller. The engine checks the
  predicate through the adapter, against the record or the model class.
- When the adapter cannot decide a routed action's predicate, such as `Authorization::Pundit` with a
  policy that does not define it, the engine refuses the action at the preview and at the run, and
  the listing says `allowed: false` with the reason. Define the predicate on the policy, or name the
  one that decides it with `predicate:`. A custom adapter answers
  `defines?(admin, record_or_class, predicate)` to say which predicates it decides. A `predicate:`
  that you name is always checked.

A refusal by the predicate is a tool error, at the preview and at the run, never an HTTP 403. A missing
role answers HTTP 403, as for every tool. See [Errors](configuration.md#errors).

## Action settings

These settings live under `config.actions`. `admin_resource_write` uses `sign_in`, `host`,
`token_store`, `environment` and `preview_ttl` too.

```ruby
Administrate::MCP.configure do |c|
  # With Devise, sign the admin into a Warden proxy for the scope your controllers use:
  c.actions.sign_in = lambda do |env, admin|
    env['warden'] = Warden::Proxy.new(env, Warden::Manager.new(nil, &Devise.warden_config)).tap do |warden|
      warden.set_user(admin, scope: :administrator, store: false, run_callbacks: false)
    end
  end

  c.actions.host = 'admin.example.com'
  c.actions.token_store = Rails.cache
  c.actions.environment = ENV.fetch('DEPLOY_ENV', Rails.env)
  c.actions.preview_ttl = 30 * 60
end
```

| Setting | Default | Meaning |
| --- | --- | --- |
| `sign_in` | `nil` | Called with the Rack env of the request and the admin; set there whatever your controllers read the current admin from. Required for routed actions and for writes. |
| `host` | the host of `admin_origin` | Host the in-memory request names. A value or a callable. |
| `token_store` | `Rails.cache` | Remembers used preview tokens. Any store answering `write(unless_exist:, expires_in:)`, `exist?` and `delete`. |
| `environment` | `Rails.env` | Name of this deployment. A value or a callable. |
| `preview_ttl` | 30 minutes | How long a preview token is valid, in seconds. |

Until `sign_in` is set, running a routed action is refused with a configuration error, rather than
dispatching a request that a sign-in redirect would answer as done. Previews and actions with `run`
do not need it.

The token store must keep its entries and be shared by every process that serves the MCP endpoint,
so that a token used on one process cannot run again on another. Outside development and test, a
`MemoryStore` or a `FileStore` fails every run with a configuration error. So does a store that
keeps nothing, such as `ActiveSupport::Cache::NullStore`, rather than let a token run twice.

## Excluded environments

`excluded_envs: %w[production]` keeps an action out of the listing and refuses it in those
environments, for an action meant for a staging or test environment only.

The environment is `config.actions.environment`, `Rails.env` by default. Set it when several
deployments share a Rails environment. The same name is the `environment` of every preview and result
of `admin_resource_action` and `admin_resource_write`, and the server's `instructions` start with a
sentence that names it. A client connected to several deployments can then tell them apart: give
each a distinct name.

## Keeping every custom route decided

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
`unrouted_declarations` names a routed action that no route serves (`order#refund`), and
`unrouted_exclusions` an exclusion that no route serves. A renamed or removed route usually leaves
both behind.
