# Releasing

For maintainers. Contributors do not need this; see [CONTRIBUTING.md](CONTRIBUTING.md).

Releases are published to RubyGems by the `Release` workflow when a tag matching `v*` is pushed.
The workflow authenticates with RubyGems trusted publishing (OpenID Connect), so no API key is
stored in this repository.

To cut a release:

1. Bump `Administrate::MCP::VERSION` in `lib/administrate/mcp/version.rb`.
2. In `CHANGELOG.md`, rename the `Unreleased` section to the new version with today's date and add a
   fresh empty `Unreleased` section above it.
3. Commit as `Release vX.Y.Z` and open a pull request; merge it once CI is green.
4. Tag the merge commit `vX.Y.Z` and push the tag. The workflow checks that the tag matches the
   version file, builds the gem and pushes it.

One-time setup, done once by an owner of the gem on RubyGems. The trusted publisher is registered on
the gem's own trusted publishers page, with these fields:

| Field | Value |
| --- | --- |
| RubyGem name | `administrate-mcp` |
| Repository owner | `sorare` |
| Repository name | `administrate-mcp` |
| Workflow filename | `release.yml` |
| Environment | `release` |

The environment has to match the `environment:` in `.github/workflows/release.yml` exactly. Create it
in the repository under Settings, Environments, so you can add a required reviewer and limit who can
publish.
