# Admin integration

[Back to README](../README.md)

This page shows how to add the engine's API key and feedback consoles to your admin, expose those
tables over the protocol, and customise the consent screen.

- [The API key and feedback consoles](#the-api-key-and-feedback-consoles)
- [What a host overrides](#what-a-host-overrides)
- [Different columns](#different-columns)
- [Listing the engine's tables over the protocol](#listing-the-engines-tables-over-the-protocol)
- [Customising the consent screen](#customising-the-consent-screen)

## The API key and feedback consoles

The engine ships the console for its own tables: two Administrate dashboards and two controller
concerns. Include them in controllers of your own, so that authentication, the base controller and
the policies stay yours.

```ruby
# config/routes.rb
namespace :admin do
  resources :administrate_mcp_api_keys, only: %i[index show new create destroy]
  # Only when config.persist_feedback is true: the console has nothing to show without it.
  resources :administrate_mcp_feedbacks, only: %i[index show edit update]
end

# app/dashboards/administrate_mcp_api_key_dashboard.rb
class AdministrateMcpApiKeyDashboard < Administrate::MCP::ApiKeyDashboard
end

# app/dashboards/administrate_mcp_feedback_dashboard.rb
class AdministrateMcpFeedbackDashboard < Administrate::MCP::FeedbackDashboard
end

# app/controllers/admin/administrate_mcp_api_keys_controller.rb
module Admin
  class AdministrateMcpApiKeysController < Admin::ApplicationController
    include Administrate::MCP::ApiKeysAdmin
  end
end

# app/controllers/admin/administrate_mcp_feedbacks_controller.rb
module Admin
  class AdministrateMcpFeedbacksController < Admin::ApplicationController
    include Administrate::MCP::FeedbacksAdmin
  end
end
```

`ApiKeysAdmin`:

- generates the key, stores its digest, and puts the plaintext in the flash of the redirect that
  created it, because that response is the only place it can ever be read;
- revokes on `destroy` rather than deleting, so the row still says what the token was;
- takes the key owner from `config.current_admin`, so no host code decides it twice;
- calls Pundit's `authorize` in its actions when your base controller offers it.

Both concerns point Administrate at the engine's model, which the controller's own name cannot spell.

The routes above leave out `edit` and `update`. If you add them, an admin can rename a key or take its
write access away, but gives write access to one only when `mcp_write_access_allowed?` answers `true`,
as when creating a key.

**The two empty dashboard subclasses** are the part that the engine cannot write for you.
Administrate finds a dashboard by camelizing the controller's name, and an application that registers
MCP as an inflection acronym expects `AdministrateMCPApiKeyDashboard` where one that does not expects
`AdministrateMcpApiKeyDashboard`. Name the file `administrate_mcp_api_key_dashboard.rb` and the class
whatever your own inflections produce for it; the columns come from the engine's class.

## What a host overrides

| Method | Default | Override to |
| --- | --- | --- |
| `mcp_write_access_allowed?` | `false` | Let some admins create write-enabled keys, or give write access to an existing one. |
| `mcp_api_key_owner` | `config.current_admin` | Attribute the key to someone else. |
| `scoped_resource` | every key, newest first | Show an admin only their own keys. |

```ruby
module Admin
  class AdministrateMcpApiKeysController < Admin::ApplicationController
    include Administrate::MCP::ApiKeysAdmin

    private

    def mcp_write_access_allowed?
      policy(Administrate::MCP::ApiKey).grant_write_access?
    end

    def scoped_resource
      current_administrator.full_access? ? super : super.where(admin: current_administrator)
    end
  end
end
```

## Different columns

Redefine the constants you want to change in your subclass:

```ruby
class AdministrateMcpApiKeyDashboard < Administrate::MCP::ApiKeyDashboard
  COLLECTION_ATTRIBUTES = %i[name last_used_at].freeze
end
```

For a console mounted at a path that Administrate cannot derive the dashboard from, name it
explicitly:

```ruby
module Admin
  class AdministrateMcpApiKeysController < Admin::ApplicationController
    include Administrate::MCP::ApiKeysAdmin

    administrate_mcp_resource Administrate::MCP::ApiKey, dashboard: ApiKeyConsoleDashboard
  end
end
```

## Listing the engine's tables over the protocol

The consoles above are not MCP resources: the registry leaves out the engine's dashboards and every
subclass of them. To expose one over the protocol, with its columns and the actions it declares, set
`MCP_EXPOSED = true` in your subclass:

```ruby
class AdministrateMcpApiKeyDashboard < Administrate::MCP::ApiKeyDashboard
  MCP_EXPOSED = true
  MCP_DESCRIPTION = 'API keys admins authenticate to the MCP server with.'
end
```

To expose other columns than those of the console, declare a dashboard of your own in
`app/dashboards` instead, with an `MCP_DESCRIPTION` and a `self.model`:

```ruby
# app/dashboards/administrate_mcp/api_key_dashboard.rb
module AdministrateMcp
  class ApiKeyDashboard < Administrate::BaseDashboard
    MCP_DESCRIPTION = 'API keys admins authenticate to the MCP server with.'

    ATTRIBUTE_TYPES = { id: Field::String, name: Field::String, admin: Field::BelongsTo }.freeze
    COLLECTION_ATTRIBUTES = %i[id name].freeze
    SHOW_PAGE_ATTRIBUTES = %i[id name admin].freeze
    FORM_ATTRIBUTES = %i[name].freeze

    def self.model
      Administrate::MCP::ApiKey
    end
  end
end
```

The registry finds it through `self.model`, registers it as `administrate/mcp/api_key`, and builds
record URLs from the namespaced route key, so it never shadows a resource of your own called
`api_keys`.

## Customising the consent screen

Override `app/views/administrate/mcp/o_auth/authorize.html.erb` in your application. The template has
`@application`, `@redirect_uri`, `@redirect_host` and `@scopes`.

Cleaning up old feedback rows is described in [Feedback](feedback.md#cleaning-up).
