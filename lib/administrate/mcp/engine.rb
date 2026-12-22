# frozen_string_literal: true

module Administrate
  module MCP
    # Mounts the models, controllers, tools and dashboard DSL into the host application.
    class Engine < ::Rails::Engine
      isolate_namespace Administrate::MCP

      initializer 'administrate_mcp.inflection', before: :set_autoload_paths do
        Rails.autoloaders.each { |loader| loader.inflector.inflect('mcp' => 'MCP') }
      end

      initializer 'administrate_mcp.delete_admin_credentials' do
        Rails.autoloaders.each do |loader|
          loader.on_load do |constant_name, constant|
            next unless constant_name == Administrate::MCP.config.admin_class_name.to_s.delete_prefix('::')
            next unless constant.is_a?(Class) && constant < ActiveRecord::Base

            constant.after_destroy { |admin| DeleteAdminCredentials.call(admin) }
          end
        end
      end

      config.to_prepare do
        require 'administrate/mcp/dashboard_extension'
        Administrate::MCP::DashboardExtension.install!
        Administrate::MCP::DashboardRegistry.reset!
        Administrate::MCP::Actions.reset!
      end
    end
  end
end
