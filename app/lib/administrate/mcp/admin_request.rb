# frozen_string_literal: true

module Administrate
  module MCP
    # Builds the in-memory request the engine hands one of the host's admin controllers: the path and
    # its route parameters, on `config.actions.host`, the body as a form posts it, no session, the
    # admin signed in by `config.actions.sign_in`, and `request.env['administrate_mcp.action']` set so
    # the controller can tell the MCP from a browser. Rails logs it with the filters of the host
    # (`config.filter_parameters` and `config.filter_redirect`). Extra env entries are merged in.
    module AdminRequest
      NO_SIGN_IN_ERROR = 'config.actions.sign_in is not set, so the engine cannot sign the admin into the ' \
                         'request it hands the controller. See "Declaring actions" in the README.'

      LOG_FILTERS = %w[action_dispatch.parameter_filter action_dispatch.redirect_filter].freeze

      def self.env(admin:, path:, method:, path_parameters:, form:, extra: {})
        sign_in = Administrate::MCP.config.actions.sign_in
        raise ConfigurationError, NO_SIGN_IN_ERROR unless sign_in

        env = Rack::MockRequest.env_for(
          path,
          :method => method,
          'HTTP_HOST' => Administrate::MCP.config.actions.host_name,
          'HTTP_ACCEPT' => 'text/html',
          'action_dispatch.request.path_parameters' => path_parameters,
          'action_dispatch.request.request_parameters' => form,
          ActionsConfiguration::REQUEST_ENV_KEY => true,
          **Rails.application.env_config.slice(*LOG_FILTERS),
          **extra
        )
        env['rack.session'] = ActionDispatch::Request::Session.disabled(ActionDispatch::Request.new(env))
        sign_in.call(env, admin)
        env
      end
    end
  end
end
