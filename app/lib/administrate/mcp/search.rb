# frozen_string_literal: true

module Administrate
  module MCP
    # Administrate's Search without the attributes the MCP never reads (MCP_SKIPPED_ATTRIBUTES and the
    # skipped field classes, on the dashboard and on the one of an association it searches), which a
    # search would otherwise reveal piece by piece.
    class Search < Administrate::Search
      private

      def search_results(resources)
        search_attributes.empty? && term.present? ? resources.none : super
      end

      def search_attributes
        (super - DashboardRegistry.hidden_attributes(@dashboard)).reject { |attr| searchable_fields(attr).empty? }
      end

      def searchable_fields(attr)
        return super unless association_search?(attr)

        dashboard_class = DashboardRegistry.dashboard_class_for(associated_class(attr))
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
