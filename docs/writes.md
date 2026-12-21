# Creating and updating records

`admin_resource_write` creates a record (without `id`) or updates one (with `id`) through the
resource's own Administrate form: the engine posts the attributes to the controller's `create` or
`update`, in the process, as the form would. The form's permitted attributes, the controller, its
policy and the model's validations decide everything; the engine adds no rule of its own beyond the
ones below.

It is off by default. Enable it once the controllers it will reach are ready:

```ruby
Administrate::MCP.configure do |c|
  c.writes.enabled = true

  # Required: how the admin is signed into the request the controller gets (shared with routed actions).
  c.actions.sign_in = ->(env, admin) { ... }
end
```

The tool is published to callers with the `write` scope. Like every tool, it is gated by
`default_required_roles`; clear them for this tool with
`Administrate::MCP::Tools::AdminResourceWrite.requires_roles` when the controllers authorize writes
themselves.

## Two calls

1. Without `preview_token`: nothing is written. The engine runs the controller with its `create` or
   `update` replaced by "build the record, authorize it, validate it", inside a database transaction
   it rolls back. It answers the record the form would create (`read_back`) or the changes an update
   would make (`changes`, each with `before` and `after`), and a `preview_token`. A change to an
   attribute the call did not set, as a controller that resets a field or a callback makes, is
   listed apart, under `unrequested_changes`, and the instruction asks to show it. A refusal answers
   `errors`, `attributes`, the names of every attribute the form posts, and `attributes_schema`,
   the JSON schema of the attributes the errors name, or of the attributes given when no error names
   one. A call with `attributes: {}` answers the schema of every attribute the form posts.
2. With that token and the exact same arguments: the controller's real `create` or `update` runs.

A token is signed for the admin, the resource, the arguments and, for an update, the record's stored
attributes. It writes once, within `config.actions.preview_ttl`, and is refused once the record
changed. Its single use is kept in `config.actions.token_store`, the store action tokens use, with
the same requirements: see [Action settings](../README.md#action-settings).

**A preview writes nothing to the database.** It runs the controller's before_actions, the form's
attribute setters and the model's validations, while Active Record refuses every INSERT, UPDATE and
DELETE on every connection, a second database's included, inside a transaction it rolls back. A preview whose code writes answers an error, and
nothing is written. Those hooks must have no side effect outside the database either: jobs, mails,
HTTP calls and the like run for real.

On an update, the ids of a has-many or has-many-through association (`<name>_ids`) are not assigned
in the preview, since assigning them writes the join rows at once: the preview shows them before
and after, and the write assigns them. A validation that reads such an association does not see
the new ids in the preview.

The preview request carries `request.env['administrate_mcp.preview'] = true` as well as
`request.env['administrate_mcp.action']`. A controller or callback with side effects outside the
database skips them on a preview.

The preview replaces the controller's `create` and `update`. Checks or side effects a host adds in
those two methods run at the write only, not in the preview.

Requests go to the controller in the process, so the host's Rack middleware (IP allowlists, rate
limits) does not see them.

## What the engine checks

- The resource is in the registry, its controller routes the action (`Actions::Routes`), and its
  model is not rejected: the admin class, `Administrate::MCP::ApiKey`, and
  `config.writes.rejected_models` are never written. A record whose own class is one of them is refused too when
  it is reached through the dashboard of its parent class, and so is a create or an update that would make a
  record one of them through its single-table inheritance column.
- A dashboard that declares `MCP_WRITE_EXCLUDED_ENVS = %w[production]` is not written in those
  environments (`config.actions.environment`).
- The authorization adapter decides `create?` (against a new instance) or `update?` (against the
  record) when it defines that predicate, as for routed actions. The controller authorizes again.
- An attribute the form does not permit is refused rather than dropped, and so is one the controller
  drops. A controller may post an attribute of its form to the model under another name: the attribute is
  accepted when the record's reader of the same name holds the value given, in the same format (a time or
  a decimal written another way is refused).
- An update that changes nothing is refused.
- A record that can wait in a draft state is created in it: a boolean column named in
  `config.writes.live_flags` (`active enabled published live`) must be false, and an enum or AASM
  state with a value in `config.writes.draft_states` (`draft unpublished inactive pending created`)
  must hold one, when the new form sets that column. When the controller posts an attribute under another
  name, the columns the create changes from their database default are checked too. Going live is an update of its own, whose preview
  says so.
- A create or an update that sets a date column named in `config.writes.live_dates` (`publish_at
  published_at`) is accepted, and its preview asks to say when the record goes live.

