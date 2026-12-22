# Dashboard declarations

[Back to README](../README.md)

This page lists what a dashboard declares to shape its MCP resource, and what an action sends back.

- [An example](#an-example)
- [Constants](#constants)
- [`COLLECTION_FILTERS`](#collection_filters)
- [Hiding filters from some admins](#hiding-filters-from-some-admins)
- [Actions](#actions)
- [Returning data from an action](#returning-data-from-an-action)

## An example

```ruby
class OrderDashboard < Administrate::BaseDashboard
  MCP_DESCRIPTION = 'Customer orders, including the cancelled ones the UI hides by default.'
  MCP_BASE_SCOPE = -> { Order.unscope(where: :state) }
  MCP_SKIPPED_ATTRIBUTES = %i[email].freeze

  COLLECTION_FILTERS = {
    unpaid: ->(scope) { scope.where(paid_at: nil) },
    for_country: ->(scope, code) { scope.where(country: code) }
  }.freeze

  mcp_action :refund, reversible: false do
    description 'Refund the order to the card it was paid with.'
    param :reason, :string, description: 'Why the order is refunded.', enum: %w[damaged late other]
  end
end
```

## Constants

| Constant | Meaning |
| --- | --- |
| `MCP_DESCRIPTION` | Tells the client what the resource is. |
| `MCP_BASE_SCOPE` | Proc returning a relation. It replaces the model's default scope for the MCP. |
| `MCP_SKIPPED_ATTRIBUTES` | Attributes visible in the admin UI but hidden from the MCP. |
| `MCP_EXPOSED` | `false` leaves the dashboard out of the MCP. |
| `MCP_WRITE_EXCLUDED_ENVS` | Environments where `admin_resource_write` does not write this resource. See [Writes](writes.md#what-the-engine-checks). |
| `COLLECTION_FILTERS` | Filters the client can apply. |

Every `MCP_` constant, `COLLECTION_FILTERS`, `mcp_action` and `mcp_excluded_action` is read off the
dashboard itself, never inherited. A constant of the same name at the top level of your application,
or on a shared dashboard base class, does not apply to every resource. A subclass that wants one
declares it. (A `name:value` word in a search query is handled by Administrate's search, which does
see an inherited `COLLECTION_FILTERS`.)

**`MCP_DESCRIPTION`.** The catalog (`admin_resource_list_resources` without a resource) gives its
first sentence, at most 160 characters; the detail of one resource gives all of it. Put what a caller
needs to pick the resource in that first sentence.

**`MCP_BASE_SCOPE`** mirrors an admin controller's `scoped_resource`. It applies to the reads,
including associations counted or expanded from other resources, and to the lookup of records that
an action or a write targets. The model needs a primary key: without one, a has-many to it answers
`null` and the error goes to `config.on_error`.

**`MCP_SKIPPED_ATTRIBUTES`** keeps attributes out of MCP reads, listings, field selection, search and
sorting. Naming an association also removes its foreign key filter; declare the filter in
`COLLECTION_FILTERS` to keep it.

**`MCP_EXPOSED = false`** leaves the dashboard out of the registry, and other resources do not expand
or search an association to its model. The engine's own dashboards
(`Administrate::MCP::ApiKeyDashboard` and `Administrate::MCP::FeedbackDashboard`) and their subclasses
are left out by default; `MCP_EXPOSED = true` on a subclass exposes it. See
[Listing the engine's tables](admin-integration.md#listing-the-engines-tables-over-the-protocol).

Namespaced models work through the dashboard's own `self.model`, as in Administrate. See
[Resource names](tools.md#resource-names).

## `COLLECTION_FILTERS`

Each entry is published as a filter of `admin_resource_list`.

| Lambda | Filter |
| --- | --- |
| One argument, `->(scope)` | A toggle: applied for `true` (or `"true"`), and refused for any other value, `false` included. |
| Two arguments, `->(scope, value)` | Takes a value. |

Foreign key columns are filterable without being declared. A name in `filters` that is neither a
filter nor a foreign key is refused rather than ignored. How filters work in a search query is
described in [Search](tools.md#search).

## Hiding filters from some admins

An instance method `hidden_filters`, returning filter names, hides them from the admin the dashboard
is built for, as a controller that hides filters from admins without a role does. A hidden filter,
declared or foreign key, is not listed by `admin_resource_list_resources`, and
`admin_resource_list` refuses it as unknown.

The engine builds the dashboard with `new`, without arguments, while it serves the admin's call. A
dashboard that depends on the admin reads it from your application's own per-request state, which
`config.instrument` or `config.on_tool_call` can set.

## Actions

`mcp_action` declares a custom admin action that the client may run through `admin_resource_action`,
and `mcp_excluded_action` records one kept out on purpose. See [Declaring actions](actions.md).

## Returning data from an action

By default, an action with a `run` block answers `status`, `environment`, `resource`, `action` and
`record`, as JSON text and, identically, as the result's `structuredContent`. When the client needs
more, such as what an import created and what it skipped, the block returns an
`Administrate::MCP::ActionResult`, and the answer gains a `data` key:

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
  "environment": "production",
  "resource": "order",
  "action": "import_batch",
  "record": { "id": 42, "name": "Import batch #42" },
  "data": { "created": 3, "unknown": ["X-9"] }
}
```

### The two constructors

- `ActionResult.success(record:, data:)`: `record` is optional and is checked as if the block had
  returned it, so an unsaved or invalid record is still an error, and a collection action still
  answers it as `record`.
- `ActionResult.failure(message, data:)` is an error with `message`, or `<action> failed` without
  one, inside a sentence telling the client that the preview token is spent and the action may have
  done part of its work. The error's first content block stays that sentence alone. With data, a
  second block carries `{ "error": message, "data": … }` as JSON, and `structuredContent` carries the
  same object, so clients that read only the content still see the data.

These are the only constructors. Any result object that answers `mcp_data` with a Hash works the same
way, so your own service result can carry its data without being wrapped; `success?` and `error` are
read from it as for any result.

A plain Hash returned by the block is not sent back: data reaches the client only when the block asks
for it, never because a service happened to return a Hash.

### What `data` may hold

`data` must be a Hash of JSON values:

- Hashes with String or Symbol keys, Arrays, Strings, Symbols, Integers, finite Floats, `true`,
  `false` and `nil`;
- nested at most 32 levels deep;
- with Strings and keys that are valid UTF-8 or convertible to it, so check bytes read from a file.

Convert anything else yourself, such as a time (`at.iso8601`) or a record (`record.id`). The engine
encodes a plain copy that it builds from those values, so an object's own `as_json` never runs, and a
key given both as a String and as a Symbol is refused rather than sent twice.

The JSON of that copy may be at most `config.action_data_max_bytes` (32 KB by default; `nil` removes
the limit), so that an action cannot fill the client's context. Return counts and the few items the
client must act on, not every row.

Data that breaks a rule is answered as an error that names the offending path, for example
`data.report.rows[1] (Object) is not a JSON value`. The block has already run by then, so the message
says that the action ran: fix the action rather than retry the call.

### What not to return

`data` reaches the client as it is, without the protections that fields get from
`skipped_field_classes` and the field serializers. Do not return secrets, tokens or credentials. A
download URL is a bearer credential that ends up in transcripts and client logs, so make it
short-lived. Strings that came from end users (names, notes, references) are untrusted text in the
model's context, as they are in any field.
