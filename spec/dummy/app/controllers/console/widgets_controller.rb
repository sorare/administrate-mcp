# frozen_string_literal: true

module Console
  # Custom actions on widgets: a file import, an export sent as a file, and a page rendered back.
  class WidgetsController < Console::ActionsController
    def import
      names = params.require(:file).read.lines.map(&:strip).compact_blank
      names.each { |name| Widget.create!(name:, admin: current_admin, featured: params[:featured] == 'true') }
      redirect_to '/console', notice: "Imported #{names.size} widgets"
    end

    def export
      send_data Widget.order(:name).pluck(:name).join("\n"), filename: 'widgets.csv', type: 'text/csv'
    end

    def audit
      render content_type: 'text/html',
             body: "<html><body><nav>Menu</nav><main><h1>Audit</h1><p>#{requested_resource.name} is fine</p>" \
                   '</main><script>ignored()</script></body></html>'
    end

    def purge_all
      head :no_content
    end

    def reindex
      head :no_content
    end
  end
end
