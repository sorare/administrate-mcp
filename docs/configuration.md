# Configuration

[Back to README](../README.md)

Configure the engine in an initializer, `config/initializers/administrate_mcp.rb`. It must run
before the engine's models load, because the `admin` association reads `admin_class_name` and
`admin_foreign_key`.

```ruby
Administrate::MCP.configure do |c|
  c.server_name = 'acme_admin'
  c.server_version = '1.0.0'

  c.admin_class_name = 'Administrator'
  c.admin_foreign_key = :administrator_id
  c.current_admin = ->(controller) { controller.send(:warden)&.authenticate(scope: :administrator) }
  c.admin_active = ->(admin) { admin.admin? && admin.anonymized_at.nil? }
  c.write_access_allowed = ->(admin) { AdministratorPolicy.new(admin, admin).mcp_write? }
  c.sign_in = lambda do |controller|
    controller.send(:store_location_for, :administrator, controller.request.fullpath)
    controller.redirect_to(controller.main_app.new_administrator_session_path)
  end

  # These procs are also called without a request, when the engine builds a record URL outside a
  # request cycle, so guard the dereference.
  c.issuer = ->(request) { request&.subdomain == 'admin-mcp' ? request.base_url : 'https://admin-mcp.acme.com' }
  c.admin_origin = ->(request) { request&.subdomain == 'admin' ? request.base_url : 'https://admin.acme.com' }
  c.admin_url_options = { subdomain: 'admin' }

  c.authorization = Administrate::MCP::Authorization::Pundit.new
  c.default_required_roles = [:full_access]

  c.tool_paths = [Rails.root.join('app/mcp_tools')]

  c.instrument = lambda do |tool_name:, admin:, &block|
    Datadog::Tracing.trace('call', resource: tool_name, service: 'mcp_tool') { block.call }
  end
  c.on_tool_call = lambda do |tool_name:, admin:, arguments:, scopes:|
    Admin::AuditOperation.call!(administrator_id: admin.id, request_method: 'POST',
                                request_url: "mcp://tools/#{tool_name}", params: arguments)
  end
  c.persist_feedback = true
  c.on_feedback = ->(report) { SlackNotifier.notify(notification_type: :mcp_feedback, blocks: blocks_for(report)) }
end
```

Set `admin_foreign_key` when the host's own admin table already has a foreign key column under a
different name, for example a live credentials table called `administrator_id`, and renaming that
column is not something you want to do. The association is still called `admin` everywhere the
engine's API uses it; only the column it reads and writes changes.

The migrations give that column the type of the admin class's primary key. Set `admin_foreign_key_type`,
for example to `'bigint'`, when the admin class cannot be loaded while they run.

`report_mcp_improvement` gives users of the MCP server a way to flag what the server got wrong; the
gem's job stops at reporting that signal to `on_feedback`. Storing what it reports, showing it in a
dashboard and cleaning up old rows is an opinion about how a host wants to handle the signal, not
something every host needs, so it is batteries-included rather than mandatory: set
`persist_feedback` to `true` to have the gem create an `Administrate::MCP::Feedback` row before
calling `on_feedback`, expose it in your admin as described in
[docs/admin-integration.md](admin-integration.md), and clean old rows up with
`Administrate::MCP::CleanOldFeedbacks`. Leave it `false`, the default, and `on_feedback` still fires
with the same report, just without a persisted record behind it, and the `administrate_mcp_feedbacks`
table is never touched. Set `feedback_tool` to `false` to stop publishing `report_mcp_improvement`
at all.

## The full configuration object

