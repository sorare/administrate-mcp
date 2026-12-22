# Tool views

[Back to README](../README.md)

This page describes tool views: interactive pages that an MCP client renders in place of a tool's raw
result, the built-in ones, and how to write your own.

- [How they work](#how-they-work)
- [Enabling](#enabling)
- [Built-in views](#built-in-views)
- [Images and other external content](#images-and-other-external-content)
- [A view of your own](#a-view-of-your-own)
- [Asking for a view](#asking-for-a-view)

## How they work

The engine implements the server side of the
[MCP Apps extension](https://github.com/modelcontextprotocol/ext-apps) (SEP-1865):

- a view is a `ui://` HTML resource;
- a tool names the view that renders it in its `_meta`;
- a client that supports the extension fetches the view with `resources/read` and shows it next to
  the conversation;
- a client without the extension ignores all of it and reads the tool's text result as before.

## Enabling

Views are off until you turn them on:

```ruby
Administrate::MCP.configure do |c|
  c.tool_views = true
end
```

Nothing a tool returns changes for the model: the text content stays the same. A view receives the
full result, including a `_meta` entry that the client keeps out of the model's context.

## Built-in views

| View | URI | Tools |
| --- | --- | --- |
| Resource | `ui://<server-name>/resource` | `admin_resource_list`, `admin_resource_show`, `admin_resource_action` |
| Sidekiq | `ui://<server-name>/sidekiq` | `sidekiq_stats`, `sidekiq_retries` |

`<server-name>` is `config.server_name` with underscores turned into dashes.

The **Sidekiq view** shows counts per job class and per queue, the first page of retries, and a
refresh button.

### Lists and records

The resource view shows a table of records with paging, sorting and search, a record page, and links
that follow `belongs_to` and `has_many` associations to other registered resources. It needs nothing
from a dashboard.

When views are on, `admin_resource_list` and `admin_resource_show` add a
`_meta["administrate-mcp/view"]` entry to their result: the resource name and, per returned field,

- its kind (`belongs_to`, `has_many`, `datetime`, `enum`, `attachment`, `url`, `scalar`, ...);
- for an association to a registered resource, that resource's name and the foreign key that a
  filtered list of it takes.

The field hints name an associated resource only when the caller can list it, as
`admin_resource_list_resources` does.

Paging, sorting, search and following an association are ordinary `tools/call` requests that the
client makes on the view's behalf. They go through the same authentication, authorization and
`on_tool_call` audit as a call the model makes. A client that does not proxy tool calls gets a
read-only table whose rows open the record's admin page.

Only `Field::Url` fields, attachments and the record's own admin link become links. A text field that
happens to hold a URL stays text, as on the admin show page, since end users write many of those
fields.

### Actions

`admin_resource_action` renders in the resource view:

- a listing shows the resource's actions;
- a preview shows what will run and on which record;
- a run shows the action's outcome, its messages, the page or file it answered and the data it
  returned, then loads the record the answer carries with `admin_resource_show`, so an uploaded
  picture or a computed field is on screen right after the write;
- a failed action shows its error message.

### What the model is told

When the person moves to another page of the view, the view tells the client which records are on
screen (`ui/update-model-context`), so the next answer is about what the person is looking at. It
names them by resource and id only. Record text such as a name, and the person's search terms, stay
out of it: a model reads that context as coming from the client, and record text is written by
whoever owns the record.

## Images and other external content

A client renders a view under a Content Security Policy that, by default, loads nothing from another
origin. An attachment field whose URL points at your storage shows as a link until the origin is
declared:

```ruby
Administrate::MCP.configure do |c|
  c.tool_view_csp = { resource_domains: ['https://uploads.example.com'] }
end
```

| Key | Allows |
| --- | --- |
| `resource_domains` | Images, media, fonts, stylesheets, scripts. |
| `connect_domains` | `fetch` and WebSocket. |
| `frame_domains` | Frames. |
| `base_uri_domains` | Base URIs. |

Any other key raises when a view is read. The client may still refuse an origin.

## A view of your own

A view is a subclass of `Administrate::MCP::ToolView` that names a script and, optionally, a
stylesheet:

```ruby
# app/mcp_views/review_queue_view.rb
class ReviewQueueView < Administrate::MCP::ToolView
  title 'Review queue'
  description 'The open reviews, with approve and reject buttons.'
  script Rails.root.join('app/mcp_views/review_queue.js')
  stylesheet Rails.root.join('app/mcp_views/review_queue.css')
end
```

The view's name, used in its URI, is the class name without `View`, underscored (`review_queue`);
`view_name 'queue'` overrides it.

Link a tool to it with `tool_view` (see [Writing your own tool](custom-tools.md)):

```ruby
# app/mcp_tools/review_queue_tool.rb
class ReviewQueueTool < Administrate::MCP::BaseTool
  tool_name 'review_queue'
  tool_view ReviewQueueView

  def self.execute(admin:)
    json_response({ drafts: Article.where(status: :draft).count })
  end
end
```

`tool_view` takes `visibility: %i[app]` for a tool that only the view calls, which a client that
supports the extension keeps out of the model's tool list. **It is not access control:** a client
without the extension lists and calls the tool like any other. The tool is an ordinary tool on the
server, so it must run every check that a model call would need.

### The runtime

The engine wraps the script in an HTML document with a shared runtime, `window.AdministrateMCP`.

| Member | Does |
| --- | --- |
| `connect()` | Runs the `ui/initialize` handshake. Call it once, after registering handlers. |
| `on('input' \| 'result' \| 'cancelled' \| 'context' \| 'teardown', callback)` | Registers a handler. `input` and `result` replay the last value to a late handler. |
| `state` | `hostContext`, `hostCapabilities`, `toolInput` and `toolResult`, as last received. |
| `resultData(result)` | The result's `structuredContent`, or its JSON text content parsed. |
| `resultError(result)` | The error message of a failed result, or `null`. |
| `resultMeta(result, key)` | One entry of the result's `_meta`. |
| `callTool(name, args)` | Calls a tool on this server through the client. |
| `canCallTools()` | Whether the client proxies tool calls. |
| `toolName()` | The name of the tool whose result the view is showing, when the client says. |
| `openLink(url)` | The extension's `ui/open-link`. |
| `sendMessage(text)` | The extension's `ui/message`. |
| `updateModelContext(text)` | The extension's `ui/update-model-context`. |
| `requestDisplayMode(mode)` | The extension's `ui/request-display-mode`. |
| `isSafeUrl(url)` | Whether a URL is `http` or `https`. |
| `h(tag, attributes, ...children)`, `mount(node)`, `link(url, label)`, `message(text, className)`, `formatDate(value)` | DOM helpers that set text, never markup. |

The runtime reports the view's size to the client as it changes, and applies the client's theme and
CSS variables. The stylesheet it ships defines `--am-*` custom properties from those variables, with
light and dark fallbacks, for a view's own stylesheet to use.

**A view renders admin data.** Build its DOM with `h` or `textContent`, never `innerHTML`, so a
record cannot inject markup into the page. `h` only attaches functions as event handlers, and drops
an `href`, `src` or other URL attribute that is not `http` or `https`; `openLink` refuses the same
URLs. Keep record text out of `updateModelContext` and `sendMessage`: refer to records by id.

## Asking for a view

`report_mcp_improvement` has a `missing_view` category for a result that the person needed to
browse, compare or act on, and that read badly as text. Reports in it are the list of views worth
building next. See [Feedback](feedback.md).
