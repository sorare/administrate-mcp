# Configuration

[Back to README](../README.md)

This page lists every setting of the engine, describes the authorization adapters and the errors, and
shows how to serialize field classes of your own.

- [The initializer](#the-initializer)
- [Settings](#settings)
- [Authorization adapters](#authorization-adapters)
- [Errors](#errors)
- [Serializing your own field classes](#serializing-your-own-field-classes)

## The initializer

Configure the engine in `config/initializers/administrate_mcp.rb`. It must run before the engine's
models load, because the `admin` association reads `admin_class_name` and `admin_foreign_key`. It
must also exist before you run the migrations, which read `admin_class_name`, `admin_foreign_key` and
`admin_foreign_key_type`.

A fuller example than the [quick start](../README.md#quick-start):

```ruby
Administrate::MCP.configure do |c|
  c.server_name = 'example_admin'
  c.server_version = '1.0.0'

  c.admin_class_name = 'Administrator'
  c.current_admin = ->(controller) { controller.send(:warden)&.authenticate(scope: :administrator) }
  c.admin_active = ->(admin) { admin.admin? && admin.deactivated_at.nil? }
  c.write_access_allowed = ->(admin) { AdministratorPolicy.new(admin, admin).mcp_write? }
  c.sign_in = lambda do |controller|
    controller.send(:store_location_for, :administrator, controller.request.fullpath)
    controller.redirect_to(controller.main_app.new_administrator_session_path)
  end

  # Also called without a request, when the engine builds a record URL outside a request cycle.
  c.issuer = ->(request) { request&.subdomain == 'admin-mcp' ? request.base_url : 'https://admin-mcp.example.com' }
  c.admin_origin = ->(request) { request&.subdomain == 'admin' ? request.base_url : 'https://admin.example.com' }
  c.admin_url_options = { subdomain: 'admin' }

  c.authorization = Administrate::MCP::Authorization::Pundit.new
  c.default_required_roles = [:full_access]

  c.tool_paths = [Rails.root.join('app/mcp_tools')]

  c.instrument = lambda do |tool_name:, admin:, &block|
    ActiveSupport::Notifications.instrument('mcp_tool.example', tool: tool_name) { block.call }
  end
  c.on_tool_call = lambda do |tool_name:, admin:, arguments:, scopes:|
    AuditLog.create!(admin_id: admin.id, tool: tool_name, arguments:)
  end
  c.persist_feedback = true
  c.on_feedback = ->(report) { Rails.logger.info("MCP feedback: #{report.category}") }
end
```

## Settings

### Server identity

| Name | Default | Meaning |
| --- | --- | --- |
| `server_name` | `'administrate_mcp'` | Name reported in the MCP handshake. |
| `server_version` | the gem version | Version reported in the handshake. |
| `instructions` | `nil` | Text, or a callable returning it, added after the engine's own server `instructions`. |

### Origins and record URLs

| Name | Default | Meaning |
| --- | --- | --- |
| `issuer` | `nil` | MCP origin. A String, or a proc taking the request. |
| `admin_origin` | `nil` | Admin origin, where the consent screen lives. A String or a proc. |
| `admin_route_namespace` | `:admin` | Namespace that record URLs are built from. |
| `admin_url_options` | `{}` | Options passed to `polymorphic_url`. Without a `:host`, host, protocol and port come from `admin_origin`. |

A proc can receive `nil`, when there is no request.

### Authentication

| Name | Default | Meaning |
| --- | --- | --- |
| `current_admin` | returns `nil` | Proc taking a controller, returning the signed-in admin. The OAuth consent screen and the API key console call it. |
| `sign_in` | `nil` (renders 401) | Proc taking the OAuth controller, sending an anonymous visitor to sign in. |
| `admin_active` | returns `true` | Proc taking the authenticated admin. `false` refuses the call with 401 `inactive_admin`. An admin whose record is gone is always refused, without calling it. |
| `write_access_allowed` | returns `true` | Proc taking the authenticated admin. `false` removes the `write` scope from the call. |
| `identity_fallback` | returns `nil` | Proc taking the request, returning an `Authentication::Identity` or `nil`. |
| `api_key_token_prefix` | `'amcp_'` | Prefix that marks a bearer token as an API key. A blank prefix raises `ArgumentError`. |

See [Authentication](authentication.md).

### OAuth server

| Name | Default | Meaning |
| --- | --- | --- |
| `oauth` | `true` | Whether the engine serves its own OAuth 2.1 server. |
| `allow_localhost_redirects` | `true` | Whether loopback redirect URIs are accepted. |
| `default_client_name` | `'MCP Client'` | Name of a registered client that sends no `client_name`. |

See [OAuth](oauth.md).

### Admin model

| Name | Default | Meaning |
| --- | --- | --- |
| `admin_class_name` | `'Administrator'` | Class of your admins. |
| `admin_foreign_key` | `:admin_id` | Column of the engine's tables that stores the owning admin's id. |
| `admin_foreign_key_type` | type of the admin primary key | Column type the migrations give that column, such as `'bigint'` or `'uuid'`. |

Set `admin_foreign_key` when a table that you already have, and that the engine takes over, stores
the admin id under another name, such as `administrator_id` in a live credentials table, and you do
not want to rename it. The association is still called `admin` everywhere in the engine's API; only
the column it reads and writes changes.

Set `admin_foreign_key_type` when the admin class cannot be loaded while the migrations run.

### Authorization

| Name | Default | Meaning |
| --- | --- | --- |
| `authorization` | Pundit when Pundit is loaded, else Permissive | The [adapter](#authorization-adapters). |
| `default_required_roles` | `[]` | Roles a tool requires unless it declares its own. |

### Tools

| Name | Default | Meaning |
| --- | --- | --- |
| `tool_paths` | `[]` | Directories holding [tools of your own](custom-tools.md). |
| `skill_paths` | `[]` | Directories holding [skills](skills.md). |
| `skill_visible` | returns `true` | Proc `(skill, server_context)`; a rejected skill is neither listed nor readable. |
| `feedback_tool` | `true` | Whether `report_mcp_improvement` is published. See [Feedback](feedback.md). |
| `persist_feedback` | `false` | Whether reports are stored in `administrate_mcp_feedbacks`. |
| `sidekiq_stats_provider` | `nil` | Class or module behind `sidekiq_stats`, a String naming one, or a Proc returning one. See [Sidekiq tools](tools.md#sidekiq-tools). |
| `tool_views` | `false` | Whether tools link to their [tool views](tool-views.md). |
| `tool_view_csp` | `{}` | Origins a tool view may load from. See [Images and other external content](tool-views.md#images-and-other-external-content). |
| `action_data_max_bytes` | `32_768` | Largest `data` an action may return, in bytes of JSON. `nil` removes the limit. |

### Actions, writes and uploads

| Name | Settings | Reference |
| --- | --- | --- |
| `actions` | `sign_in`, `host`, `token_store`, `environment`, `preview_ttl` | [Action settings](actions.md#action-settings) |
| `writes` | `enabled` (`false` by default), `rejected_models`, `time_zones`, `live_flags`, `draft_states`, `live_dates`, `max_enum_values`, `enum_note`, `register_field` | [Write settings](writes.md#settings) |
| `uploads` | `enabled` (`false` by default), `storage`, `allowed_content_types`, `max_size`, `max_files`, `url_ttl`, `batch_ttl` | [Presigned uploads](uploads.md#enabling) |

### Hooks

| Name | Default | Called |
| --- | --- | --- |
| `instrument` | yields | Around each tool call, with `(tool_name:, admin:, &block)`. It must call the block and return its value. |
| `on_tool_call` | no-op | To audit a call, with `(tool_name:, admin:, arguments:, scopes:)`. |
| `on_feedback` | no-op | With each [`FeedbackReport`](feedback.md#receiving-reports), stored or not. |
| `on_error` | no-op | With an exception the engine swallowed, so you can report it. |

**`on_tool_call`** runs after the scope and role checks, and before the per-record checks. A call
refused by a scope or a role is not audited. `admin_resource_list` checks `index?` and
`admin_resource_write` checks that the write is routed at the same stage as the roles, so calls
refused there are not audited either. In `arguments`, file params of actions are replaced by their
filename and length, and hidden attributes of a write by `[FILTERED]`.

**`on_error`** is anything that answers `call`: a proc, a method or an object of yours. When it takes
`error_id:`, it receives the id that the tool error names. It is also called with an error raised by
`on_feedback`, with an id that no answer shows.

### Dashboards and fields

| Name | Default | Meaning |
| --- | --- | --- |
| `dashboard_paths` | `app/dashboards` | Directory or directories where dashboards are found. |
| `skipped_field_classes` | `['Administrate::Field::Password']` | Field class names that are never serialized. |
| `has_many_field_classes` | `['Administrate::Field::HasMany']` | Field class names treated as expandable collections. |
| `field_serializers` | see below | Field class name to serializer. |

The default `field_serializers`:

| Serializer | Field classes (under `Administrate::Field::`) |
| --- | --- |
| `:has_many` | `HasMany` |
| `:polymorphic` | `Polymorphic` |
| `:belongs_to` | `BelongsTo`, `HasOne` |
| `:datetime` | `DateTime`, `Date`, `Time` |
| `:enum` | `Enum`, `Select` |
| `:attachment` | `Shrine` |
| `:scalar` | `String`, `Text`, `Email`, `Url`, `Number`, `Boolean` |

`Administrate::Field::Shrine` comes from the `administrate-field-shrine` gem.
[How values are written](tools.md#how-values-are-written) shows what each serializer answers.

### Methods

| Method | Does |
| --- | --- |
| `register_field(class_name, as: nil, &serializer)` | Gives a field class a serializer. |
| `skip_field(*class_names)` | Adds to `skipped_field_classes`. |
| `register_has_many_field(*class_names)` | Adds to `has_many_field_classes`. |
| `issuer_for(request = nil)` | The MCP origin, resolved. |
| `admin_origin_for(request = nil)` | The admin origin, resolved. |
| `dashboard_directories` | The dashboard directories, as strings. |

## Authorization adapters

An adapter decides what an admin may do. Two ship with the engine:

- `Authorization::Permissive` grants every action to every authenticated admin.
- `Authorization::Pundit` runs the resource's policy as the Administrate UI does.

The default is `Pundit` when Pundit is loaded, and `Permissive` otherwise. **Without Pundit, every
authenticated admin can read every exposed dashboard** until you set `authorization`.

### What Pundit checks

| Check | When |
| --- | --- |
| `index?` | To list a resource. A resource whose policy denies it, or that has no policy, is not listed in the catalog. |
| `show?` | On each record read, and on the model class only when no record is found. |
| `create?`, `update?` | For [writes](writes.md#what-the-engine-checks). |
| the action's predicate | For [actions](actions.md#authorization). |
| `Scope#resolve` | Every record the tools list, read, act on or write is looked up in it, within the dashboard's `MCP_BASE_SCOPE`. |

- An admin whom `show?` denies gets the same refusal whether or not the record exists. A `show?`
  that needs a record to answer is not asked about the class.
- A policy without a `Scope` leaves the relation as it is.
- `admin_resource_list` needs `index?` alone for the `id` and the attributes the index page lists
  (`COLLECTION_ATTRIBUTES`). When `fields` or `expand` asks for more, `show?` is checked on each row.
  A row it denies stays, with `null` for these attributes and only the count of an association that
  the index page lists, and `meta.not_authorized` names the attributes and the row positions.

Associated records follow the same rules:

- A has-many is counted and expanded within the adapter's `scope` and the `MCP_BASE_SCOPE` of the
  associated dashboard.
- Expanding one needs `index?` on its model and a dashboard the MCP exposes. Otherwise the answer
  carries `count` and an `error` instead of `items`.
- A `belongs_to` or polymorphic value shows the record's display name and slug only when `show?`
  allows that record; otherwise it is its `id`.

### Roles

Both adapters inherit `authorize_roles!` from `Authorization::Base`. A tool's `requires_roles`, or
`default_required_roles`, is checked with `admin.can_access?(*roles)`. An admin class that does not
answer `can_access?` raises `Administrate::MCP::ConfigurationError` rather than letting the call
through. Clear `default_required_roles`, give the class the method, or override `authorize_roles!`.

The roles apply to every tool, those that read included, and are checked before the policy of the
resource. When the policies alone should decide who reads what, keep `default_required_roles` for the
other tools and clear it for the reading ones with an empty `requires_roles`:

```ruby
Rails.application.config.to_prepare do
  Administrate::MCP::Tools::AdminResourceListResources.requires_roles
  Administrate::MCP::Tools::AdminResourceList.requires_roles
  Administrate::MCP::Tools::AdminResourceShow.requires_roles
end
```

`report_mcp_improvement` requires no role: reporting that a description or a result is wrong is not a
privileged action.

### Write your own

Subclass `Authorization::Base` and override what you need:

```ruby
class MyAuthorization < Administrate::MCP::Authorization::Base
  def authorized?(admin, record_or_class, action)
    admin.allowed?(action, record_or_class)
  end
end

Administrate::MCP.configure do |c|
  c.authorization = MyAuthorization.new
end
```

| Method | Inherited behaviour |
| --- | --- |
| `authorized?(admin, record_or_class, action)` | `true`. |
| `authorize!(admin, record_or_class, action)` | Raises `Administrate::MCP::UnauthorizedError` unless `authorized?`. |
| `scope(admin, relation)` | The relation unchanged. |
| `defines?(admin, record_or_class, action)` | `true`. Answer `false` for a predicate the adapter does not decide. |
| `authorize_roles!(admin, roles)` | The role check above. |

## Errors

An MCP client reads the HTTP status of a response before its body. It treats a 401 or a 403 as a
broken sign-in: it stops, reports that the server is not responding, or asks the person to sign in
again. So the engine answers 401 or 403 only when the credential itself is the problem, and every
other refusal comes back as a tool error: HTTP 200 with `isError: true` and the message as its text,
which the client shows and can act on.

| What fails | HTTP | How it reaches the client |
| --- | --- | --- |
| No credential, or an unknown, revoked or expired API key or OAuth token | 401 | `WWW-Authenticate` and `X-Auth-Error`, JSON-RPC error `-32001`. |
| An admin whom `admin_active` rejects, or whose record is gone | 401 | `X-Auth-Error: inactive_admin`, JSON-RPC error `-32001`. |
| A credential without the scope a tool of your own requires, such as `write` | 403 | JSON-RPC error `-32003`, `X-Auth-Error: forbidden`. |
| The tool's `requires_roles` (or `default_required_roles`), checked by `authorize_roles!` | 403 | As a missing scope, for now ([#11](https://github.com/sorare/administrate-mcp/issues/11)). |
| A built-in write tool called without the `write` scope | 200 | The tool is not published to that caller: JSON-RPC error `-32602`, `Tool not found`. |
| A resource the admin may not list or read, an action its predicate or the adapter refuses, a routed action whose controller refuses the admin | 200 | Tool error with the refusal. |
| An unknown resource, record, action or parameter, a value of the wrong type, an action excluded from this environment | 200 | Tool error with the message, so the caller can correct the call. |
| Something the configuration cannot deliver, such as a missing `actions.sign_in` | 200 | Tool error with the `ConfigurationError` message. |
| A query of a read-only tool that the database cancelled, as a statement timeout does | 200 | Tool error that says the query took too long, not to retry the same call and what to narrow. The exception goes to `on_error` with the id the message names. |
| Anything else a tool raises | 200 | Tool error `Internal error (id <error id>): ...`, without the exception's message. The exception goes to `on_error` with that id. |

`X-Auth-Error` values:

| Value | Cause |
| --- | --- |
| `unknown` | No bearer token. |
| `api_key` | An unknown or revoked API key. |
| `oauth` | An invalid, expired or revoked OAuth token, or an unrecognised bearer token that no fallback accepted. |
| `inactive_admin` | `admin_active` answered `false`, or the admin's record is gone. |
| chosen by the fallback | An `ExternalIdentityError`, `external` by default. |
| `forbidden` | A 403. |

Three exceptions under `Administrate::MCP` decide between a 403 and a tool error:

- `UnauthorizedError`: the credential may not use the tool. Raised inside a tool, it is recorded on
  the request and turns the whole response into a 403.
- `ResourceForbiddenError`, a subclass of `UnauthorizedError`: the credential works for the tool, but
  this admin may not reach this resource or run this action. It is a tool error.
- `InvalidArgumentError`: the call itself is wrong. It is a tool error with its message as it is.

An authorization adapter raises `UnauthorizedError` from `authorize!`, whatever the reason. The
built-in tools that take a resource call the adapter and re-raise its refusal as a
`ResourceForbiddenError`, keeping the adapter's message, so a refusal on one resource or one action
never becomes a 403. For a tool of your own, see [Writing your own tool](custom-tools.md#errors).

## Serializing your own field classes

The engine matches field classes by name, walking the field's ancestors, so it never references a
class you own:

```ruby
Administrate::MCP.configure do |c|
  c.register_field('MoneyField') { |source| source.value&.serialize }
  c.register_field('AnyAttachmentField', as: :attachment)
  c.register_has_many_field('TagListField')
  c.skip_field('SecretTokenField')
end
```

A block receives a source object with `record`, `attr_name`, `field_spec`, `admin` and `value`, the
attribute's value.

For a field class, the engine picks the first of:

1. a serializer registered under the class's own name;
2. the class method `mcp_value(record, attr_name)`, when the class has one;
3. a serializer registered for an ancestor;
4. the raw value: numbers, booleans, strings, hashes and arrays as they are, anything else as text.

So a subclass of a registered field that defines `mcp_value` publishes its own value.
