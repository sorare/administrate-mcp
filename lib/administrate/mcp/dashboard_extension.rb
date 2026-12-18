# frozen_string_literal: true

require 'administrate/base_dashboard'

module Administrate
  module MCP
    # Adds the MCP declarations to every Administrate dashboard: the `mcp_action` and
    # `mcp_excluded_action` macros, and `mcp_actions` and `mcp_excluded_actions`, which answer what
    # the dashboard itself declared, never what a parent dashboard did. `MCP_DESCRIPTION` and
    # `MCP_BASE_SCOPE` stay plain constants, read by the registry.
    module DashboardExtension
      module ClassMethods
        def mcp_action(name, **, &)
          declaration = Administrate::MCP::Actions::Declaration.new(name, **, &)
          raise ArgumentError, "#{self.name}: mcp_action #{name} is declared twice" if own_mcp_actions.key?(name.to_s)

          own_mcp_actions[name.to_s] = declaration
        end

        def mcp_excluded_action(name, reason:)
          raise ArgumentError, "#{self.name}: mcp_excluded_action #{name} needs a reason" if reason.to_s.strip.empty?

          own_mcp_excluded_actions[name.to_s] = reason.to_s
        end

        def mcp_actions
          own_mcp_actions.dup
        end

        def mcp_excluded_actions
          own_mcp_excluded_actions.dup
        end

        private

        def own_mcp_actions
          @own_mcp_actions ||= {}
        end

        def own_mcp_excluded_actions
          @own_mcp_excluded_actions ||= {}
        end
      end

      def self.install!
        return if Administrate::BaseDashboard.respond_to?(:mcp_actions)

        Administrate::BaseDashboard.extend(ClassMethods)
      end
    end
  end
end
