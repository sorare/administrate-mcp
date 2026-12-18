# frozen_string_literal: true

module Console
  # Stands for a host's admin controllers that run custom actions: the admin comes from the request
  # the engine hands them, through the `config.actions.sign_in` the specs configure.
  class ActionsController < Console::ApplicationController
    before_action :require_admin

    private

    def current_admin
      request.env['dummy.admin']
    end

    def require_admin
      head :unauthorized unless current_admin
    end
  end
end
