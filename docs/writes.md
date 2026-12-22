# Creating and updating records

[Back to README](../README.md)

This page describes `admin_resource_write`, which creates a record (without `id`) or updates one
(with `id`) through the resource's own Administrate form.

- [How it works](#how-it-works)
- [Enabling](#enabling)
- [Two calls](#two-calls)
- [What a preview runs](#what-a-preview-runs)
- [What the engine checks](#what-the-engine-checks)
- [Draft states](#draft-states)
- [When a write fails](#when-a-write-fails)
- [What the answers show](#what-the-answers-show)
- [Settings](#settings)
- [Host field classes](#host-field-classes)

## How it works

The engine posts the attributes to the controller's `create` or `update`, in the same process, as the
form would. The form's permitted attributes, the controller, its policy and the model's validations
decide everything. The engine adds no rule of its own beyond the ones on this page.

## Enabling

Writes are off by default. Enable them once the controllers they will reach are ready:

```ruby
Administrate::MCP.configure do |c|
  c.writes.enabled = true

  # Required: signs the admin into the request the controller gets. Shared with routed actions.
  c.actions.sign_in = lambda do |env, admin|
    env['warden'] = Warden::Proxy.new(env, Warden::Manager.new(nil, &Devise.warden_config)).tap do |warden|
      warden.set_user(admin, scope: :administrator, store: false, run_callbacks: false)
    end
  end
end
```

The sample is for Devise. The request is built in memory and no middleware runs on it, so `sign_in`
sets up whatever your controllers read the current admin from. See
[Action settings](actions.md#action-settings).

The tool is published to callers with the `write` scope. Like every tool, it is gated by
`default_required_roles`. When the controllers authorize writes themselves, clear the roles for this
tool with `Administrate::MCP::Tools::AdminResourceWrite.requires_roles`.

## Two calls

| Argument | Meaning |
| --- | --- |
| `resource` | The resource name, such as `article`. |
| `attributes` | The attributes the admin form sets. An update gives only those it changes. |
| `id` | Omit it to create. To update, the record's `id`, never its slug. |
| `preview_token` | Omit it to preview. |

Attributes are named as the form posts them: an association is its foreign key (`author_id`), a JSON
field is given whole, a file is `<attribute>_upload_id`.

```json
{ "resource": "article", "attributes": { "title": "Launch" } }
```

### 1. Preview

Without `preview_token`, nothing is written. The engine runs the controller with its `create` or
`update` replaced by "build the record, authorize it, validate it", inside a database transaction that
it rolls back. It answers:

| Key | Content |
| --- | --- |
| `status` | `preview`. |
| `environment` | [The deployment's name](actions.md#excluded-environments). |
| `record` | `{ id, name }` of the record to update. |
| `read_back` | For a create, the record the form would create. |
| `changes` | For an update, each change with `before` and `after`. |
| `unrequested_changes` | Changes to attributes the call did not set, as a controller that resets a field or a callback makes. The instruction asks to show them. |
| `not_read_back` | Attributes of the call that the record does not show. |
| `instruction`, `preview_token`, `expires_in_minutes` | What to do next. |

A refusal is a tool error with `status: "invalid"`:

| Key | Content |
| --- | --- |
| `errors` | The errors. |
| `attributes` | The names of every attribute the form posts. |
| `attributes_schema` | The JSON schema of the attributes the errors name, or of the attributes given when no error names one. |

A call with `attributes: {}` is refused this way and answers the schema of every attribute the form
posts.

The form is the new form for a create. For a stored record it is the form of its AASM state when the
dashboard declares `FORM_ATTRIBUTES_<STATE>`, and the edit form otherwise.

### 2. Write

With that token and the exact same arguments, the controller's real `create` or `update` runs.

The token is signed for the admin, the resource, the arguments and, for an update, the record's stored
attributes. It writes once, within `config.actions.preview_ttl`, and is refused once the record has
changed. Its single use is kept in `config.actions.token_store`, with the same requirements as for
actions: see [Action settings](actions.md#action-settings).

A successful write answers:

| Key | Content |
| --- | --- |
| `status` | `created` or `updated`. |
| `environment`, `id`, `record`, `admin_url` | The record written. |
| `changes`, `unrequested_changes` | For an update. |
| `read_back` | For a create. |
| `not_read_back` | As in the preview. |
| `warnings` | The controller's alerts and, when it did not redirect to the record, its notices. |
| `instruction` | What the client must tell the person, when there is something. |

When the admin saves a new record without showing which one it created, the answer is only `status`,
`environment` and an `instruction` to find it with `admin_resource_list` and never create it again.

Two updates of one record previewed separately can both pass the record check if they are written at
the same time. The check covers the record's own columns, not its associations.

## What a preview runs

**A preview writes nothing to the database.** It runs the controller's before_actions, the form's
attribute setters and the model's validations while Active Record refuses every INSERT, UPDATE and
DELETE on every connection, a second database's included, inside a transaction it rolls back. A
preview whose code writes answers an error, and nothing is written.

Those hooks must have no side effect outside the database either: jobs, mails, HTTP calls and the like
run for real. The preview request carries `request.env['administrate_mcp.preview'] = true`, as well as
`request.env['administrate_mcp.action']`. A controller or callback with side effects outside the
database skips them on a preview.

The preview replaces the controller's `create` and `update`. Checks or side effects that you add in
those two methods run at the write only, not in the preview.

On an update, the ids of a has-many or has-many-through association (`<name>_ids`) are not assigned in
the preview, since assigning them writes the join rows at once. The preview shows them before and
after, and the write assigns them. A validation that reads such an association does not see the new
ids in the preview.

Requests go to the controller in the process, so your Rack middleware (IP allowlists, rate limits)
does not see them.

## What the engine checks

**Which resources.** The resource is in the registry and its controller routes the action. Its model
is not rejected. These are never written:

- the admin class;
- `Administrate::MCP::ApiKey`;
- the models of `config.writes.rejected_models`.

A record whose own class is rejected is also refused when it is reached through the dashboard of its
parent class. So is a create or an update that would turn a record into one of them through its
single-table inheritance column.

`config.writes.rejected_models` should list every model that grants admin access, such as a model that
assigns roles.

**Which environments.** A dashboard that declares `MCP_WRITE_EXCLUDED_ENVS = %w[production]` is not
written there (`config.actions.environment`).

**Which records.** Records are looked up in the dashboard's `MCP_BASE_SCOPE` and the authorization
adapter's `scope`, by `id`.

**Authorization.** The adapter decides `create?` (against a new instance) or `update?` (against the
record) when it defines that predicate, and the controller authorizes again. When the adapter does not
define it, the controller alone decides, whereas a routed action is refused.

**Attributes.**

- An attribute that the form does not permit is refused rather than dropped, and so is one that the
  controller drops.
- A controller may post an attribute of its form to the model under another name. The attribute is
  accepted when the record's reader of the same name holds the value given, in the same format (a time
  or a decimal written another way is refused).
- An update that changes nothing is refused.
- A `Polymorphic` field takes the GlobalID of a record of one of its `classes`.
- An attachment (a field serialized as `:attachment`, such as `Administrate::Field::Shrine`) takes
  `<attribute>_upload_id`. A value given to the attachment attribute itself is refused. See
  [Presigned uploads](uploads.md#through-admin_resource_write).

## Draft states

A record that can wait in a draft state is created in it. When the new form sets the column:

- a boolean column named in `config.writes.live_flags` must be `false`;
- an enum or AASM state with a value in `config.writes.draft_states` must hold one of them.

When the controller posts an attribute under another name, the columns that the create changes from
their database default are checked too.

Going live is an update of its own, whose preview says so. A create or an update that sets a date
column named in `config.writes.live_dates` is accepted, and its preview asks the client to say when
the record goes live.

## When a write fails

The controller's refusal answers a tool error: a 401 or a 403, `Administrate::NotAuthorizedError`, or
a redirect with an alert at the preview.

A write that fails with a 4xx, or with errors on the record, saved nothing, and its token can write
again. Any other failure may have saved, so its token stays spent.

An update whose controller redirects with an alert (`flash[:alert]` or `flash[:error]`), while the
record's shown columns and association ids are unchanged, is a failure with the alert as its error,
even when it redirects to the record's show page, as a controller does when a service object refuses
the change. An alert on a record that did change stays a warning.

## What the answers show

`read_back` and `changes` list:

- the columns behind the dashboard's `ATTRIBUTE_TYPES`, except `id` and timestamps. A `belongs_to`
  shows its foreign key, and its type column when polymorphic.
- attributes the call sets that are not such columns, such as a `store_accessor`, a rich text or
  another virtual attribute. Each is read through the record's reader of that name, before and after.
- an association the form sets through ids (`HasMany`, such as `tag_ids`), as the sorted ids before
  and after.

No other column or attribute is shown.

An attribute is listed under `not_read_back`, as given, when the record has no reader for it, or the
reader answers anything but plain data (such as a record), writes to the database or does not follow
the value given. The instruction asks to say that its effect could not be checked. Nested attributes
are listed there too.

**Linked records.** A `belongs_to` foreign key is shown as `{ id, name }`, with `type` too when
polymorphic, so the person who confirms sees which record it points to. `name` is the
`display_resource` of the linked model's dashboard. The record is looked up once, by the key that the
association declares, in that resource's `MCP_BASE_SCOPE` and the admin's authorization scope. The
bare id is shown instead when the linked model has no dashboard, the admin cannot list that resource
(`index?`) or show that record (`show?`), no such record is found, or `display_resource` raises.

**Hidden values.** These are shown as `[FILTERED]`, and are filtered from the arguments that the
`on_tool_call` hook receives:

- an attribute in `MCP_SKIPPED_ATTRIBUTES` (with the foreign key or the ids of an association);
- a field of a skipped class (`Administrate::Field::Password` by default);
- an encrypted attribute.

**Times** are shown in each zone of `config.writes.time_zones`.

**Attachments** set from an upload are shown by the `filename`, `size` and `mime_type` of their file,
never its content.

## Settings

These live under `config.writes`.

| Name | Default | Meaning |
| --- | --- | --- |
| `enabled` | `false` | Publish `admin_resource_write`. |
| `rejected_models` | `[]` | Models never written, besides the admin class and the engine's API keys. |
| `time_zones` | `{ 'utc' => 'UTC' }` | Label to zone, for the times in answers. |
| `live_flags` | `active enabled published live` | Boolean columns that make a record live. |
| `draft_states` | `draft unpublished inactive pending created` | State values that count as a draft. |
| `live_dates` | `publish_at published_at` | Date columns that make a record live by themselves. |
| `max_enum_values` | `nil` (off) | Longer enums of a schema become a string. |
| `enum_note` | `One of %<count>d values, not listed here.` | Description of such a string. |
| `register_field(class_name, form_value:, schema:)` | | How a field class of yours posts a value and describes it. |

## Host field classes

These are built in:

| Field | Value in `attributes` |
| --- | --- |
| `Boolean` | boolean |
| `Number` | number |
| `HasMany` | array of ids |
| `Date`, `DateTime`, `Time` | ISO 8601 text |
| `Select` | one of its options |
| `Polymorphic` | a GlobalID string, posted as Administrate's `type` and `value` pair |
| any other | a string, posted as given |

A field class of yours that posts another shape, or that has a JSON schema, registers it. The
registration also applies to its subclasses:

```ruby
c.writes.register_field(
  'JsonField',
  form_value: ->(value) { value.is_a?(Hash) || value.is_a?(Array) ? value.to_json : value },
  schema: ->(field) { field.schema } # the field as the form builds it
)
```

A field whose `permitted_attribute` is a hash of keys (one input per key, such as a field per locale)
posts a hash. It is described as an array unless its class registers a schema.

### Schemas

- A registered schema is narrowed to the `oneOf` variant that the given value picks. A value that
  picks none gets the names of the variants and the property that picks one.
- The parts a schema repeats are written once under `$defs`. When several attributes carry
  `definitions` or `$defs` that agree, they are written once at the root of `attributes_schema`.
- Your schema proc is where to drop what only an editor reads, such as JSON Editor `options`. The
  engine keeps a kept enum's `options.enum_titles` as a `oneOf` of `const` and `title`.

Long enums can weigh more than the rest of the schema. `config.writes.max_enum_values` replaces an
enum with more values than that, in a select or a registered schema, by a string whose description
ends with `config.writes.enum_note`, formatted with `count`:

```ruby
c.writes.max_enum_values = 50
c.writes.enum_note = 'One of %<count>d values: list them with admin_resource_list on the matching resource.'
```

The default note says nothing of how the value is checked: point it to where a caller can look the
values up.
