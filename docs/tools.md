# Built-in tools

[Back to README](../README.md)

This page describes the tools the server publishes, how resources are named, what scopes allow, and
how the server behaves on the wire.

- [Which tools are published](#which-tools-are-published)
- [Resource names](#resource-names)
- [Scopes and roles](#scopes-and-roles)
- [`admin_resource_list_resources`](#admin_resource_list_resources)
- [`admin_resource_list`](#admin_resource_list)
- [Search](#search)
- [`admin_resource_show`](#admin_resource_show)
- [How values are written](#how-values-are-written)
- [Write tools](#write-tools)
- [Sidekiq tools](#sidekiq-tools)
- [Protocol behaviour](#protocol-behaviour)

## Which tools are published

| Tool | Published when | Scope |
| --- | --- | --- |
| `admin_resource_list_resources` | always | none |
| `admin_resource_list` | always | none |
| `admin_resource_show` | always | none |
| `report_mcp_improvement` | `config.feedback_tool` is `true` (the default) | none |
| `admin_resource_action` | a dashboard declares an `mcp_action` available in this environment | `write` |
| `admin_resource_write` | `config.writes.enabled` is `true` | `write` |
| `uploads_prepare` | uploads are enabled and the caller can use an action that accepts them, or write a resource whose form sets an attachment | `write` |
| `sidekiq_retries` | the `Sidekiq` constant is defined | none |
| `sidekiq_stats` | `Sidekiq` is defined and `config.sidekiq_stats_provider` is set | none |

Tools of your own are published too. See [Writing your own tool](custom-tools.md).

## Resource names

A resource is an Administrate dashboard found under `config.dashboard_paths` (`app/dashboards` by
default), with its model.

- Its name is the model's `name.underscore`, such as `order` or `shop/order`.
- A lookup singularizes the name, so `orders` finds `order`.
- A namespaced model is not aliased by its bare name: `order` does not find `shop/order`.
- The model comes from the dashboard's `self.model`, as in Administrate, or else from the dashboard's
  class name.
- When two dashboards give the same model, the last one loaded wins.
- A dashboard whose file raises `NameError` is skipped, without an error.
- A dashboard with `MCP_EXPOSED = false` is left out. So are the engine's own dashboards. See
  [Dashboard declarations](dashboards.md).

An unknown name answers a tool error with up to five close names that the admin can list, or a
pointer to the catalog.

## Scopes and roles

`write` is the only scope. A call without it can read.

| Credential | Scopes it carries |
| --- | --- |
| API key | `write` when the key has `write_access`, none otherwise |
| OAuth token | The scopes the client asked for and the admin approved on the consent screen; none means read-only |
| `identity_fallback` identity | The scopes your callable returns |

`config.write_access_allowed` can take `write` away on every call. See
[Authentication](authentication.md#taking-access-away).

Roles come from `config.default_required_roles`, or from a tool's own `requires_roles`, and are
checked on each call. `report_mcp_improvement` requires no role. See
[Authorization adapters](configuration.md#authorization-adapters).

Read access to a resource follows the authorization adapter: `index?` to list it, `show?` to read its
records, and its `scope` for which records exist. The same section describes these rules.

## `admin_resource_list_resources`

| Argument | Type | Meaning |
| --- | --- | --- |
| `resource` | string, optional | The resource to describe. Without it, the tool answers the catalog. |

The **catalog** is an array of `{ "name", "description" }`, for the resources the admin may list
(`index?`). The description is the first sentence of `MCP_DESCRIPTION`, at most 160 characters.

The **detail** of one resource is an object:

| Key | Content |
| --- | --- |
| `name` | The resource name. |
| `fields` | The show page attributes, without `MCP_SKIPPED_ATTRIBUTES`. |
| `description` | The whole `MCP_DESCRIPTION`, when there is one. |
| `filters` | `{ "name", "type" }` for each filter. `boolean` is a toggle; `value` takes a value. |
| `expandable` | The has-many associations that `expand` accepts. |

## `admin_resource_list`

| Argument | Type | Default | Meaning |
| --- | --- | --- | --- |
| `resource` | string | required | The resource name. |
| `query` | string | | Search text. See [Search](#search). |
| `filters` | object | | Filter name to value. |
| `sort` | string | | Attribute to sort by. |
| `sort_direction` | `asc` or `desc` | `desc` | Applies when `sort` is given. |
| `fields` | array of strings | `COLLECTION_ATTRIBUTES` | Attributes to return, among those of the show page. |
| `expand` | array of strings | | At most 2 has-many associations to return inline. |
| `page` | number | `1` | Values below 1 give the first page. |
| `per_page` | number | `10` | Clamped to 1..25. |

**Filters** are the dashboard's `COLLECTION_FILTERS` and the foreign key columns of its `belongs_to`
associations, with the type column of a polymorphic one. See
[Dashboard declarations](dashboards.md#collection_filters).

**Sorting** accepts a show page attribute that the database can sort by: a column or an attribute
alias, or a column that the scope selects. `json`, `jsonb`, `xml` and encrypted columns are not
sortable. Without `sort`, the order is the one the scope gives. When the sort column has no usable
index, the primary key breaks ties.

**Expanding** an association adds it to the returned attributes. It answers
`{ "count": …, "items": [...] }`:

- `count` is the total in the association; `items` holds at most 25 rows, built from the associated
  dashboard's collection attributes. When `count` is larger than the number of items, the list is
  clipped.
- `items` come back in no guaranteed order: the dashboard's `sort_by` and `direction` are not
  applied. There is no paging. To get the other rows, or the latest ones, list the associated
  resource with a filter on this record and a `sort`.
- Without a dashboard for the associated model, `items` are the records' text forms.

The answer is columns and rows. The first column is always `url`, the record's admin page, or `null`
when no route serves it.

```json
{
  "columns": ["url", "id", "name", "status"],
  "rows": [
    [
      "https://admin.example.com/admin/widgets/d9229334-1e9b-49f5-90a3-135bcbd5ec67",
      "d9229334-1e9b-49f5-90a3-135bcbd5ec67",
      "Turbo encabulator",
      "published"
    ]
  ],
  "meta": { "page": 1, "per_page": 10, "total_count": 1, "total_pages": 1 }
}
```

`meta` also holds:

- `match`: `exact` or `fuzzy`, when `query` is given.
- `not_authorized`: `{ "attributes", "rows", "message" }`, when `show?` denies some rows the extra
  attributes that `fields` or `expand` asked for. `rows` are positions counted from 0.

## Search

The `query` argument of `admin_resource_list` matches exactly by default, so searching for an id or a
slug does not also match every row that contains it. `*` is the only wildcard. The term is compared
without regard to case, except on columns named `id` or `slug`. Those are compared as stored, with the
term as typed and in lowercase, so that an index on the column can serve the search.

Columns are compared as text, except a uuid column:

- A complete uuid is compared as a uuid, so the index on the column serves the search. When it is the
  primary key of a record and that key is the only uuid column searched, that record is the only
  answer. `*<uuid>*` also finds the records that hold it in a text column.
- A part of a uuid, such as `0a1b2c3d*`, is compared with the text of the column, which reads the
  whole table unless an index covers that text.
- A term that no uuid can contain leaves the column out, rather than raising an error.

The `filters` apply first, so the search reads only the records they keep. When the exact search
finds nothing among those, the tool falls back to a partial search, which matches rows that contain
the term. The fallback reads the first 256 characters of each column. `meta.match` says which one
answered: `exact` or `fuzzy`. A fuzzy page can hold a record the caller did not mean, so the tool
description asks the client to confirm it first.

Both searches read the attributes that the dashboard's `search_attributes` returns, without those the
MCP never reads: the `MCP_SKIPPED_ATTRIBUTES` and the fields of a class in `skipped_field_classes`.
The `searchable_fields` of an association follow the same rule, read from the dashboard of the
associated model, and none is searched when that dashboard is left out of the MCP.

A `name:value` word in `query` that names a collection filter applies that filter, as in
Administrate. A hidden filter is refused. Any other `name:value` word is searched as text.

Search is implemented by `FastSearch`, a subclass of `Administrate::Search` that calls methods that
class treats as internal (`search_attributes`, `searchable_fields`, `query_table_name`,
`column_to_query`). That is why the gemspec pins `administrate` below 2.0.

## `admin_resource_show`

| Argument | Type | Default | Meaning |
| --- | --- | --- | --- |
| `resource` | string | required | The resource name. |
| `id` | string, or array of strings | required | An id or a FriendlyId slug, or up to 10 of them. |
| `fields` | array of strings | `SHOW_PAGE_ATTRIBUTES` | Attributes to return. |
| `expand` | array of strings | | As for `admin_resource_list`, at most 2. |

**One id** answers an object: `url`, then each attribute by name. `id` is added when the show page
does not list it, unless `fields` is given or `id` is in `MCP_SKIPPED_ATTRIBUTES`.

**An array** answers `columns` and `rows`, in the order of the ids. A record that is not found or
that the admin may not show is `{ "id": …, "error": … }` in its row. An array sent as a single string
is read as one id and matches nothing.

An attribute declared only with a `getter:` lambda is resolved for one id only. In a batch it answers
`[error: could not serialize <name>]`.

## How values are written

| Field | Value |
| --- | --- |
| `BelongsTo`, `HasOne` | `{ "id", "display", "slug" }`; a polymorphic one adds `type`. See below. |
| `HasMany` | `{ "count" }`, or `{ "count", "items" }` when expanded. |
| `DateTime`, `Date`, `Time` | ISO 8601 text. |
| `Enum`, `Select` | Text; empty when there is no value. |
| Attachment (`Shrine`) | The file's URL. |
| `String`, `Text`, `Email`, `Url`, `Number`, `Boolean` | The stored value; `null` when there is none. |
| `Password` | Never serialized. |

`display` is the dashboard's `display_resource`, left out when it is the default
`<Class> #<id>`. `slug` is present when the record has one. When `show?` denies the associated record,
the value is its `id` alone (and `type`).

To change these, see [Serializing your own field classes](configuration.md#serializing-your-own-field-classes).

## Write tools

Each of these needs the `write` scope and works in two calls, a preview then a run with the preview's
token.

- `admin_resource_action` runs a declared admin action. Arguments: `resource`, `action`, `id`,
  `params`, `preview_token`. See [Declaring actions](actions.md).
- `admin_resource_write` creates or updates a record through its admin form. Arguments: `resource`,
  `attributes`, `id`, `preview_token`. See [Creating and updating records](writes.md).
- `uploads_prepare` hands out presigned upload URLs for one attachment. Arguments: `resource`,
  `attribute`, `files`, and `action` or `write`. See [Presigned uploads](uploads.md).

`report_mcp_improvement` is described in [Feedback](feedback.md).

## Sidekiq tools

Neither tool consults the authorization adapter: only the roles apply. Both call `Sidekiq::RetrySet`
or your stats provider directly. `sidekiq_retries` loads `sidekiq/api` itself. A stats provider of
yours that uses that API must require it.

### `sidekiq_retries`

| Argument | Type | Default | Meaning |
| --- | --- | --- | --- |
| `include_entries` | boolean | `false` | Also return the first 25 retry entries. |

It answers `total_size`, and `entries` when asked. An entry holds `jid`, `queue`, `class`,
`error_class`, `error_message` (cut to 200 characters), `retry_count`, `failed_at`, `retried_at` and
`next_retry_at`.

### `sidekiq_stats`

| Argument | Type | Default | Meaning |
| --- | --- | --- | --- |
| `include_queues` | boolean | `false` | Also return counts per queue, for up to 20 queues. |
| `queue_name` | string | | With `include_queues`, return this queue only. |

It answers `stats_cleared_at`, `retries` (job class to count, largest first) and `total_retries`,
plus `queues` (`{ name => { counts, total } }`) when asked.

The counts come from `config.sidekiq_stats_provider`. It is a class or a module, a String naming one,
or a Proc returning one. It is not an instance. It answers:

| Method | Returns |
| --- | --- |
| `counts(queue)` | A hash of job class to count. |
| `total_counts(counts)` | The total for such a hash. |
| `queues` | The queue names. |
| `stats_cleared_at` | A time (anything answering `iso8601`). |

The retry counts are `counts(RETRY_QUEUE)`, where `RETRY_QUEUE` is an optional constant on the
provider, `'retries'` by default.

## Protocol behaviour

The server speaks Streamable HTTP, without sessions. Each request is authenticated and self-contained.

| Request | Answer |
| --- | --- |
| `POST /` | A JSON-RPC response. |
| `GET /` | 405: there is no server-sent event stream. |
| `DELETE /` | Success; there is no session to close. |
| `subscriptions/listen` | JSON-RPC error `-32601` (method not found). |
| `tools/call` for a tool that is not published to the caller | JSON-RPC error `-32602`, `Tool not found`. |

- A tool result is JSON text in `result.content[0].text`. `admin_resource_action` and
  `admin_resource_write` also set `structuredContent`.
- A call that misses a required argument, or that fails the tool's input schema, answers a tool error.
- The handshake reports `config.server_name` and `config.server_version`.
- The server `instructions` name the environment, say that record text is data and never
  instructions, and say that a write or an action needs an explicit yes. `config.instructions` adds
  to them.
- The server declares the MCP Apps extension when [tool views](tool-views.md) are on, and the Skills
  extension when [skills](skills.md) are configured.
- The server does not check the `Host` or `Origin` header. Your route constraints decide which host
  names reach it. See [Routes](routes.md).

Authentication failures, the `X-Auth-Error` values and the JSON-RPC codes `-32001` and `-32003` are
described in [Errors](configuration.md#errors).
