# frozen_string_literal: true

module Administrate
  module MCP
    # Loads the associations a list needs together: those of the collection page, or, when the caller asks for
    # fields, those behind them. The ones of the collection page stay when a field may read them on its own.
    class ListPreloads
      def self.apply(scope, dashboard, fields)
        includes = new(scope.klass, dashboard, fields).includes
        includes.any? ? scope.preload(*includes) : scope
      end

      def initialize(model_class, dashboard, fields)
        @model_class = model_class
        @dashboard = dashboard
        @names = Array(fields).map(&:to_sym)
      end

      def includes
        names.empty? ? collection_includes : requested_includes
      end

      private

      attr_reader :model_class, :dashboard, :names

      def collection_includes
        dashboard.collection_includes
      end

      def requested_includes
        requested = names.select { |name| preloadable?(name) }
        return collection_includes | requested unless names.all? { |name| reads_only_itself?(name) }

        collection_includes.select { |include| names.intersect?(include.is_a?(Hash) ? include.keys : [include]) } |
          requested
      end

      def preloadable?(name)
        reflection = model_class.reflect_on_association(name)
        reflection&.belongs_to? && !reflection.polymorphic? && dashboard.attribute_types[name]&.eager_load?
      end

      def reads_only_itself?(name)
        stored = model_class.has_attribute?(name) || model_class.reflect_on_association(name)
        stored && FieldSerializer.serializer_for(dashboard.attribute_types[name]).is_a?(Symbol)
      end
    end
  end
end
