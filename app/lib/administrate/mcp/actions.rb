# frozen_string_literal: true

module Administrate
  module MCP
    # The custom admin actions dashboards declare with `mcp_action`, all served by the one
    # `admin_resource_action` tool. A declaration without a `run` block is routed through its own
    # admin controller action (see Routes and ControllerDispatch), so the controller's policy and
    # logic stay the only logic; one with a `run` block runs that block (BlockRun). Either way the
    # tool previews first and runs only with the preview's token (Invocation, PreviewToken).
    #
    # A dashboard's actions are its own: a subclass of a dashboard does not inherit them.
    module Actions
      UNKNOWN_RESOURCE_ERROR = 'Unknown resource %<resource>s: admin_resource_list_resources lists them'
      NOT_DECLARED_ERROR = 'The action %<action>s of %<resource>s is not available through the MCP: ' \
                           'admin_resource_action without action lists the actions it offers'
      EXCLUDED_ERROR = 'The action %<action>s of %<resource>s is not available in %<environment>s'
      NOT_FOUND_ERROR = '%<resource>s not found: %<id>s'

      class << self
        def declarations(dashboard_class)
          return {} unless dashboard_class.respond_to?(:mcp_actions)

          dashboard_class.mcp_actions
        end

        def exclusions(dashboard_class)
          return {} unless dashboard_class.respond_to?(:mcp_excluded_actions)

          dashboard_class.mcp_excluded_actions
        end

        def entry!(resource)
          entry = DashboardRegistry.find(resource)
          raise InvalidArgumentError, format(UNKNOWN_RESOURCE_ERROR, resource: resource.to_s.inspect) unless entry

          entry
        end

        def all(entry, include_excluded: false)
          actions = declarations(entry.dashboard_class).values.map { |declaration| Action.new(entry, declaration) }
          include_excluded ? actions : actions.select(&:available?)
        end

        def find!(entry, name)
          action = all(entry, include_excluded: true).find { |candidate| candidate.name == name.to_s }
          raise InvalidArgumentError, error(NOT_DECLARED_ERROR, entry, name) unless action
          raise InvalidArgumentError, error(EXCLUDED_ERROR, entry, name) unless action.available?

          action
        end

        def any?
          DashboardRegistry.registry.values.any? { |entry| all(entry).any? }
        end

        def uploads?(admin)
          Administrate::MCP.config.uploads.enabled &&
            DashboardRegistry.registry.values.any? do |entry|
              all(entry).any? { |action| action.uploads.any? && action.allowed_for(admin, nil) }
            end
        end

        def find_record!(entry, id, admin:)
          scope = Administrate::MCP.config.authorization.scope(admin, entry.scope)
          record = scope.find_by(id:) || friendly_find(scope, id)
          raise InvalidArgumentError, format(NOT_FOUND_ERROR, resource: entry.model_class.name, id:) unless record

          record
        end

        def reset!
          Routes.reset!
          Uploads::WriteTargets.reset!
        end

        private

        def error(template, entry, name)
          format(template, action: name.to_s.inspect, resource: entry.model_class.name.underscore,
                           environment: Administrate::MCP.config.actions.environment_name)
        end

        def friendly_find(scope, id)
          return nil unless scope.klass.respond_to?(:friendly_id_config)

          scope.find_by(scope.klass.friendly_id_config.query_field => id.to_s)
        end
      end
    end
  end
end
