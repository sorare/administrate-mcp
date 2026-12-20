# frozen_string_literal: true

module Console
  # The plain Administrate create and update of articles. A viewer is refused by authorized_action?,
  # an admin with the "restricted" role by a redirect with an alert, as hosts guard their consoles.
  class ArticlesController < Console::ActionsController
    REFUSED_ALERT = 'Your roles do not let you change articles.'

    before_action :refuse_restricted

    private

    def resource_params
      super.tap do |params|
        params[:metadata] = JSON.parse(params[:metadata]) if params[:metadata].is_a?(String)
      end
    end

    def authorized_action?(_resource, action_name)
      %w[create update].exclude?(action_name.to_s) || current_admin&.role != 'viewer'
    end

    def refuse_restricted
      return unless %w[create update].include?(action_name) && current_admin&.role == 'restricted'

      redirect_to '/console', alert: REFUSED_ALERT
    end
  end
end
