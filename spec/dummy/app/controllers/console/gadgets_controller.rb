# frozen_string_literal: true

module Console
  # Custom member actions on a gadget, reporting their outcome the way Administrate controllers do.
  class GadgetsController < Console::ActionsController
    def polish
      requested_resource.update!(label: "#{requested_resource.label} (#{params.require(:finish)})")
      flash[:notice] = request.env['administrate_mcp.action'] ? 'Gadget polished through the MCP' : 'Gadget polished'
      redirect_to console_root_path
    end

    def scrap
      flash[:alert] = "#{requested_resource.label} is still in use"
      redirect_to console_root_path
    end

    def lock
      head :forbidden
    end

    def seal
      requested_resource.update!(label: "#{requested_resource.label} (sealed)")
      flash[:notice] = "#{requested_resource.label} sealed"
      redirect_to console_root_path
    end

    private

    def console_root_path
      '/console'
    end
  end
end
