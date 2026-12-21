# frozen_string_literal: true

module Administrate
  module MCP
    # Administrate's Search with exact matching by default: `*` is the only wildcard, so an id or a
    # slug does not accidentally match every row that contains it.
    class FastSearch < Search
      PRIMARY_COLUMN_NAMES = %i[id slug].freeze

      def query_template
        term.blank? ? '' : super
      end

      def operator
        exact_term.include?('%') ? 'LIKE' : '='
      end

      def query_values
        [exact_term] * search_attributes.sum { |attr| searchable_fields(attr).count }
      end

      def exact_term
        term.downcase.tr('*', '%').presence || '%'
      end

      private

      def field_template(table_name, field)
        column_name = column_to_query(field)
        return "LOWER(CAST(#{table_name}.#{column_name} AS TEXT)) #{operator} ?" unless primary?(field)

        "CAST(#{table_name}.#{column_name} AS TEXT) #{operator} ?"
      end

      def primary?(field)
        PRIMARY_COLUMN_NAMES.include?(field)
      end
    end
  end
end
