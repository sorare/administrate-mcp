# Dashboard declarations

[Back to README](../README.md)

```ruby
class OrderDashboard < Administrate::BaseDashboard
  MCP_DESCRIPTION = 'Customer orders, including the cancelled ones the UI hides by default.'
  MCP_BASE_SCOPE = -> { Order.unscope(where: :state) }

  COLLECTION_FILTERS = {
    unpaid: ->(scope) { scope.where(paid_at: nil) },
    for_country: ->(scope, code) { scope.where(country: code) }
  }.freeze

  mcp_action :refund, reversible: false do
    description 'Refund the order to the card it was paid with.'
    param :reason, :string, description: 'Why the order is being refunded.'
  end
end
```

Every `MCP_` constant, `COLLECTION_FILTERS`, `mcp_action` and `mcp_excluded_action` is read off the
dashboard itself, never inherited, so
a constant of the same name defined at the top level of your application, or on a shared dashboard
base class, is not applied to every resource. A subclass that wants one declares it.

- `MCP_DESCRIPTION` tells the client what the resource is. The catalog
  (`admin_resource_list_resources` without a resource) gives its first sentence, at most 160
  characters; the detail of one resource gives all of it. Put what a caller needs to pick the
  resource in that first sentence.
- `MCP_SKIPPED_ATTRIBUTES = %i[email]` keeps attributes visible in the admin UI but out of MCP
  reads, listings, field selection, search and sorting. Naming an association also removes its
  foreign key filter; declare the filter in `COLLECTION_FILTERS` to keep it.
- `MCP_EXPOSED = false` leaves the dashboard out of the MCP registry entirely, and other resources do
  not expand or search an association to its model. The engine's own dashboards
  (`Administrate::MCP::ApiKeyDashboard` and `Administrate::MCP::FeedbackDashboard`) and their
  subclasses are left out by default; `MCP_EXPOSED = true` on a subclass exposes it.
- Namespaced models work through the dashboard's own `self.model`, as in Administrate.
- `MCP_BASE_SCOPE` replaces the model's default scope for MCP reads, mirroring an admin controller's
  `scoped_resource`. The model needs a primary key: without one, a has-many to it answers `null` and
  the error goes to `config.on_error`.
- `COLLECTION_FILTERS` are published as filters; a one-argument lambda is a boolean filter, applied
  for `true` and refused for any other value, `false` included, a two-argument one takes a value. Foreign key columns are filterable without being declared. A
  filter name that is neither is refused, in `filters` and as `name:value` in `query`, rather than
  ignored.
- An instance method `hidden_filters`, returning filter names, hides them from the admin the
  dashboard is built for, as a controller that hides filters from admins without a role does. A
  hidden filter, dashboard filter or foreign key, is not listed by `admin_resource_list_resources`
  and is refused by `admin_resource_list` as unknown. The engine builds the dashboard with `new`,
  without arguments, while it serves the admin's call: a dashboard that depends on the admin reads
  it from the host's own per-request state, which `instrument` or `on_tool_call` can set.
