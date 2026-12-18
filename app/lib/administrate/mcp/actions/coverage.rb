# frozen_string_literal: true

module Administrate
  module MCP
    module Actions
      # Compares the host's custom admin routes with what its dashboards declare, so a host can keep
      # a spec that fails when a new custom action is neither offered through the MCP nor kept out of
      # it on purpose. A custom route is a non-GET route of an Administrate controller whose action is
      # not `create`, `update` or `destroy`, named `<controller path>#<action>`. It is decided when the
      # controller's dashboard declares it with `mcp_action` or excludes it with `mcp_excluded_action`.
      # `baseline` lists the routes still undecided when the spec was introduced.
      class Coverage
        attr_reader :baseline

        def initialize(baseline: [])
          @baseline = Array(baseline).map(&:to_s)
        end

        def custom_routes
          @custom_routes ||= Routes.custom.index_by { |route| "#{route.controller_path}##{route.action}" }
        end

        def undecided
          open_routes - baseline
        end

        def stale_baseline
          baseline - open_routes
        end

        def unrouted_declarations
          DashboardRegistry.registry.values.flat_map do |entry|
            Actions.all(entry, include_excluded: true).filter_map do |action|
              action.key if action.routed? && action.route.nil?
            end
          end
        end

        def unrouted_exclusions
          DashboardRegistry.registry.values.flat_map do |entry|
            Actions.exclusions(entry.dashboard_class).keys.filter_map do |name|
              "#{entry.model_class.name.underscore}##{name}" unless routed_on?(entry.dashboard_class, name)
            end
          end
        end

        private

        def open_routes
          custom_routes.reject { |_, route| decided?(route) }.keys
        end

        def decided?(route)
          dashboard = Routes.dashboard_for(route)
          return false unless dashboard

          Actions.declarations(dashboard).key?(route.action) || Actions.exclusions(dashboard).key?(route.action)
        end

        def routed_on?(dashboard_class, name)
          custom_routes.values.any? { |route| route.action == name && Routes.dashboard_for(route) == dashboard_class }
        end
      end
    end
  end
end
