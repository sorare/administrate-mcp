# frozen_string_literal: true

module Administrate
  module MCP
    # Administrate's Search without the attributes the MCP never reads (MCP_SKIPPED_ATTRIBUTES), which a
    # search would otherwise reveal piece by piece.
    class Search < Administrate::Search
      SEARCHED_CHARACTERS = 256

      def query_template
        search_attributes.map { |attr| attribute_template(attr) }.join(' OR ')
      end

      private

      def attribute_template(attr)
        table_name = query_table_name(attr)
        searchable_fields(attr).map { |field| field_template(table_name, field) }.join(' OR ')
      end

      def field_template(table_name, field)
        text = "SUBSTR(CAST(#{table_name}.#{column_to_query(field)} AS TEXT), 1, #{SEARCHED_CHARACTERS})"
        "LOWER(RTRIM(#{text})) LIKE ?"
      end

      def search_results(resources)
        search_attributes.empty? && term.present? ? resources.none : super
      end

      def search_attributes
        super - DashboardRegistry.skipped_attributes(@dashboard)
      end
    end
  end
end