- `mcp_action` declares a custom admin action the client may run through `admin_resource_action`,
  and `mcp_excluded_action` records one kept out on purpose. Both are described in
  [Declaring actions](../README.md#declaring-actions).

## Returning data from an action

An action with a `run` block answers `{ status, resource, action, record }` by default, as JSON text
and, identically, as the result's `structuredContent`. When the client needs more than that, such as
what an import created and what it skipped, the block returns an `Administrate::MCP::ActionResult`
and the answer gains a `data` key:

```ruby
mcp_action :import_batch, on: :collection, predicate: :create?, reversible: true do
  description 'Import orders from a marketplace export.'
  param :references, :array, items: :string, description: 'The marketplace order references.'
  run do |admin:, params:|
    report = Orders::ImportBatch.call!(references: params[:references], admin:)
    next Administrate::MCP::ActionResult.failure('No order matched', data: { unknown: report.unknown }) if report.empty?

    Administrate::MCP::ActionResult.success(record: report.batch,
                                            data: { created: report.created.size, unknown: report.unknown })
  end
end
```

```json
{
  "status": "done",
  "resource": "order",
  "action": "import_batch",
  "record": { "id": 42, "name": "Import batch #42" },
  "data": { "created": 3, "unknown": ["X-9"] }
}
```

- `ActionResult.success(record:, data:)`: `record` is optional and is checked as if the block had
  returned it, so an unsaved or invalid record is still an error, and a collection action still
  answers it as `record`.
- `ActionResult.failure(message, data:)` is an error with `message`, or `<action> failed` without
  one, inside a sentence telling the client the preview token is spent and the action may have done
  part of its work. The error's first content block stays that sentence alone. When there is data, a second block
  carries `{ "error": message, "data": … }` as JSON, and the result's `structuredContent` carries the
  same object, so clients that only read the content still see the data.
- These two are the only constructors. Any result object that answers `mcp_data` with a Hash works
  the same way, so a host's own service result can carry its data without being wrapped; `success?`
  and `error` are read from it as for any other result.
- A plain Hash returned by the block is not sent back, as before: data reaches the client only when
  the block asks for it, never because a service happened to return a Hash.
- `data` must be a Hash of JSON values: Hashes with String or Symbol keys, Arrays, Strings, Symbols,
  Integers, finite Floats, `true`, `false` and `nil`, nested at most 32 levels deep. Strings and
  keys must be valid UTF-8 or convertible to it, so check bytes read from a file. Convert
  anything else, such as a time (`at.iso8601`) or a record (`record.id`), yourself. The engine
  encodes a plain copy it builds from those values, so an object's own `as_json` never runs, and a
  key given both as a String and as a Symbol is refused rather than sent twice. The copy's JSON may
  be at most `config.action_data_max_bytes` (32 KB by default; `nil` removes the limit), so that an
  action cannot fill the client's context. Return counts and the few items the client must act on,
  not every row.
- Data that breaks a rule is answered as an error naming the offending path, for example
  `data.report.rows[1] (Object) is not a JSON value`. The block has already run by then, so the
  message says the action ran: fix the action rather than retrying the call.
- `data` reaches the client as it is, without the protections fields get from
  `skipped_field_classes` and the field serializers. Don't return secrets, tokens or credentials. A
  download URL is a bearer credential that ends up in transcripts and client logs, so make it
  short-lived. Strings that came from end users (names, notes, references) are untrusted text in the
  model's context, as they are in any field.

## Search

The `admin_resource_list` tool's `query` argument matches exactly by default, so searching for an id
or a slug does not also match every row that merely contains it. `*` is the only wildcard. The columns
are compared as text, except a uuid column, such as an `id`:

- a complete uuid is compared as a uuid, so the index on the column serves the search. When it is the primary
  key of a record and that key is the only uuid column searched, that record is the only answer; `*<uuid>*` also
  finds those that hold it in a text column
- a part of a uuid, such as `0a1b2c3d*`, is compared with the text of the column, which reads the whole table
  unless an index covers that text
- a term no uuid can contain leaves the column out, rather than raising an error

The `filters` apply first, so the search reads only the records they keep. When the exact search finds
nothing among those, the tool falls back to Administrate's own search, which matches
rows that contain the term. `meta.match` says which one answered: `exact` or `fuzzy`. A fuzzy page
can hold a record the caller did not mean, so the tool description asks to confirm it first.

Both search the attributes the dashboard's `search_attributes` returns, without those the MCP never
reads: the `MCP_SKIPPED_ATTRIBUTES` and the fields of a class in `skipped_field_classes`. The
`searchable_fields` of an association follow the same rule, read from the dashboard of the
associated model, and none is searched when that dashboard is left out of the MCP.

Search is implemented by `FastSearch`, a subclass of `Administrate::Search` that calls methods that
class treats as internal (`search_attributes`, `searchable_fields`, `query_table_name`,
`column_to_query`). That is why the gemspec pins `administrate` below 2.0.