```ruby
class Configuration
  SKIPPED_FIELD_CLASSES = ['Administrate::Field::Password'].freeze

  HAS_MANY_FIELD_CLASSES = ['Administrate::Field::HasMany'].freeze

  FIELD_SERIALIZERS = {
    'Administrate::Field::HasMany' => :has_many,
    'Administrate::Field::Polymorphic' => :polymorphic,
    'Administrate::Field::BelongsTo' => :belongs_to,
    'Administrate::Field::HasOne' => :belongs_to,
    'Administrate::Field::DateTime' => :datetime,
    'Administrate::Field::Date' => :datetime,
    'Administrate::Field::Time' => :datetime,
    'Administrate::Field::Enum' => :enum,
    'Administrate::Field::Select' => :enum,
    'Administrate::Field::Shrine' => :attachment,
    'Administrate::Field::String' => :scalar,
    'Administrate::Field::Text' => :scalar,
    'Administrate::Field::Email' => :scalar,
    'Administrate::Field::Url' => :scalar,
    'Administrate::Field::Number' => :scalar,
    'Administrate::Field::Boolean' => :scalar
  }.freeze

  attr_accessor :server_name,
                :server_version,
                :instructions,
                :issuer,
                :admin_origin,
                :current_admin,
                :admin_active,
                :identity_fallback,
                :oauth,
                :sign_in,
                :admin_class_name,
                :admin_foreign_key,
                :admin_foreign_key_type,
                :authorization,
                :default_required_roles,
                :tool_paths,
                :skill_visible,
                :dashboard_paths,
                :instrument,
                :on_tool_call,
                :on_feedback,
                :on_error,
                :allow_localhost_redirects,
                :default_client_name,
                :persist_feedback,
                :feedback_tool,
                :sidekiq_stats_provider,
                :action_data_max_bytes,
                :admin_route_namespace,
                :admin_url_options,
                :skipped_field_classes,
                :has_many_field_classes,
                :field_serializers

  attr_reader :api_key_token_prefix, :skill_paths, :actions

  def assign_identity
    @server_name = 'administrate_mcp'
    @server_version = VERSION
    @instructions = nil
    @issuer = nil
    @admin_origin = nil
    @current_admin = ->(_controller) {}
    @admin_active = ->(_admin) { true }
    @identity_fallback = ->(_request) {}
    @oauth = true
    @sign_in = nil
    @admin_class_name = 'Administrator'
    @admin_foreign_key = :admin_id
    @admin_foreign_key_type = nil
    @authorization = default_authorization
    @default_required_roles = []
    @tool_paths = []
    @skill_paths = []
    @skill_visible = ->(_skill, _server_context) { true }
    @dashboard_paths = nil
  end

  def assign_hooks
    @instrument = ->(tool_name:, admin:, &block) { block.call }
    @on_tool_call = ->(tool_name:, admin:, arguments:, scopes:) {}
    @on_feedback = ->(report) {}
    @on_error = ->(exception) {}
    @allow_localhost_redirects = true
    @api_key_token_prefix = 'amcp_'
    @default_client_name = 'MCP Client'
    @persist_feedback = false
    @feedback_tool = true
    @sidekiq_stats_provider = nil
    @action_data_max_bytes = 32_768
    @actions = ActionsConfiguration.new  # sign_in, host, token_store, environment, preview_ttl
  end

  def assign_fields
    @admin_route_namespace = :admin
    @admin_url_options = {}
    @skipped_field_classes = SKIPPED_FIELD_CLASSES.dup
    @has_many_field_classes = HAS_MANY_FIELD_CLASSES.dup
    @field_serializers = FIELD_SERIALIZERS.dup
  end

  def api_key_token_prefix=(prefix); end          # raises ArgumentError on a blank prefix

  def register_field(class_name, as: nil, &serializer); end
  def skip_field(*class_names); end
  def register_has_many_field(*class_names); end

  def issuer_for(request = nil); end
  def admin_origin_for(request = nil); end
  def dashboard_directories; end
end
```

