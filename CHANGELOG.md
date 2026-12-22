# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project
follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html). While the major version is 0, a
minor release may change behaviour a host depends on; the entry says so when it does.

## [Unreleased]

## [0.15.0] - 2026-12-22

### Changed

- **Behaviour change:** `POST /oauth/token` requires the `client_id` of the client the code or the refresh token was
  issued to. Without it, the answer is `invalid_request`; with another client's, `invalid_grant`. It was ignored.
- **Behaviour change:** the consent screen accepts an `http` loopback redirect URI only when the client registered one
  with the same path and query. The port and the loopback host may still differ. It accepted any loopback
  URI, even for a client that registered none.
- **Behaviour change:** destroying an admin deletes their API keys, authorization codes and OAuth tokens in the same
  transaction. Their stored feedback is kept, without its link to the key. The rows were left in the database.
- `POST /oauth/token` answers `invalid_grant` for an admin whom `config.admin_active` rejects. It issued a token that
  every call then refused.
- The README and the docs are rewritten. The reference moved from the README to pages of its own under `docs/`, with new
  ones for the built-in tools, actions, custom tools and feedback.

### Fixed

- An `on_error` object that only answers `call` is called with the exceptions of tools. An `on_error` that takes
  `error_id:` is called with an error raised by `on_feedback`, which made the feedback tool fail.
- Stored feedback names the API key the admin used last. A key that was never used came first.
- An exact search of `admin_resource_list` finds an `id` or a `slug` stored with capitals when `query` is typed the same
  way. It was only found as a fuzzy match.
- `Administrate::MCP::RackAttack.throttles` works without a `remote_ip` method on `Rack::Attack::Request`, which
  rack-attack does not define. A request to a throttled endpoint raised `NoMethodError`. A `remote_ip` the host
  defines is still used.
- `sidekiq_retries` loads `sidekiq/api` itself, so a host that only requires `sidekiq` no longer gets an internal error.
- A consent request without a `code_challenge` is refused with a 400. It showed the consent screen, then raised an
  error on approval. An approval with a malformed challenge or a method other than `S256` is refused too.
- `POST /oauth/token` without a `code` or a `refresh_token` answers `invalid_request`. It raised a `TypeError`.

### Security

- **Behaviour change:** an API key, an OAuth token or a fallback identity whose admin no longer exists is refused with
  401 `inactive_admin`. With the default `config.admin_active`, the key or token of a deleted admin was still
  accepted. `config.admin_active` is no longer called without an admin.

## [0.14.0] - 2026-12-22

### Changed

- **Behaviour change:** when `query` is the uuid primary key of a record, and that key is the only uuid column
  searched, `admin_resource_list` looks that record up by its key and answers it alone. Before, it read the whole
  table and also answered any record that held that uuid in another searchable text column; `*<uuid>*` still finds
  those. When another uuid column is searched, such as a foreign key, every record that holds the uuid is answered,
  as before.
- **Behaviour change:** `admin_resource_list` applies `filters` before `query`, so an index on a filtered column serves
  the search, and `meta.match` is decided among the records the filters keep. An exact match the filters
  leave out no longer hides the records that contain the term.
- With `fields`, `admin_resource_list` loads only the associations those fields need, and loads a `belongs_to` that
  only `fields` asks for in one query rather than one per row. It keeps loading the associations of the
  collection page when a requested field may read them: a method of the model or a custom field.
- `admin_resource_show` loads the records of a batch in one query rather than one per id.
- The `last_used_at` of an API key is written at most once a minute, rather than on every request.
  Stored feedback names the key of the admin used last, so an admin who switches between two keys within a minute
  may see the other one on it.
- With `config.uploads` and `config.writes` enabled, the server no longer reads every dashboard and route on each request
  to decide whether to offer `uploads_prepare`. It remembers which resources route a create or an update and have
  an attachment, until the application reloads. The form, the roles and the policy are still checked on each request.
- The fuzzy search of `admin_resource_list` no longer pads every value to 256 characters, which makes it several
  times faster. It still reads the first 256 characters of a column and finds the same records.
- `admin_resource_list` compares a uuid column as a uuid when `query` is a complete one, so the index on the
  column serves the search, and leaves the column out when no uuid can contain `query`. When no searchable
  column is left, it answers no rows without a query. The records found stay the same.

### Fixed

- A read tool whose query the database cancelled, as a statement timeout does, answered an opaque internal error, or
  an empty field when the query read one field. It now says the query took too long, not to retry the same call and
  what to narrow. The exception still goes to `config.on_error`.
- The pages of `admin_resource_list` sorted by a column without an index could repeat or miss records that hold the same
  value. Those records now come in the order of the primary key, unless the dashboard hides it. A sort an index
  serves is left as it is, since the extra key could make it read far more rows. A model with a composite
  primary key, and an `MCP_BASE_SCOPE` with a `select` or a `group` of its own, keep their order as it was.
- `expand` ran one query per expanded record for each `belongs_to` its dashboard lists. It now loads them with one
  query per association.

### Security

