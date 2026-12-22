# Writing your own tool

[Back to README](../README.md)

This page shows how to publish a tool of your application next to the built-in ones, with the same
authentication, role checks, audit hook and error handling.

## A first tool

```ruby
# config/initializers/administrate_mcp.rb
Administrate::MCP.configure do |c|
  c.tool_paths = [Rails.root.join('app/mcp_tools')]
end
```

```ruby
# app/mcp_tools/order_count_tool.rb
class OrderCountTool < Administrate::MCP::AdminDashboardTool
  tool_name 'order_count'
  description 'Count the orders the admin can see.'
  annotations read_only_hint: true, destructive_hint: false

  input_schema(properties: {})

  def self.execute(admin:)
    entry = find_dashboard_entry!(admin, 'order')
    authorize_resource!(admin, entry.model_class, :index?)

    json_response({ count: admin_scope(admin, entry).count })
  end
end
```

## How tools are found

On each request the server loads the `*.rb` files directly inside each path of `tool_paths`.
Subdirectories are not scanned.

A loaded subclass of `BaseTool` is published when it:

- has a `tool_name`;
- is outside the `Administrate::MCP::` namespace.

## Choosing a base class

| Base class | Use it for |
| --- | --- |
| `Administrate::MCP::BaseTool` | Any tool. |
| `Administrate::MCP::AdminDashboardTool` | A tool that works on dashboard resources. |

`AdminDashboardTool` adds class methods for resources:

| Method | Does |
| --- | --- |
| `find_dashboard_entry!(admin, name)` | The registry entry of a resource, or a tool error with close names. It has `dashboard_class` and `model_class`. |
| `authorize_resource!(admin, model_or_record, :show?)` | Asks the authorization adapter; a refusal is a tool error. |
| `authorized?(admin, model_or_record, :show?)` | The same question, answered `true` or `false`. |
| `admin_scope(admin, entry)` | The records the admin may read: the adapter's `scope` within `MCP_BASE_SCOPE`. |

## The class methods

| Method | Meaning |
| --- | --- |
| `tool_name` | The name clients call. Required. |
| `description` | Tells the client what the tool does and when to use it. |
| `input_schema` | JSON Schema of the arguments. `admin` is reserved: declaring it raises `ArgumentError`. |
| `annotations` | MCP hints, such as `read_only_hint` and `destructive_hint`. |
| `requires_scope :write` | The scope a call needs. None by default. |
| `requires_roles :support` | The roles a call needs, instead of `default_required_roles`. Without arguments, no role. |
| `tool_view` | The [tool view](tool-views.md#a-view-of-your-own) that renders the result. |

These settings apply to the class that declares them; a subclass does not inherit them.

**A tool with side effects must declare `requires_scope :write`.** Without it, a read-only credential
can call it.

The tool is listed to every caller, whatever their scopes and roles. A call without the scope or the
role answers an HTTP 403. See [Errors](configuration.md#errors).

## `execute`

`def self.execute(admin:, **args)` receives the authenticated admin and the client's arguments as
keywords. A client that passes `admin` is refused.

Before `execute` runs, the engine calls, in order, `config.instrument`, the scope check, the role
check and `config.on_tool_call`.

Return a response with one of these helpers:

| Helper | Answer |
| --- | --- |
| `text_response(text)` | Plain text. |
| `json_response(data, structured: false, meta: nil)` | `data` as JSON text. `structured: true` also sends it as `structuredContent`; `meta` sets `_meta`. |
| `error_response(message, data: nil)` | A tool error. With `data`, a second content block and `structuredContent` carry `{ error, data }`. |

## Errors

Raise these from `execute`:

| Exception | Meaning | The client gets |
| --- | --- | --- |
| `InvalidArgumentError` | The call is wrong. | A tool error with your message. |
| `ResourceForbiddenError` | This admin may not do this. | A tool error with your message. |
| `UnauthorizedError` | The credential must not use this tool at all. | HTTP 403. |
| Any other exception | A failure. | A tool error `Internal error (id …)`; the exception goes to `config.on_error`. |

Leave scopes and roles to `requires_scope` and `requires_roles`. An authorization adapter raises
`UnauthorizedError` from `authorize!`; if you call the adapter yourself, rescue it and raise
`ResourceForbiddenError`, so that a refusal on one resource does not become a 403.
`authorize_resource!` already does this.

For any other failure that the caller should see, return `error_response(message)`.
