# frozen_string_literal: true

module Administrate
  module MCP
    # Settings for `admin_resource_action`. `sign_in` signs the admin into the request the engine
    # hands an action's own controller; `host` is the host that request names (the host of
    # `admin_origin` by default); `token_store` remembers which preview tokens were used
    # (`Rails.cache` by default); `environment` is the name `excluded_envs:` is compared with
    # (`Rails.env` by default); `preview_ttl` is how long a preview token stays valid, in seconds.
    class ActionsConfiguration
      REQUEST_ENV_KEY = 'administrate_mcp.action'

      attr_accessor :sign_in, :host, :token_store, :environment, :preview_ttl

      def initialize
        @sign_in = nil
        @host = nil
        @token_store = nil
        @environment = nil
        @preview_ttl = 30 * 60
      end

      def host_name
        return resolve(@host).to_s if @host

        URI.parse(Administrate::MCP.config.admin_origin_for.to_s).host || 'localhost'
      rescue URI::InvalidURIError
        'localhost'
      end

      def store
        @token_store || Rails.cache
      end

      def environment_name
        (@environment ? resolve(@environment) : Rails.env).to_s
      end

      private

      def resolve(value)
        value.respond_to?(:call) ? value.call : value
      end
    end
  end
end
