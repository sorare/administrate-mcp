# frozen_string_literal: true

module Administrate
  module MCP
    module Actions
      # Reads the host's routes for the admin controller action an `mcp_action` without `run` goes
      # through: a route whose action has the declared name, on a controller whose Administrate
      # dashboard is the dashboard that declares it, or on the controller `controller:` names. The
      # route gives the HTTP method, the path, and whether the action runs on one record (a route
      # with an `:id`) or on the resource.
      module Routes
        Route =
          Data.define(:controller_path, :action, :verb, :member, :journey) do
            def controller_class
              "#{controller_path}_controller".camelize.constantize
            end

            def path(id)
              journey.format(id ? { id: } : {})
            end

            def accepts?(request)
              journey.matches?(request) && journey.app.matches?(request)
            end
          end

        WRITE_ACTIONS = %w[create update destroy].freeze

        AMBIGUOUS_ERROR = '%<controllers>s all route %<action>s for %<dashboard>s: name the one the action goes ' \
                          'through with `controller:`'

        class << self
          def find(dashboard_class, action, controller: nil)
            journeys = routes.select do |route|
              route.defaults[:action] == action.to_s && route.verb.present? &&
                served_by?(route, dashboard_class, controller)
            end
            controllers = journeys.map { |route| route.defaults[:controller] }.uniq
            raise ConfigurationError, ambiguous_error(controllers, action, dashboard_class) if controllers.size > 1

            journeys.first && build(journeys.first)
          end

          def custom
            custom_routes = routes.filter_map do |route|
              next unless route.verb.present? && route.verb != 'GET'
              next if WRITE_ACTIONS.include?(route.defaults[:action].to_s)

              build(route) if administrate_controller(route.defaults[:controller])
            end
            custom_routes.uniq { |route| [route.controller_path, route.action] }
          end

          def dashboard_for(route)
            controller_path = route.respond_to?(:controller_path) ? route.controller_path : route.defaults[:controller]
            return dashboards[controller_path] if dashboards.key?(controller_path)

            dashboards[controller_path] = administrate_controller(controller_path)&.new&.send(:dashboard_class)
          rescue NameError
            dashboards[controller_path] = nil
          end

          def reset!
            @dashboards = nil
          end

          private

          def served_by?(route, dashboard_class, controller)
            controller ? route.defaults[:controller] == controller : dashboard_for(route) == dashboard_class
          end

          def ambiguous_error(controllers, action, dashboard_class)
            format(AMBIGUOUS_ERROR, controllers: controllers.join(', '), action:, dashboard: dashboard_class.name)
          end

          def routes
            Rails.application.routes.routes
          end

          def build(route)
            Route.new(
              controller_path: route.defaults[:controller],
              action: route.defaults[:action].to_s,
              verb: route.verb.split('|').first,
              member: route.required_parts.include?(:id),
              journey: route
            )
          end

          def administrate_controller(controller_path)
            return if controller_path.blank?

            controller = "#{controller_path}_controller".camelize.safe_constantize
            controller if controller.is_a?(Class) && controller < Administrate::ApplicationController
          end

          def dashboards
            @dashboards ||= {}
          end
        end
      end
    end
  end
end