- A `Polymorphic` field takes the GlobalID of a record of one of its `classes`.
- An attachment (a field serialized as `:attachment`, such as `Administrate::Field::Shrine`) takes
  `<attribute>_upload_id`, an upload from `uploads_prepare` with `write: "create"` or `"update"`,
  checked as for an action and posted under the attribute's own name. A value given to the
  attachment attribute itself is refused. See
  [Presigned uploads](uploads.md#through-admin_resource_write).

The controller's refusal answers a tool error: a 401 or 403, `Administrate::NotAuthorizedError`, or a
redirect with an alert at the preview.

A write that fails with a 4xx, or with errors on the record, saved nothing, and its token can write
again. Any other failure may have saved, so its token stays spent.

An update whose controller redirects with an alert (`flash[:alert]` or `flash[:error]`) while the
record's shown columns and association ids are unchanged is a failure, with the alert as its error,
even when the redirect goes to the record's show page, as a controller does when a service object
refuses the change. An alert on a record that did change stays a warning.

Records are looked up in the dashboard's `MCP_BASE_SCOPE`, as the read tools look them up.

Two updates of one record previewed separately can both pass the record check if they are written
at the same time. The check covers the record's own columns, not its associations.

`config.writes.rejected_models` should list every model that grants admin access, such as a model
that assigns roles.

## What the answers show

`read_back` and `changes` list the columns behind the dashboard's `ATTRIBUTE_TYPES` (a `belongs_to`
shows its foreign key, and its type column when polymorphic), except `id` and timestamps. An
attribute the call sets that is not one of these columns, such as a `store_accessor`, a rich text or
another virtual attribute, is read through the record's reader of that name, before and after, and
shown with them. When the record has no such reader, or its reader answers anything but plain data
(such as a record), writes to the database or does not follow the value given, the attribute is listed under `not_read_back`, as given, and the instruction
asks to say its effect could not be checked. No other column or attribute is shown. A `belongs_to`
foreign key is shown as `{ id, name }`, with `type` too when polymorphic, so the person confirming
sees which record it points to: `name` is the `display_resource` of the linked model's dashboard.
The record is looked up once, by the key the association declares, in that resource's
`MCP_BASE_SCOPE` and the admin's authorization scope. The bare id is shown instead when the linked
model has no dashboard, the admin cannot list that resource (`index?`) or show that record
(`show?`), no such record is found, or `display_resource` raises. An association the form sets
through ids (`HasMany`, such as `tag_ids`) is shown as the sorted ids before and after. Nested
attributes are listed under `not_read_back`. An attribute in `MCP_SKIPPED_ATTRIBUTES` (with the
foreign key or the ids of an association), a field of a skipped class
(`Administrate::Field::Password` by default) or an encrypted attribute is shown as `[FILTERED]`, and
is filtered from the arguments the `on_tool_call` hook receives. A time is shown in each zone of
`config.writes.time_zones` (`{ 'utc' => 'UTC' }` by default). An attachment the call sets from an
upload is shown by the `filename`, `size` and `mime_type` of its file, never its content.

## Host field classes

Built in: `Boolean`, `Number`, `HasMany` (an array of ids), `Date`, `DateTime`, `Time` (ISO 8601),
`Select` (an enum of its options) and `Polymorphic` (a GlobalID string, posted as Administrate's
`type`/`value` pair). Any other field is a string, posted as given. A host field class that posts
another shape, or that has a JSON schema, registers it:

```ruby
c.writes.register_field(
  'JsonField',
  form_value: ->(value) { value.is_a?(Hash) || value.is_a?(Array) ? value.to_json : value },
  schema: ->(field) { field.schema } # the field as the form builds it
)
```

A field whose `permitted_attribute` is a hash of keys (one input per key, such as a field per
locale) posts a hash. It is described as an array unless its class registers a schema.

A registered schema is narrowed to the `oneOf` variant the given value picks, and the parts it
repeats are written once under `$defs`. When several attributes carry `definitions` or `$defs`
that agree, they are written once at the root of `attributes_schema`.

The host's schema proc is where to drop what only an editor reads, such as JSON Editor `options`.
The engine keeps a kept enum's `options.enum_titles` as a `oneOf` of `const` and `title`.

Long enums can weigh more than the rest of the schema. `config.writes.max_enum_values` (off by
default) replaces an enum with more values than that, in a select or a registered schema, by a
string whose description ends with `config.writes.enum_note`, formatted with `count`:

```ruby
c.writes.max_enum_values = 50
c.writes.enum_note = 'One of %<count>d values: list them with admin_resource_list on the matching resource.'
```

The default note, `One of %<count>d values, not listed here.`, says nothing of how the value is
checked: point it to where a caller can look the values up.
