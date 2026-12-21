# frozen_string_literal: true

module Administrate
  module MCP
    # Maps resource names (e.g. "card", "card_factory/card_sample") to their dashboard and model
    # classes. Dashboards can declare MCP_DESCRIPTION to provide a human-readable description for
    # LLM tool discovery, MCP_BASE_SCOPE (a proc returning a relation) to override the model's
    # default scope, MCP_SKIPPED_ATTRIBUTES to keep attributes out of MCP reads, and
    # MCP_EXPOSED = false to leave the resource out of the registry altogether.
    # default scope for MCP reads — mirroring an admin controller's custom scoped_resource.
    # The engine's own dashboards and their subclasses are left out unless they set MCP_EXPOSED = true.
    class DashboardRegistry
      KEPT_ALIAS = 'mcp_kept'

      Entry =
        Struct.new(:dashboard_class, :model_class, :description, :base_scope, keyword_init: true) do
          def scope
            base_scope ? base_scope.call : model_class.all
          end

          def within_base_scope(relation)
            return relation unless base_scope

            kept = scope.unscope(:order, :limit, :offset)
            keys = Array(model_class.primary_key)
            return report_missing_primary_key if keys.empty?

            key_columns = Arel::Nodes::Grouping.new(keys.map { |key| model_class.arel_table[key] })
            relation.where(key_columns.in(keys_of(kept, keys).arel))
          end

          private

          def report_missing_primary_key
            message = "MCP_BASE_SCOPE of #{dashboard_class.name} needs a primary key on #{model_class.name}"
            BaseTool.report_error(Administrate::MCP::ConfigurationError.new(message))
            nil
          end

          def keys_of(kept, keys)
            kept_records = Arel::Table.new(KEPT_ALIAS)
            model_class.base_class.unscoped
                       .from(kept.reselect(*keys), KEPT_ALIAS)
                       .select(keys.map { |key| kept_records[key] })
          end
        end

      class << self
        def find(resource_name)
          key = resource_name.to_s.underscore.singularize
          registry[key]
        end

        def resource_names
          registry.keys.sort
        end

        def reset!
          @registry = nil
        end

        def registry
          @registry ||= build_registry
        end

        def build_registry
          dashboard_files.each_with_object({}) do |file, result|
            entry = build_entry(file)
            next unless entry

            result[entry.model_class.name.underscore] = entry
          rescue NameError
            next
          end
        end

        def build_entry(file)
          require_dependency file
          class_name = dashboard_class_name(file)
          dashboard_class = class_name.safe_constantize
          return unless dashboard_class
          return unless dashboard_class < Administrate::BaseDashboard
          return unless exposed?(dashboard_class)

          model_class = infer_model_class(dashboard_class, class_name)
          return unless model_class

          Entry.new(
            dashboard_class:,
            model_class:,
            description: dashboard_constant(dashboard_class, :MCP_DESCRIPTION),
            base_scope: dashboard_constant(dashboard_class, :MCP_BASE_SCOPE)
          )
        end

        def dashboard_files
          dashboard_roots.flat_map { |root| Dir[File.join(root, '**', '*_dashboard.rb')] }
        end

        def dashboard_class_name(file)
          root = dashboard_roots.find { |candidate| file.start_with?("#{candidate}/") }
          file.delete_prefix("#{root}/").delete_suffix('.rb').camelize
        end

        def infer_model_class(dashboard_class, class_name)
          dashboard_class.model
        rescue StandardError
          class_name.delete_suffix('Dashboard').safe_constantize
        end

        def entry_for(model_class)
          registry[model_class.name.underscore]
        end

        def dashboard_class_for(model_class)
          entry_for(model_class)&.dashboard_class || "#{model_class.name}Dashboard".safe_constantize
        end

        def withheld?(model_class)
          entry_for(model_class).nil? && dashboard_class_for(model_class).present?
        end

        def within_base_scope(relation)
          entry = entry_for(relation.klass)
          entry ? entry.within_base_scope(relation) : relation
        end

        def skipped_attributes(dashboard)
          dashboard_class = dashboard.is_a?(Class) ? dashboard : dashboard.class
          Array(dashboard_constant(dashboard_class, :MCP_SKIPPED_ATTRIBUTES)).map(&:to_sym)
        end

        def hidden_attributes(dashboard)
          skipped_fields = dashboard.attribute_types.select do |_, field_spec|
            FieldSerializer.skip_field?(FieldSerializer.resolve_field_class(field_spec))
          end
          skipped_attributes(dashboard) | skipped_fields.keys
        end

        private

        def exposed?(dashboard_class)
          exposed = dashboard_constant(dashboard_class, :MCP_EXPOSED)
          exposed.nil? ? !engine_dashboard?(dashboard_class) : exposed
        end

        def engine_dashboard?(dashboard_class)
          dashboard_class.ancestors.grep(Class).any? { |ancestor| ancestor.module_parent == Administrate::MCP }
        end

        def dashboard_roots
          Administrate::MCP.config.dashboard_directories
        end

        # `inherit: false`: a constant of the same name defined at the top level of the host would
        # otherwise be found on every dashboard, and a stray MCP_EXPOSED = false would empty the
        # registry. A dashboard that wants one has to declare it itself.
        def dashboard_constant(dashboard_class, name)
          dashboard_class.const_defined?(name, false) ? dashboard_class.const_get(name, false) : nil
        end
      end
    end
  end
end
