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
   would make (`changes`, each with `before` and `after`), and a `preview_token`. A refusal answers
   `errors` and `attributes_schema`, the JSON schema of the attributes the form posts.
2. With that token and the exact same arguments: the controller's real `create` or `update` runs.

A token is signed for the admin, the resource, the arguments and, for an update, the record's stored
attributes. It writes once, within `config.actions.preview_ttl`, and is refused once the record
changed. Its single use is kept in `config.actions.token_store`, the store action tokens use, with
the same requirements: see [Action settings](../README.md#action-settings).

The preview request carries `request.env['administrate_mcp.preview'] = true` as well as
`request.env['administrate_mcp.action']`. A controller whose before_actions have side effects
outside the database (audit logs written elsewhere, external calls) skips them on a preview. The
rolled-back transaction only undoes database writes on the model's connection.

## What the engine checks

- The resource is in the registry, its controller routes the action (`Actions::Routes`), and its
  model is not rejected: the admin class, `Administrate::MCP::ApiKey`, and
  `config.writes.rejected_models` are never written.
- A dashboard that declares `MCP_WRITE_EXCLUDED_ENVS = %w[production]` is not written in those
  environments (`config.actions.environment`).
- The authorization adapter decides `create?` (against a new instance) or `update?` (against the
  record) when it defines that predicate, as for routed actions. The controller authorizes again.
- An attribute the form does not permit is refused rather than dropped.
- An update that changes nothing is refused.
- A record that can wait in a draft state is created in it: a boolean column named in
  `config.writes.live_flags` (`active enabled published live`) must be false, and an enum or AASM
  state with a value in `config.writes.draft_states` (`draft unpublished inactive pending created`)
  must hold one. Going live is an update of its own, whose preview says so.

The controller's refusal answers a tool error: a 401 or 403, `Administrate::NotAuthorizedError`, or a
redirect with an alert at the preview.

## What the answers show

`read_back` and `changes` list the record's columns, except `id` and timestamps. A column in
`MCP_SKIPPED_ATTRIBUTES`, a field of a skipped class (`Administrate::Field::Password` by default) or
an encrypted attribute is shown as `[FILTERED]`. A time is shown in each zone of
`config.writes.time_zones` (`{ 'utc' => 'UTC' }` by default).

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

A registered schema is narrowed to the `oneOf` variant the given value picks, and the parts it
repeats are written once under `$defs`.
