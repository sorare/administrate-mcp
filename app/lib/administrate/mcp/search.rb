# frozen_string_literal: true

module Administrate
  module MCP
    # Administrate's Search without the attributes the MCP never reads (MCP_SKIPPED_ATTRIBUTES and the
    # skipped field classes, on the dashboard and on the one of an association it searches), which a
    # search would otherwise reveal piece by piece. An association whose dashboard the MCP does not
    # expose is not searched at all. A uuid column is compared as a uuid when the term is a complete
    # one, so its index serves the search, and left out when no uuid can contain the term.
    class Search < Administrate::Search
      SEARCHED_CHARACTERS = 256
      COMPLETE_UUID = /\A\h{8}(?:-\h{4}){3}-\h{12}\z/
      PARTIAL_UUID = /\A[\h%_\\-]*\z/

      def query_template
        comparisons.map(&:first).join(' OR ')
      end

      def query_values
        comparisons.flat_map { |_condition, *values| values }
      end

      private

      def pattern
        "%#{term.downcase}%"
      end

      def comparisons
        @comparisons ||= searched_columns.filter_map do |attr, field|
          column = "#{query_table_name(attr)}.#{column_to_query(field)}"
          uuid_column?(attr, field) ? uuid_comparison(column) : text_comparison(column, field)
        end
      end

      def searched_columns
        search_attributes.flat_map { |attr| searchable_fields(attr).map { |field| [attr, field] } }
      end

      def uuid_column?(attr, field)
        model_class = association_search?(attr) ? associated_class(attr) : @scoped_resource
        column = model_class.columns_hash[field.to_s]
        column&.type == :uuid && !column.try(:array)
      end

      def uuid_comparison(column)
        uuid = pattern.delete('%')
        return ["#{column} = ?", uuid] if uuid.match?(COMPLETE_UUID)

        ["CAST(#{column} AS TEXT) LIKE ?", pattern] if pattern.include?('%') && pattern.match?(PARTIAL_UUID)
      end

      def text_comparison(column, _field)
        ["LOWER(RTRIM(SUBSTR(CAST(#{column} AS TEXT), 1, #{SEARCHED_CHARACTERS}))) LIKE ?", pattern]
      end

      def search_results(resources)
        comparisons.empty? && term.present? ? resources.none : super
      end

      def search_attributes
        (super - DashboardRegistry.hidden_attributes(@dashboard)).reject { |attr| searchable_fields(attr).empty? }
      end

      def searchable_fields(attr)
        return super unless association_search?(attr)

        model_class = associated_class(attr)
        return [] if DashboardRegistry.withheld?(model_class)

        dashboard_class = DashboardRegistry.dashboard_class_for(model_class)
        return super unless dashboard_class

        hidden = DashboardRegistry.hidden_attributes(dashboard_class.new)
        super.reject { |field| hidden.include?(field.to_sym) }
      end

      def associated_class(attr)
        class_name = attribute_types[attr].options[:class_name]
        class_name ? class_name.constantize : @scoped_resource.reflect_on_association(attr).klass
      end
    end
  end
end