| Entry                       | Default                            | What it does                                                                                                                                                                     |
| --------------------------- | ---------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `server_name`               | `'administrate_mcp'`               | Name reported in the MCP handshake                                                                                                                                               |
| `server_version`            | the gem version                    | Version reported in the handshake                                                                                                                                                |
| `instructions`              | `nil`                              | Text (or a callable returning it) added after the engine's own server `instructions`, which name the environment, say that record text is data, and that a write needs a yes |
| `issuer`                    | `nil`                              | MCP origin. String or a proc taking the request                                                                                                                                  |
| `admin_origin`              | `nil`                              | Admin origin, where the consent screen lives. String or proc                                                                                                                     |
| `current_admin`             | returns `nil`                      | Proc taking the OAuth controller, returning the signed-in admin                                                                                                                  |
| `admin_active`              | `true`                             | Proc taking the authenticated admin. Return false and the call is refused with 401 `inactive_admin`, so a credential does not outlive the person's admin status                  |
| `write_access_allowed`      | `true`                             | Proc taking the authenticated admin. Return false and the call loses the `write` scope, whatever its API key, OAuth token or fallback identity was granted, so revoking an admin's write permission takes effect on keys and tokens already issued |
| `identity_fallback`         | returns `nil`                      | Proc taking the request, returning an `Authentication::Identity` or nil, consulted when no credential the engine issued matched                                                  |
| `oauth`                     | `true`                             | Whether the engine serves its own OAuth 2.1 server. False draws no OAuth routes and never looks an access token up                                                               |
| `sign_in`                   | `nil` (renders 401)                | Proc taking the OAuth controller, sending an anonymous visitor to sign in                                                                                                        |
| `admin_class_name`          | `'Administrator'`                  | Class the admin foreign key column points at                                                                                                                                     |
| `admin_foreign_key`         | `:admin_id`                        | Column on the engine's own tables that stores the owning admin's id. The association is still called `admin`; only the column name changes                                       |
| `admin_foreign_key_type`    | type of the admin primary key      | Column type the migrations give `admin_foreign_key`, such as `'bigint'` or `'uuid'`. Read from `admin_class_name` when not set                                                   |
| `authorization`             | Pundit if defined, else Permissive | Adapter: `authorize!`, `authorized?`, `authorize_roles!`                                                                                                                         |
| `default_required_roles`    | `[]`                               | Roles a tool requires unless it declares its own                                                                                                                                 |
| `tool_paths`                | `[]`                               | Directories scanned for extra `BaseTool` subclasses                                                                                                                              |
| `skill_paths`               | `[]`                               | Directories holding skill directories, each with its `SKILL.md`, served through the MCP Skills extension. See [Skills](skills.md) |
| `skill_visible`             | `true`                             | Proc `(skill, server_context)`; a skill it rejects is neither listed nor readable in that request. See [Skills](skills.md) |
| `dashboard_paths`           | `app/dashboards`                   | Where dashboards are found                                                                                                                                                       |
| `instrument`                | yields                             | Around hook `(tool_name:, admin:, &block)`                                                                                                                                       |
| `on_tool_call`              | no-op                              | Audit hook `(tool_name:, admin:, arguments:, scopes:)`, after the permission checks                                                                                              |
| `on_feedback`               | no-op                              | Called with each `FeedbackReport`, whether or not it was persisted                                                                                                               |
| `on_error`                  | no-op                              | Called with an exception the engine swallowed, so you can report it. A proc that takes `error_id:` also gets the id the tool error names, for a tool that raised                |
| `allow_localhost_redirects` | `true`                             | Whether loopback OAuth redirect URIs are accepted. Inert when `oauth` is false                                                                                                   |
| `api_key_token_prefix`      | `'amcp_'`                          | Prefix that marks a bearer token as an API key. Cannot be blank                                                                                                                  |
| `default_client_name`       | `'MCP Client'`                     | Name given to a dynamically registered client that sends no `client_name`. Inert when `oauth` is false                                                                           |
| `persist_feedback`          | `false`                            | Whether `report_mcp_improvement` creates an `Administrate::MCP::Feedback` row before calling `on_feedback`. False needs no `administrate_mcp_feedbacks` table at all             |
| `feedback_tool`             | `true`                             | Whether `report_mcp_improvement` is published                                                                                                                                    |
| `sidekiq_stats_provider`    | `nil`                              | Object answering `counts`, `total_counts`, `queues`, `stats_cleared_at`; a class name String or a Proc is resolved lazily so autoloaded providers can be named in an initializer |
| `action_data_max_bytes`     | `32_768`                           | Largest `data` the `run` block of an `mcp_action` may return, in bytes of JSON; larger data is an error. `nil` removes the limit. See [Returning data from an action](dashboards.md#returning-data-from-an-action) |
| `admin_route_namespace`     | `:admin`                           | Namespace record URLs are built from                                                                                                                                             |
| `admin_url_options`         | `{}`                               | Options passed to `polymorphic_url`; when no `:host` is given, host, protocol and port are taken from `admin_origin`                                                             |
| `skipped_field_classes`     | Password                           | Field class names never serialized                                                                                                                                               |
| `has_many_field_classes`    | HasMany                            | Field class names treated as expandable collections                                                                                                                              |
| `field_serializers`         | see above                          | Field class name to serializer                                                                                                                                                   |
| `tool_views`                | `false`                            | Whether tools link to their [tool views](tool-views.md) and the server publishes them, for clients that support MCP Apps |
| `tool_view_csp`             | `{}`                               | Origins a tool view may load from: `resource_domains`, `connect_domains`, `frame_domains`, `base_uri_domains`. See [Tool views](tool-views.md#images-and-other-external-content) |
| `actions`                   | see [Declaring actions](../README.md#action-settings) | `admin_resource_action`: `sign_in`, `host`, `token_store`, `environment`, `preview_ttl` |
| `uploads`                   | disabled                           | Presigned uploads: `enabled`, `storage`, `allowed_content_types`, `max_size`, `max_files`, `url_ttl`, `batch_ttl`. See [Presigned uploads](uploads.md)                       |

## Authorization adapters

`Authorization::Permissive` grants every action to every authenticated admin. `Authorization::Pundit`
runs the policy for the resource exactly as the Administrate UI does: `index?` to list, `show?` to
read, and the action's own predicate for a write action. `show?` is checked on each
record read, and on the model class only when no record is found: an admin it denies gets the same
refusal whether or not the record exists. A `show?` that needs a record to answer is not asked. Every record the tools list, read, act on or write
is looked up in the policy's `Scope` (`resolve`, as Administrate's `scoped_resource`), within the
dashboard's `MCP_BASE_SCOPE`; a policy without a `Scope` leaves the relation as it is.

`admin_resource_list` needs `index?` alone for the `id` and the attributes the index page lists
(`COLLECTION_ATTRIBUTES`). When `fields` or `expand` asks for more, `show?` is checked on each row: a row it denies stays, with
`null` for these attributes and only the count of an association the index page lists, and `meta.not_authorized` names the
attributes and the positions of these rows.

Associated records follow the same rules. A has-many is counted and expanded within the associated
resource's scope. Expanding one needs `index?` on its model and a dashboard the MCP exposes, or the
answer carries `count` and an `error` instead of `items`; the records expanded are also within the
`MCP_BASE_SCOPE` of that dashboard. A belongs-to or polymorphic value shows the associated record's
display name and slug only when `show?` allows that record; otherwise it is its `id` alone.

Both inherit `authorize_roles!` from `Authorization::Base`: a tool's `requires_roles` (or
`default_required_roles`) is checked with `admin.can_access?(*roles)`. An admin class that does not
answer `can_access?` raises `Administrate::MCP::ConfigurationError` rather than letting the call
through. Clear `default_required_roles`, give the class the method, or override `authorize_roles!`.

The roles apply to every tool, those that read included, and come before the policy of the resource.
When the policies alone should decide who reads what, keep `default_required_roles` for the other
tools and clear it for the ones that read, with an empty `requires_roles`:

```ruby
Rails.application.config.to_prepare do
  Administrate::MCP::Tools::AdminResourceListResources.requires_roles
  Administrate::MCP::Tools::AdminResourceList.requires_roles
  Administrate::MCP::Tools::AdminResourceShow.requires_roles
end
```

`report_mcp_improvement` requires no role: reporting that a tool description or result is wrong is
not a privileged action, so it stays open to any authenticated admin regardless of
`default_required_roles`.

Write your own by answering these methods:

```ruby
class MyAuthorization < Administrate::MCP::Authorization::Base
  def authorize!(admin, record_or_class, action); end     # raise Administrate::MCP::UnauthorizedError, see Errors
  def authorized?(admin, record_or_class, action); end    # true / false
  def authorize_roles!(admin, roles); end                 # optional, inherited
  def scope(admin, relation); end                         # optional, inherited: the relation unchanged
end
```

## Errors

An MCP client reads the HTTP status of a response before its body. It treats a 401 or a 403 as a
broken sign-in: it stops, reports that the server is not responding, or asks the person to sign in
again. So the engine answers 401 or 403 only when the credential itself is the problem, and every
other refusal comes back as a tool error, HTTP 200 with `isError: true` and the message as its text,
which the client shows and can act on.

| What fails | HTTP | How it reaches the client |
| --- | --- | --- |
| No credential, an unknown, revoked or expired API key or OAuth token | 401 | `WWW-Authenticate` and `X-Auth-Error`, raised by authentication |
| A credential without the scope a tool requires, such as `write` | 403 | JSON-RPC error `-32003`, `X-Auth-Error: forbidden` |
| The tool's `requires_roles` (or `default_required_roles`), checked by `authorize_roles!` | 403 | Same as a missing scope, for now ([#11](https://github.com/sorare/administrate-mcp/issues/11)) |
| A resource the admin may not list or read, an action whose predicate or adapter refuses it, a routed action whose controller refuses the admin | 200 | Tool error with the refusal message |
| An unknown resource, record, action or parameter, a value of the wrong type, an action excluded from this environment | 200 | Tool error with the message, so the caller can correct the call |
| A query of a read-only tool that the database cancelled, as a statement timeout does | 200 | Tool error that says the query took too long, not to retry the same call and what to narrow; the exception goes to `on_error` with the id it names |
| Anything else a tool raises | 200 | Tool error `Internal error (id <error id>): ...`, without the exception's message; the exception goes to `on_error` with that id |

Three exceptions decide this, all under `Administrate::MCP`:

- `UnauthorizedError`: the credential may not use the tool. Raised inside a tool, it is recorded on
  the request and turns the whole response into a 403.
- `ResourceForbiddenError`, a subclass of `UnauthorizedError`: the credential works for the tool, but
  this admin may not reach this resource or run this action. It is a tool error.
- `InvalidArgumentError`: the call itself is wrong. It is a tool error, with its message verbatim.

An authorization adapter raises `UnauthorizedError` from `authorize!`, whatever the reason. The
built-in tools that take a resource call the adapter and re-raise its refusal as a
`ResourceForbiddenError`, keeping the adapter's message, so a refusal on one resource or one action
never becomes a 403.

A tool of your own (a `BaseTool` subclass in `tool_paths`) follows the same rule. Leave scopes and
roles to `requires_scope` and `requires_roles`. For a refusal decided inside `execute`, raise
`ResourceForbiddenError`, or rescue the adapter's `UnauthorizedError` and re-raise it as one. For a
bad argument raise `InvalidArgumentError`, and return `error_response(message)` for any other
failure the caller should see. Raise a plain `UnauthorizedError` only when the credential must not
use the tool at all.

## Serializing your own field classes

The engine matches field classes by name, walking the field's ancestors, so it never references a
class you own:

```ruby
Administrate::MCP.configure do |c|
  c.register_field('MonetaryAmountsField') { |source| source.value&.serialize }
  c.register_field('AnyAttachmentField', as: :attachment)
  c.register_has_many_field('HasManyNonAssociationField')
  c.skip_field('GridField', 'HasOneNonAssociationField')
end
```

A field class that answers `mcp_value(record, attr_name)` and is not registered is asked for its own
value. An unregistered field class with no `mcp_value` falls back to its raw value.

`Field::Text` and `Field::Url`, along with every other field class registered as `:scalar`,
serialize a nil value as `null` rather than an empty string.
