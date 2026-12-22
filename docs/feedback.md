# Feedback

[Back to README](../README.md)

This page describes `report_mcp_improvement`, the tool a client uses to report where the server let
it down, and how to receive, store and clean up those reports.

## Why it exists

Every tool is built from your dashboards: the resource names, the field lists, the filters and the
`MCP_DESCRIPTION` you wrote. The client that calls those tools is the one misled when any of it is
wrong, and the only party that knows which call it was trying to make. The engine cannot detect this:
a vague description is not an error, it is a successful call that returned the wrong thing, or a
query the caller gave up on.

`report_mcp_improvement` is how the client tells you. It is published unless `config.feedback_tool`
is `false`. Every authenticated admin can call it: it requires no scope and no role.

## Arguments

| Argument | Required | Meaning |
| --- | --- | --- |
| `category` | yes | One of the categories below. |
| `suggestion` | yes | What should improve, in the client's words. |
| `resource_name` | no | The resource concerned. |

It answers `{ "status": "created" }`, with a `feedback_id` when the report is stored.

The categories are not free text. Each one names a change you can make:

| Category | What it points at |
| --- | --- |
| `description` | `MCP_DESCRIPTION` is missing, vague or misleading. |
| `missing_filter` | The query needed a filter the dashboard does not declare. |
| `missing_field` | A field the caller needed is not on the show page. |
| `missing_resource` | A dashboard is not exposed, or does not exist. |
| `serialization` | A field came back unreadable and needs a serializer registered. |
| `missing_view` | A result the person needed to browse, compare or act on would be better as a [tool view](tool-views.md). |
| `write_rejected` | A write tool refused a change the person needed: an attribute missing from the form, a role, an action the admin does not route. |
| `write_mismatch` | A write tool previewed or saved something other than what the caller asked for. |
| `missing_action` | The person asked for an admin action no tool offers, such as a button, an upload or a batch action. |
| `other` | Anything the categories above do not cover. |

The tool's description asks the client to report `missing_action` without waiting to be asked.

## Receiving reports

`config.on_feedback` is called with each report, whether or not it is stored. Send it somewhere your
team reads:

```ruby
Administrate::MCP.configure do |c|
  c.on_feedback = lambda do |report|
    Rails.logger.info("MCP feedback #{report.category} on #{report.resource_name}: #{report.suggestion}")
  end
end
```

The report is an `Administrate::MCP::FeedbackReport`:

| Field | Content |
| --- | --- |
| `admin` | The admin who called the tool. |
| `category` | The category name. |
| `suggestion` | The text of the report. |
| `resource_name` | The resource, or `nil`. |
| `record` | The stored `Administrate::MCP::Feedback`, or `nil` without persistence. |
| `api_key` | The API key of the stored row, or `nil`. |

An error raised by `on_feedback` goes to `config.on_error`, and the call still succeeds.

A report arrives with the category, the resource and the client's account of what it wanted, which is
most of a change request. To get the most from it, give a client real tasks and collect what it could
not do, rather than waiting for complaints.

## Storing reports

Set `config.persist_feedback = true` to keep reports in the `administrate_mcp_feedbacks` table, so
you can triage them in batches. The engine creates the row before it calls `on_feedback`.

With it off, the default, `on_feedback` receives the same report, without a record, and the table is
never read or written.

- A stored row has a status: `pending` (the default), `accepted`, `rejected` or `shipped`.
- `api_key_id` is the active API key the admin used last. A key that was never used comes after the
  others. It is not necessarily the credential of the call. An admin who connected over
  OAuth and also holds a key has that key on the row; an admin with no key has none.

To read and triage reports in your admin, include the
[feedback console](admin-integration.md#the-api-key-and-feedback-consoles).

## Cleaning up

`Administrate::MCP::CleanOldFeedbacks.call(till: 2.months.ago)` deletes one batch of 10,000 rows
older than `till` (two months ago by default) and reports `more?`. Schedule it however your
application schedules work:

```ruby
loop { break unless Administrate::MCP::CleanOldFeedbacks.call.more? }
```

`Administrate::MCP::ReportImprovement`, which backs the tool, is a plain object in the same style: it
returns a result struct and schedules nothing. Both leave the decision of how and when to run them to
your application.
