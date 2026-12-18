# Development

[Back to README](../README.md)

```sh
bundle install
bundle exec rspec
bundle exec rubocop
```

You need a reachable PostgreSQL server; the test suite creates its own database on first run (the
spec helper catches `ActiveRecord::NoDatabaseError` and calls `ActiveRecord::Tasks::DatabaseTasks.create`),
so no separate `createdb` step is needed. Point the specs at another Postgres with
`ADMINISTRATE_MCP_DB_HOST`, `_PORT`, `_USER`, `_PASSWORD` and `_NAME`.

The dummy application under `spec/dummy` has an `Admin`, a `Widget` (with `MCP_BASE_SCOPE`,
collection filters, a Shrine `picture` attachment shown through a host-style `PictureField`, a
collection `mcp_action` with a `run` block that accepts uploads, and routed actions that import a
file, export one and render a page) and a `Gadget` (with a `belongs_to`, a member `mcp_action` with
a `run` block, and routed member actions that succeed, report a failure and refuse). The routed
actions live in `Console::` admin controllers (the `Admin` model takes the usual `Admin` namespace),
which read the signed-in admin from `request.env['dummy.admin']`, set by `config.actions.sign_in`. Upload specs use the `with presignable storage` shared context, which swaps the Shrine
cache storage for an S3 storage with a stubbed client.

See [CONTRIBUTING.md](../CONTRIBUTING.md) for how to propose a change.