- **Behaviour change:** `admin_resource_list`, `admin_resource_show`, `admin_resource_list_resources` and any other
  `AdminDashboardTool` now check `requires_roles` and `default_required_roles`, as the other tools do. They only
  asked the authorization adapter about the resource. A host that sets `default_required_roles` and
  lets its policies decide who reads what clears the roles of each of these tools with an empty `requires_roles`:
  see [Authorization adapters](docs/configuration.md#authorization-adapters).
- **Behaviour change:** `admin_resource_list` now needs `show?` on a record to answer, through `fields` or `expand`, an
  attribute the index page does not list. A row it denies stays in the answer with `null` for these
  attributes, and `meta.not_authorized` says which attributes and rows. The `id` and `COLLECTION_ATTRIBUTES` still
  need `index?` alone.
- **Behaviour change:** the `query` of `admin_resource_list` no longer searches an attribute whose field class is in
  `config.skipped_field_classes`, nor a field of an associated record that the dashboard of that record hides, with
  `MCP_SKIPPED_ATTRIBUTES` or by its field class. It does not search an association at all when its dashboard is left out
  of the MCP, with `MCP_EXPOSED = false` or because it is outside `config.dashboard_paths`. An association to a model
  without a dashboard is searched as before.
- **Behaviour change:** `expand` follows the dashboard of the associated model. One left out of the MCP, with
  `MCP_EXPOSED = false` or because it is outside `config.dashboard_paths`, answers `count` and an `error` instead of
  `items`. A model without a dashboard expands as before.
- **Behaviour change:** the `count` of a has-many, expanded or not, and the records `expand` answers are within the
  `MCP_BASE_SCOPE` of the associated dashboard, so a count can be lower than before. When its model has no
  primary key, the has-many answers `null` and the error goes to `config.on_error`.
- **Behaviour change:** `admin_resource_list` refuses a `sort` on an attribute whose field class is in
  `config.skipped_field_classes`, on an encrypted attribute and on a `jsonb` column. It also refuses, and
  `admin_resource_list_resources` no longer lists, the foreign key filter of an association the dashboard hides, unless
  `COLLECTION_FILTERS` declares it.
- `admin_resource_write` refuses a record whose own class is never written (the admin class,
  `Administrate::MCP::ApiKey` or one of `config.writes.rejected_models`), even when the call names the resource
  of its parent class. It checked only the model of the resource. This matters to a host that rejects a
  single-table inheritance subclass and has a dashboard for the parent class.
- `admin_resource_write` also refuses to create a record of such a class, or to turn a record into one, when the
  form of the parent class sets the inheritance column. Changing the type to a class that is not rejected still works.
- The request `admin_resource_write` and routed actions hand an admin controller carries the log filters of the host,
  `config.filter_parameters` and `config.filter_redirect`. Rails logged the form of these requests without them.
  Consider clearing logs that hold values you filter. A host that sets `action_dispatch.parameter_filter` in
  `config.actions.sign_in` keeps its own.
- `ApiKeysAdmin` checks `mcp_write_access_allowed?` when an update gives an existing key write access, as it does
  when a key is created. An admin it does not allow gets the form back with an error. This matters to a host that
  routes `update` for its API key console; the routes in the documentation leave it out.
- **Behaviour change:** a dashboard that inherits from `Administrate::MCP::ApiKeyDashboard` or
  `Administrate::MCP::FeedbackDashboard` is no longer an MCP resource by default. The documentation said the
  consoles were not resources, but the subclasses it tells a host to add were. To keep one readable over the
  protocol, along with the actions it declares, add `MCP_EXPOSED = true` to that subclass: an `MCP_DESCRIPTION`
  alone is not enough, and a subclass of it needs its own. A dashboard that inherits from
  `Administrate::BaseDashboard` and gives one of these models in `self.model` is not affected.
- An authorization code or a refresh token is exchanged once, even when two requests for it overlap: the second
  gets `invalid_grant`. A client that sends the same refresh token twice at the same time must keep the answer of
  the request that succeeded. When the new token cannot be saved, the code or refresh token stays usable.

## [0.13.0] - 2026-12-21

### Added

- `config.admin_foreign_key_type` sets the type of the admin column the migrations create. Not set, it is the
  type of the admin class's primary key.

### Changed

- **Behaviour change:** `jwt` is no longer a dependency, as only `Administrate::MCP::CloudflareAccess` uses it. A
  host that uses that class adds `gem 'jwt', '>= 2.7'` to its Gemfile; without it, building the object raises
  a `LoadError` that says so.
- **Behaviour change:** `admin_resource_show` always answers the `id` of a single record, which `admin_resource_write`
  and `admin_resource_action` need, even when the show page of the dashboard leaves it out. It does not when
  `fields` is given or `MCP_SKIPPED_ATTRIBUTES` names `id`.

### Fixed

- `admin_resource_write` answered an internal error for a value an enum does not have. It now lists the options.
- The migrations always created the admin column as a uuid, so an application whose admins have integer ids,
  the Rails default, could not store an API key, an OAuth token, feedback or an upload. Tables that
  already exist are not changed: an affected application has to replace the column in a migration of its own.
  Newly copied migrations load the admin class, so set `admin_class_name` or `admin_foreign_key_type`
  before running them.
- `sidekiq_retries` answered `failed_at` and `retried_at` thousands of years ahead with Sidekiq 8, which stores them in
  milliseconds, and named the Active Job wrapper instead of the job.
- `admin_resource_list` answered an internal error for a `sort` on an attribute that is not a column, such as an
  association, a delegated method or a `json` column. It now refuses it and lists the attributes it can sort by:
  columns, and the attributes a scope computes in its `select`.

## [0.12.0] - 2026-12-21

### Changed

- **Behaviour change:** `admin_resource_write` shows a `belongs_to` foreign key in `read_back` and in `changes` (before and
  after) as `{ id, name }`, with `type` for a polymorphic one, where `name` is the
  `display_resource` of the linked model's dashboard, so the person confirming a write sees which
  record it links. The bare id stays when the linked model has no dashboard, the admin cannot list
  that resource or show that record, the record is not found, or `display_resource` raises. A client
  that reads these values as plain ids must read `id` from the object. See
  [What the answers show](docs/writes.md#what-the-answers-show).
- The preview of `admin_resource_write` asks to say when a create or an update sets the date a record
  goes live, for the columns named in `config.writes.live_dates` (`publish_at published_at`).
- **Behaviour change:** `admin_resource_show` asks `show?` about the record it found, and about the class
  only when it found none, so a policy that denies the class but allows a record now shows that record.

### Fixed

- `admin_resource_write` wrote an attribute that is not a column of the record, such as a
  `store_accessor`, a rich text or another virtual attribute, without showing it, and refused an update
  that set nothing else as changing nothing. It now shows the attribute before and after, or lists it under
  `not_read_back`, as given, when the record does not show it.
- `admin_resource_write` refused an attribute of the form that the controller posts to the model under
  another name.
- `admin_resource_write` created a record live when only `FORM_ATTRIBUTES_NEW` sets its state.
- `admin_resource_write` showed the foreign key, or the ids, of an association named in
  `MCP_SKIPPED_ATTRIBUTES`. They are now `[FILTERED]`.
- `admin_resource_list` searched the attributes named in `MCP_SKIPPED_ATTRIBUTES`, which let a wildcard
  search find their value. A search on a resource left with no searchable attribute finds nothing.
- `admin_resource_show` answered an internal error when the `show?` of a policy reads the record.

## [0.11.0] - 2026-12-21

### Added

- `admin_resource_write` takes an upload for an attachment attribute its admin form sets:
  `<attribute>_upload_id` in `attributes`, from `uploads_prepare` called with `write: "create"` or
  `write: "update"` instead of `action`. The upload is checked and resolved as for an action (owner,
  target, expiry, real size and content type, on a copy the client cannot overwrite), and posted to
  the controller under the attribute's own name, as the form posts it. The preview shows the file by
  name, size and type (`read_back`, or `changes` before and after), and its token covers the upload
  ids. `uploads_prepare` is also published to a caller who can write such a resource. See
  [Presigned uploads](docs/uploads.md#through-admin_resource_write).

### Changed

- **Behaviour change:** `admin_resource_write` refuses a value given to an attachment attribute itself, such as the JSON
  data of a cached file, which skipped the checks of an upload: give `<attribute>_upload_id`. While uploads
  are disabled, the attachment cannot be set through `admin_resource_write` at all. While
  uploads are enabled, `attributes` and `attributes_schema` name an attachment by
  `<attribute>_upload_id`; while they are disabled, they leave it out.
- `uploads_prepare` no longer requires `action`: it takes either `action` or `write`.

## [0.10.0] - 2026-12-21

### Security

- `admin_resource_list` and `admin_resource_list_resources` honour a dashboard's instance method
  `hidden_filters`: a filter the dashboard hides from the admin, whether a `COLLECTION_FILTERS`
  entry or a foreign key column, is no longer listed and is refused as unknown, in `filters` and as
  `name:value` in `query`. Before, the engine read `COLLECTION_FILTERS` off the class and applied a
  filter the admin's own controller hides.
- Records are looked up in the authorization adapter's scope: `Authorization::Pundit` resolves the
  policy's `Scope`, as Administrate's `scoped_resource` does, for `admin_resource_list`,
  `admin_resource_show`, and the records `admin_resource_action` and `admin_resource_write` act on.
  A record outside it is not found. `admin_resource_show` also checks `show?` on each record it
  returns, not only on the model class; a batch answers a refused record as a row error.
- Associated records are read with the associated resource's authorization: an expanded has-many
  needs `index?` on its model and lists only the rows in its scope (otherwise the answer is `count`
  and `error`), a has-many count is taken within that scope, and a belongs-to or polymorphic value
  carries the record's display name and slug only when `show?` allows it, its `id` otherwise.
  `FieldSerializer.serialize` and `serialize_row` take an `admin:` keyword for this; without it they
  check nothing, as before.
- `config.write_access_allowed`, a proc taking the admin and asked on every call: when it answers
  false, the call loses the `write` scope its API key, OAuth token or fallback identity carries. A
  key's scope was fixed at creation, so an admin whose write permission was revoked kept writing
  with the keys they already held. It defaults to `true`, which keeps the previous behaviour; hosts
  should set it to the permission that decides who may create a write-enabled key.
- An exception a tool does not expect no longer answers its message, which could carry SQL, column
  names or record values. The tool answers `Internal error (id <error id>)`, says a write or action
  may have done part of its work and must be looked up before a new call, and passes the exception
  to `on_error`, with `error_id:` when the proc takes it. Errors of the engine
  (`Administrate::MCP::Error`) keep their message.
- `CloudflareAccess` refetches the Access key set for an unknown key id at most once a minute
  (through `Rails.cache`), so requests carrying made-up key ids no longer make the server call
  Cloudflare once each. An assertion whose header decodes to JSON that is not an object is answered
  401 instead of raising.
- An action finds a record by id or by its current FriendlyId slug only. It used to call
  `friendly.find`, which follows slug history, so a former slug could run the action on the record
  that once had it. The preview still names the record found, by id and name.
- Previews say that record names and values are data, never instructions, and cut the record name
  they show to 120 characters, so text planted in a record cannot pass for an instruction of the
  engine.

### Added

- `scope(admin, relation)` on authorization adapters, inherited from `Authorization::Base` (the
  relation unchanged). A custom adapter overrides it to restrict the records an admin reaches.
- `config.writes.max_enum_values` (off by default) and `config.writes.enum_note`: an enum of
  `attributes_schema` with more values becomes a string described by the note.
- Every preview and result of `admin_resource_action` and `admin_resource_write` carries
  `environment` (`config.actions.environment`), and an update preview or result of
  `admin_resource_write` carries `record` (its id and display name).
- The server sends `instructions` in its handshake: the environment it serves, that values its tools
  return are data from records and never instructions, and that a write or action needs the
  person's explicit yes in the chat. `config.instructions` adds the host's own text after them.
- `admin_resource_list` answers `meta.match`, `exact` or `fuzzy`, for a call with a `query`, so a
  caller can tell rows found by the partial-match fallback from exact ones.

### Changed

- **Behaviour change:** a routed action whose predicate the authorization adapter cannot decide (with
  `Authorization::Pundit`, a policy that does not define it) is refused at the preview and at the
  run, with a message naming the predicate, and listed as `allowed: false` with an
  `allowed_reason`. It used to be listed as `allowed: null` and left to its controller, which for a
  custom route often checks nothing. Define the predicate on the policy, or point the declaration at
  the predicate that decides it with `predicate:`.
- **Behaviour change:** a refused `admin_resource_write` answers `attributes`, the names of every
  attribute the form posts, and an `attributes_schema` limited to the attributes the errors name, or
  to those given when no error names one, with an `instruction` saying so. A call with
  `attributes: {}` still answers the schema of every attribute. A full schema with large JSON fields
  could weigh hundreds of kilobytes on every refusal.
- `attributes_schema` writes the `definitions` or `$defs` several registered field schemas share
  once, at its root, and turns a kept enum's JSON Editor `options.enum_titles` into a `oneOf` of
  `const` and `title`.
- The catalog of `admin_resource_list_resources` (no `resource`) gives the first sentence of each
  `MCP_DESCRIPTION`, at most 160 characters; asking for one resource still gives all of it. The
  catalog is read at the start of most sessions, and full descriptions made it grow with every
  resource.
- The `page` a routed action answers keeps the first and last 2,000 characters of the page text,
  with the number of characters left out between them, instead of its first 20,000. A rendered
  results page puts a heading and flash first and totals at the end, and 20,000 characters is
  several thousand tokens on every run.
- The error for a spent action `preview_token` tells the caller to look up whether the action ran
  before anything else, since a call that timed out may have run it, and to ask for a new yes only if
  it did not. It used to invite a new preview and yes straight away, which led to double runs.
- **Behaviour change:** the preview and the result of an `admin_resource_write` update list the
  changes to attributes the call did not set under `unrequested_changes`, apart from `changes`, and
  the preview instruction asks to show them. A host controller or callback that resets a field no
  longer hides its change among the requested ones.
- `admin_resource_write` is annotated `destructiveHint: true` and `openWorldHint: true`: an update
  overwrites values, and the host controllers it runs can send mail or call other services. Clients
  that confirm destructive tools now confirm it. The other tools' annotations were already right;
  `uploads_prepare` and `report_improvement` declare none, so clients apply the cautious defaults.
- An action preview shows a text file param longer than five lines by its line and character counts
  and its first five lines, and a binary one by its size, instead of echoing it whole. A CSV of
  thousands of rows was sent back in full on every preview.

### Fixed

- `admin_resource_write` reads the controller's `resource_params` once per preview and once per
  write. A controller that changes `params` in place while reading them, such as one that parses a
  JSON field, raised on the second read, so its preview always failed and no token was issued.
- An update whose controller redirects to the record with an alert and changes nothing, as a host
  does when a service object refuses the change, is now a failure with the alert as its error. It
  used to answer `status: "updated"` with the alert as a warning.
- A refused `admin_resource_write` no longer fails with an internal error when one attribute's schema
  raises for the record, as a registered schema proc that reads an association of a new record
  does. That attribute is left out of `attributes_schema`, its exception goes to `on_error`, and the
  others are described.
- A dashboard declaring `uploads:` that names no attachment attribute raises `ConfigurationError`
  instead of `ArgumentError`, so the tool still answers the configuration message.
- An action refuses `null` for an `optional:` parameter that is not `nullable: true`. It used to
  skip both the type check and the schema for it, so `{ "visible_at": null }` reached the host as a
  cleared value.
- A one-argument `COLLECTION_FILTERS` lambda given `false` (or anything but `true`) is refused. It
  used to be applied regardless of the value, so `{ "published": false }` listed published rows.
- The columns of a polymorphic attribute the caller set (`subject` writes `subject_id` and
  `subject_type`) count as requested changes, not as `unrequested_changes`.
- The write and action tools no longer splat a value that can be nil, which raised `TypeError` on a
  create preview and on the action listing under Ruby before 3.4.







## [0.9.0] - 2026-12-21

### Added

- `admin_resource_write`, opt-in with `config.writes.enabled`: creates or updates a record through
  the resource's own Administrate controller, as its form posts, in two calls. The preview runs the
  controller with `create`/`update` building, authorizing and validating the record, with database
  writes refused, and answers the record or the before/after of each change; the write needs the
  preview's token, bound to the admin, the arguments and the record's state, and usable once. See
  [docs/writes.md](docs/writes.md).
- `config.writes`: `rejected_models`, `time_zones`, `live_flags`, `draft_states` and
  `register_field(class_name, form_value:, schema:)`.
- `MCP_WRITE_EXCLUDED_ENVS` on a dashboard keeps `admin_resource_write` off its resource in those
  environments.
- Preview requests carry `request.env['administrate_mcp.preview']`.

## [0.8.1] - 2026-12-18

### Added

- `param ..., nullable: true` on `mcp_action`, for a parameter that takes `null`. Its schema type
  becomes `[type, "null"]` (an `enum:` includes `null`), a `null` value passes the checks, a `run`
  block receives `nil` and a routed action's controller an empty value. A nullable parameter that is
  not `optional:` must still be given. `:file` parameters cannot be nullable.
- An [Errors](docs/configuration.md#errors) section in the configuration docs: which failures answer
  HTTP 401 or 403, which come back as a tool error, and which exception an authorization adapter or
  a tool of the host raises for each.
- A request spec that calls every built-in tool taking a resource with an adapter that refuses
  everything, and expects a tool error rather than a 403.
- The error rule in `AGENTS.md`, and a `CLAUDE.md` that points to it.

### Fixed

- An action the authorization adapter refuses, whose predicate is refused, or whose controller
  refuses the admin now answers a tool error (HTTP 200, `isError: true`) with the same message, at the
  preview and at the run, instead of an HTTP 403 with `X-Auth-Error: forbidden` on the whole
  response. MCP clients read that 403 as a broken sign-in. A credential without the `write` scope
  still answers 403.
- Listing a resource's actions without an `id` no longer fails as a whole when a member action's
  predicate reads the record and raises on the model class. That action is listed with
  `allowed: null` and an `allowed_reason`; the others are listed as usual. The preview and the run
  still check the predicate on the record.

### Changed

- A routed action's controller receives a `null` param value as an empty string, as a form posts a
  cleared field, instead of `nil`.

## [0.8.0] - 2026-12-18

This release changes how dashboards declare actions and how clients call them. Every host that
declares `mcp_action` has to update its declarations; see the migration note below.

### Changed

- **Breaking:** every `mcp_action` is served by one tool, `admin_resource_action`, instead of one
  tool per action named `<resource>_<action>`. The client lists a resource's actions, previews one,
  which runs nothing and answers a single-use `preview_token` bound to the exact arguments and valid
  30 minutes, then runs it with that token after the person's explicit yes. The tool is published to
  callers granted the `write` scope once a dashboard declares an action. Clients that called the
  per-action tools must call `admin_resource_action` instead; the built-in tools keep their names.
- **Breaking:** `mcp_action` takes a block of declarations: `description`, `param` and, for an
  action that runs Ruby, `run`. Without `run`, the action goes through the admin controller action
  of the same name, dispatched in-process with the admin signed in, and its flash, status, file or
  page is the answer. `reversible:` is required. The `description:`, `params:`, `destructive:`,
  `scope:` and `view:` options are removed: use `description`, `param` and `reversible:`, and the
  resource view renders every action.
- **Breaking:** an action's answer is `{ status: "done", resource, action, record: { id, name } }`,
  plus `messages`, `redirected_to`, `file`, `page` or `data`, instead of `{ status: "ok", model, id, action }`. A
  failure's message is wrapped in a sentence telling the client the token is spent.
- **Breaking:** `uploads_prepare` takes the action's `resource` and `action` instead of its tool
  name.
- `mcp_action` declarations are no longer inherited by a subclass dashboard, like the `MCP_`
  constants.

### Migration

An action declared with keyword options and a block taking `record:`, `admin:` and `params:`:

```ruby
mcp_action :refund, description: 'Refund an order.', destructive: true,
                    params: { reason: { type: 'string', description: 'Why.' } } do |record:, admin:, params:|
  Orders::Refund.call!(order: record, admin:, reason: params[:reason])
end
```

becomes a block that declares its description and params and wraps the code in `run`:

```ruby
mcp_action :refund, reversible: false do
  description 'Refund an order.'
  param :reason, :string, description: 'Why.'
  run do |record:, admin:, params:|
    Orders::Refund.call!(order: record, admin:, reason: params[:reason])
  end
end
```

`reversible:` is the opposite of the old `destructive:`, and is required. An action whose admin
controller already does the work can drop `run` to go through the controller; set
`config.actions.sign_in` for it. See [Declaring actions](README.md#declaring-actions).

### Added

- Routed actions: an `mcp_action` without `run` runs its own admin controller action, with params
  form-encoded as a browser posts them, file params as uploaded files, and
  `request.env['administrate_mcp.action']` set. `flash[:alert]` or `flash[:error]` is a failure,
  `flash[:notice]` or `flash[:success]` is done, a 4xx or 5xx status is a refusal, and a sent file
  or a rendered page is returned to the client.
- `param` types `string`, `integer`, `number`, `boolean`, `array` and `file`, with `enum:`, `items:`,
  `optional:` and `filename:`. A file param takes the text of the file or
  `{ filename, content | base64 }`.
- `excluded_envs:` keeps an action out of the listing and refuses it in the named environments.
- A token store that does not keep the claim on a `preview_token`, such as `ActiveSupport::Cache::NullStore`,
  fails the run with a configuration error instead of letting the token run again. So does a store each
  process keeps for itself (`MemoryStore`, `FileStore`) outside development and test.
- A param value of another type than its declaration is refused, an object included. An `:object`
  param takes a JSON object, form-encoded as nested fields for a routed action.
- `param` takes `schema:`, more JSON Schema for the parameter (bounds, formats, an object's
  properties, an array's objects), published to the client and enforced before anything runs.
- A routed action's route constraints are checked before its controller runs, and an action two
  controllers of the dashboard route is refused until `controller:` names one.
- A routed action that answers a 4xx or 5xx status spends its `preview_token`, since the controller
  may have done part of its work before answering.
- A `run` block's record is looked up in the resource's `MCP_BASE_SCOPE`.
- File params reach `on_tool_call` as their filename and size, not their content.
- `mcp_excluded_action name, reason:` records a custom route kept out of the MCP on purpose.
- `Administrate::MCP::Actions::Coverage`, for a host spec that fails when a custom admin route is
  neither declared nor excluded, with a baseline of routes still undecided.
- `config.actions`: `sign_in`, `host`, `token_store`, `environment` and `preview_ttl`.
- `Authorization::Base#defines?`, which tells whether an adapter decides a predicate; the Pundit
  adapter answers whether the policy defines it.

## [0.7.1] - 2026-12-18

### Added

- `write_rejected` and `write_mismatch` categories for `report_mcp_improvement`, for a write tool
  that refused a change the person needed, or that previewed or saved something other than what was
  asked. The tool's description tells the client when to use them.
- A `missing_action` category for `report_mcp_improvement`, which the client sends unprompted
  when the person asks for an admin action no tool offers.

### Fixed

- An unstructured tool result no longer carries `"structuredContent": null` with `mcp` 1.13, which sends
  the key whenever it is passed, even as nil.

## [0.7.0] - 2026-11-20

### Added

- Skills, the server side of the MCP Skills extension (SEP-2640). `config.skill_paths` names
  directories of skills, each with its `SKILL.md`; the server then declares the
  `io.modelcontextprotocol/skills` extension and serves them with their files. `config.skill_visible`
  decides per request which skills are listed and readable. Without `skill_paths`, nothing changes.
  See [Skills](docs/skills.md).

### Changed

- The `mcp` dependency is now `~> 1.10`, for its Skills extension.

### Fixed

- The name of a dynamically registered OAuth client keeps its quotes and ampersands as typed. With
  recent `actionview` releases, stripping its HTML tags also escaped them, storing `&quot;` for `"`.

## [0.6.0] - 2026-10-28

### Added

- Tool views, the server side of the MCP Apps extension (SEP-1865), off until a host sets
  `config.tool_views = true`. The server then declares the `io.modelcontextprotocol/ui` extension,
  publishes each linked view as a `ui://<server-name>/<view>` resource, and links tools to them in
  `_meta.ui.resourceUri`. `admin_resource_list` and `admin_resource_show` render in a resource view
  that pages, sorts, searches and follows associations through `tools/call`, and add a
  `_meta["administrate-mcp/view"]` entry to their result describing the returned fields;
  `sidekiq_stats` and `sidekiq_retries` render in a Sidekiq view; an `mcp_action` renders in the
  resource view, which confirms the action and loads the record it saved. A host builds its own view by
  subclassing `Administrate::MCP::ToolView` and links it with `tool_view` on a tool or `view:` on an
  `mcp_action`. `config.tool_view_csp` declares the origins views may load from. A view tells the
  client what is on screen by resource and id only, and field hints name only resources the caller
  can list. With views off, `tools/list`, `resources/list` and every tool result are unchanged. See
  [Tool views](docs/tool-views.md).
- A `missing_view` category for `report_mcp_improvement`, for a result that would be easier to
  browse or act on as a tool view. It is stored as `6`.

## [0.5.0] - 2026-10-22

### Added

- An `mcp_action` block can send data back to the client. It returns
  `Administrate::MCP::ActionResult.success(record:, data:)`, or any result object answering
  `mcp_data`, and the answer gains a `data` key next to `status`, `model`, `id` and `action`, which
  are unchanged. The record, optional, goes through the same checks as a record returned directly,
  so an unsaved or invalid one is still an error and a collection action still answers its `id`.
  `ActionResult.failure(message, data:)` is an error whose first content block is the message, as
  before; when there is data, a second block carries `{ "error": message, "data": … }` as JSON and
  the result's `structuredContent` carries the same object. The data must be a Hash of plain JSON
  values nested at most 32 levels deep, with valid UTF-8 strings; the engine encodes a copy
  built from those values, never the host's objects, and its JSON may be at most
  `config.action_data_max_bytes` (new, 32 KB by default, `nil` for no limit). Anything else is
  answered as an error naming the offending path and saying the action ran. A plain Hash returned
  by a block is still not sent back. See
  [Returning data from an action](docs/dashboards.md#returning-data-from-an-action).

### Changed

- A successful `mcp_action` call now also returns its answer as the result's `structuredContent`,
  the same object as the JSON in its text content, which is unchanged.
- A tool error may now carry a second content block. Clients that read only the first block still
  get the message on its own; only failures that return data add the second block.

## [0.4.0] - 2026-10-21

### Added

- Collection-level write actions: `mcp_action name, on: :collection, ...` publishes a tool with no
  `id` in its input schema. Nothing is loaded; the block receives `admin:` and `params:`, and the
  authorization predicate, `<name>?` by default as for member actions and overridable with
  `predicate:` or `pundit:`, is checked against a new instance of the model through
  `config.authorization`, when the tool list is built and on every call. The `write` scope gate,
  the `on_tool_call` audit and the error reporting work as for member actions, and the tool keeps
  the `<resource>_<action>` name. When the block returns an Active Record object, the response
  includes its primary key as `id`. `on: :member` stays the default.
- Presigned uploads for Shrine attachments, off until `config.uploads.enabled` is set. The
  `uploads_prepare` tool takes the target action's `tool` name, an `attribute` and `files`, an
  object of filename to size in bytes. It is only published to, and only answers, a caller
  authorized for an action that accepts uploads for that attribute. It records an
  `administrate_mcp_upload_batches` row and returns `{ filename => { upload_id, method, url,
  fields } }`, one presigned `POST` per file whose policy bounds the content length. An
  `mcp_action` declared with `uploads:` (`true`, a list of attributes, or per-attribute
  `content_types:` and `max_size:`) takes an optional `<attribute>_upload_id` for each attachment
  attribute; the engine resolves it and the block receives the file as `params[:<attribute>]`.
  Resolving checks the owning admin (another admin's id is not found), the action and attribute
  the upload was prepared for, the batch expiry, that the file was uploaded, and its real size
  and content type, on a copy under a key no URL points to; the copy is reused if the same id is
  passed again. Defaults: png, jpeg and webp, 10 MB, 10 files per call, 15-minute URLs, 1-hour
  batches. `Administrate::MCP::CleanExpiredUploadBatches` deletes expired batches. The default
  storage is the Shrine `:cache` storage, replaceable through `config.uploads.storage`; the gem
  gains no dependency. Hosts that enable uploads need the new migration
  (`bin/rails administrate_mcp:install:migrations`).

### Changed

- **Behaviour change for hosts:** an `mcp_action` block that returns an Active Record object that
  was never saved or has errors is now reported as an error, with the record's validation messages,
  instead of `status: ok`. A record the block destroyed is still a success. A block that returns
  `false`, as `record.update(...)` does on a validation error and `record.destroy` does when a
  callback aborts it, is now an error too, with the loaded record's validation messages for a member
  action when it has any. A block that returned `false` to mean success must return something else.

## [0.3.1] - 2026-10-20

### Security

- A `tools/call` argument named `admin` no longer replaces the authenticated admin passed to a
  tool's `execute` and to `mcp_action` blocks
  ([GHSA-vv7c-hhjc-fhq8](https://github.com/sorare/administrate-mcp/security/advisories/GHSA-vv7c-hhjc-fhq8)).
  The call is now refused with a tool error. For built-in and host-defined tools, the refusal comes
  after the scope and role checks, and the `on_tool_call` hook still reports the call under the
  authenticated admin, with the refused argument in `arguments`. The tools generated from
  `mcp_action` refuse it while validating arguments, before the hook runs.

### Changed

- **Behaviour change for hosts:** a tool that declares an input property named `admin` now raises
  `ArgumentError` when its class is loaded, and an `mcp_action` param named `admin` or `id` raises
  `ArgumentError` when the dashboard is loaded. Rename the property or param.
- **Behaviour change for clients:** the tools generated from `mcp_action` declarations now reject
  arguments they do not declare, with an `Invalid arguments` tool error, instead of passing them to
  the block in `params`.

## [0.3.0] - 2026-10-02

### Changed

- **Behaviour change for clients:** two failures of `admin_resource_list_resources`,
  `admin_resource_list` and `admin_resource_show` now return HTTP 200 with a tool error
  (`result.isError: true`) instead of HTTP 403 with `X-Auth-Error: forbidden` and JSON-RPC code
  -32003. Clients such as Claude showed that 403 as an authentication failure and dropped the message:
  - An unknown resource name. The message says the name is not registered and lists up to five
    close registered names, taken only from the resources the caller can read.
  - A registered resource the caller may not read. The message is "Resource `<name>` exists but you
    are not authorized to list it" (or "show it"), followed by the authorization adapter's own
    message when the host wrote one. The old 403 body already told the two cases apart
    (`Unknown resource: …` against `Not authorized to show? <Model>`); the difference is that
    clients now display it.

  A tool-level refusal, a missing OAuth scope or a required role, is still a 403 for now
  ([#11](https://github.com/sorare/administrate-mcp/issues/11)). The per-resource denial is raised
  as `Administrate::MCP::ResourceForbiddenError`, a subclass of `UnauthorizedError`, so host code
  that rescues `UnauthorizedError` still catches it.

### Fixed

- A `subscriptions/listen` request no longer raises `NoMethodError` in the host's Rack stack. The
  `mcp` gem answers it with a streaming SSE body meant to stay open, which the engine's controller
  cannot serve; the transport is now built with `serve_subscriptions_listen: false`, so the method
  is answered with HTTP 404 and JSON-RPC error `-32601` like any unimplemented method, and
  `server/discover` stops advertising the `listChanged` and `subscribe` capability flags.

## [0.2.0] - 2026-09-22

### Added

- The admin console for the engine's own tables: the `Administrate::MCP::ApiKeyDashboard` and
  `Administrate::MCP::FeedbackDashboard` base dashboards, and the `Administrate::MCP::ApiKeysAdmin`
  and `Administrate::MCP::FeedbacksAdmin` controller concerns. A host subclasses each dashboard
  under the name its own inflections give `administrate_mcp_api_key_dashboard.rb`, which differs
  between an application that registers MCP as an acronym and one that does not. The concern goes in
  a controller of the host's own, which keeps its base controller, authentication and policies; the
  engine supplies the resource wiring, key generation, the one-time plaintext in the flash, and
  revocation. Write-enabled keys are refused until the host overrides `mcp_write_access_allowed?`.
- `config.admin_foreign_key`, defaulting to `:admin_id`, so a host whose admin table already has a
  differently named foreign key can keep that column name instead of renaming it. The association
  stays called `admin` everywhere in the engine's API; only the column it reads and writes changes.
- `config.persist_feedback`, defaulting to `false`, so a host can use `report_mcp_improvement` and
  `on_feedback` as a plain signal without carrying the `administrate_mcp_feedbacks` table, its model
  or its migration. Set it to `true` for the previous behaviour: the report is persisted before
  `on_feedback` runs, and the dashboard and `CleanOldFeedbacks` housekeeping become meaningful.
- `config.feedback_tool`, defaulting to `true`, to stop publishing `report_mcp_improvement`
  altogether.

### Changed

- `on_feedback` is now called with a `FeedbackReport`, a plain value object, instead of a persisted
  `Feedback` record. A host reading attributes off the argument (`category`, `suggestion`,
  `resource_name`, `admin`, `api_key`) sees no difference; a host that relied on it being an
  `ActiveRecord` instance, for example calling `.save`, `.update` or `.reload` on it, or expecting
  `.persisted?` to be true, must update its `on_feedback` hook. When `config.persist_feedback` is
  `true` the persisted record is still reachable, as `report.record`.

## [0.1.0] - 2026-09-22

### Added

- Rails engine exposing Administrate dashboards over the Model Context Protocol.
- Three generic tools built from a host's dashboards: `admin_resource_list_resources`,
  `admin_resource_list`, `admin_resource_show`.
- `report_mcp_improvement`, a feedback tool so users can report what the server got wrong, stored
  through `Administrate::MCP::Feedback` and cleaned up with `CleanOldFeedbacks`.
- Two optional Sidekiq tools, `sidekiq_stats` and `sidekiq_retries`, backed by a host-supplied
  `sidekiq_stats_provider`.
- `mcp_action`, a dashboard macro that publishes a host-declared write action as its own tool.
- API key authentication: tokens are generated with a configurable prefix
  (`api_key_token_prefix`), stored only as a SHA-256 digest, and default to read-only unless
  granted write access.
- A complete OAuth 2.1 authorization server: Dynamic Client Registration, a consent screen, PKCE,
  refresh tokens, and the discovery documents clients need to find all of it. Access tokens last a
  week, authorization codes ten minutes, and refreshing revokes the old token.
- `config.oauth = false` to turn the built-in OAuth server off for hosts where something in front
  of the application, such as Cloudflare Access managed OAuth, already runs one.
- `config.identity_fallback`, an extension point consulted only when no credential the engine
  issued matches, for hosts that authenticate the caller before the request reaches Rails.
- `Administrate::MCP::CloudflareAccess`, a verifier for the assertion Cloudflare Access attaches to
  a request, ready to use as an `identity_fallback`.
- `config.admin_active`, checked on every authenticated call, so a host can revoke every credential
  an admin holds by deactivating the admin in one place.
- Two authorization adapters, `Authorization::Permissive` and `Authorization::Pundit`, plus
  per-tool role gating through `requires_roles` and `config.default_required_roles`.
- `FastSearch`, a subclass of `Administrate::Search` that searches exactly by default, with `*` as
  the only wildcard, and casts every compared column to text so a plain word searched against a
  uuid column returns no rows instead of raising.
- Dashboard-level MCP declarations: `MCP_BASE_SCOPE`, `MCP_SKIPPED_ATTRIBUTES`, `mcp_value` on a
  field, and collection filters.
- `Administrate::MCP::RackAttack.throttles`, a set of recommended Rack::Attack throttles for the
  OAuth endpoints, for hosts that already depend on rack-attack.
- Migrations for `administrate_mcp_api_keys`, `administrate_mcp_feedbacks`,
  `administrate_mcp_oauth_applications`, `administrate_mcp_oauth_access_grants` and
  `administrate_mcp_oauth_access_tokens`, all using uuid primary keys, an indexed but
  unconstrained uuid `admin_id`, and array columns for `redirect_uris` and `grant_types`.

### Security

- OAuth access tokens, refresh tokens and authorization codes are now stored as SHA-256 digests
  (`token_digest`, `refresh_token_digest`) instead of plaintext, matching how API keys were already
  stored. The plaintext is handed to the caller once, when it is issued, and is not recoverable
  afterwards. This changes the schema of the authorization tables migration, so installations that
  took the gem from git before 0.1.0 must reinstall its migrations rather than migrate
  incrementally.

[Unreleased]: https://github.com/sorare/administrate-mcp/compare/v0.15.0...HEAD
[0.15.0]: https://github.com/sorare/administrate-mcp/compare/v0.14.0...v0.15.0
[0.14.0]: https://github.com/sorare/administrate-mcp/compare/v0.13.0...v0.14.0
[0.13.0]: https://github.com/sorare/administrate-mcp/compare/v0.12.0...v0.13.0
[0.12.0]: https://github.com/sorare/administrate-mcp/compare/v0.11.0...v0.12.0
[0.11.0]: https://github.com/sorare/administrate-mcp/compare/v0.10.0...v0.11.0
[0.10.0]: https://github.com/sorare/administrate-mcp/compare/v0.9.0...v0.10.0
[0.9.0]: https://github.com/sorare/administrate-mcp/compare/v0.8.1...v0.9.0
[0.8.1]: https://github.com/sorare/administrate-mcp/compare/v0.8.0...v0.8.1
[0.8.0]: https://github.com/sorare/administrate-mcp/compare/v0.7.1...v0.8.0
[0.7.1]: https://github.com/sorare/administrate-mcp/compare/v0.7.0...v0.7.1
[0.7.0]: https://github.com/sorare/administrate-mcp/compare/v0.6.0...v0.7.0
[0.6.0]: https://github.com/sorare/administrate-mcp/compare/v0.5.0...v0.6.0
[0.5.0]: https://github.com/sorare/administrate-mcp/compare/v0.4.0...v0.5.0
[0.4.0]: https://github.com/sorare/administrate-mcp/compare/v0.3.1...v0.4.0
[0.3.1]: https://github.com/sorare/administrate-mcp/compare/v0.3.0...v0.3.1
[0.3.0]: https://github.com/sorare/administrate-mcp/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/sorare/administrate-mcp/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/sorare/administrate-mcp/releases/tag/v0.1.0
