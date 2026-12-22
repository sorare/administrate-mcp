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

      def run_on_primary_key
        return unless uuid_primary_key_first?

        filter_results(@scoped_resource.left_joins(tables_to_join).where(@scoped_resource.primary_key => exact_term))
      end

      def operator
        exact_term.include?('%') ? 'LIKE' : '='
      end

      def exact_term
        typed_term.downcase
      end

      private

      def pattern
        exact_term
      end

      def text_comparison(column, field)
        return ["LOWER(CAST(#{column} AS TEXT)) #{operator} ?", pattern] unless primary?(field)

        terms = [pattern, typed_term].uniq
        condition = terms.map { "CAST(#{column} AS TEXT) #{operator} ?" }.join(' OR ')
        [condition, *terms]
      end

      def typed_term
        term.tr('*', '%').presence || '%'
      end

      def uuid_primary_key_first?
        return false unless exact_term.match?(COMPLETE_UUID) && searched_columns.many?

        uuid_columns = searched_columns.select { |attr, field| uuid_column?(attr, field) }
        uuid_columns.map { |attr, _| attr.to_s } == [@scoped_resource.primary_key]
      end

      def primary?(field)
        PRIMARY_COLUMN_NAMES.include?(field)
      end
    end
  end
end
