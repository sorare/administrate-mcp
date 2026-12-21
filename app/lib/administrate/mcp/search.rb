# frozen_string_literal: true

module Administrate
  module MCP
    # Administrate's Search without the attributes the MCP never reads (MCP_SKIPPED_ATTRIBUTES), which a
    # search would otherwise reveal piece by piece.
    class Search < Administrate::Search
      private

      def search_results(resources)
        search_attributes.empty? && term.present? ? resources.none : super
      end

      def search_attributes
        super - DashboardRegistry.skipped_attributes(@dashboard)
      end
    end
  end
end
