# frozen_string_literal: true

module Administrate
  module MCP
    module Writes
      # A resource `admin_resource_write` may write: the dashboard and model its name gives in the
      # registry, and the admin controller the host's routes send its `create` or `update` to. A
      # resource is writable when the admin routes the action, its model is not one of
      # `config.writes.rejected_models`, and its dashboard does not list the current environment in
      # MCP_WRITE_EXCLUDED_ENVS. Everything else is the admin's: its form, its controller, its policy.
      # A record is looked up in MCP_BASE_SCOPE, as the read tools look it up, and refused when its own class
      # is a rejected model, or would become one. The tool shows only the columns behind the dashboard's
      # attributes.
      class Resource
        UNKNOWN_ERROR = 'resource %<name>s is not an admin resource: give the name admin_resource_list_resources ' \
                        'answers'
        REJECTED_ERROR = 'resource %<name>s gives admin access, which the MCP never writes: change it in the admin'
        NOT_ROUTED_ERROR = 'The admin cannot %<action>s a %<name>s, so neither can the MCP'
        EXCLUDED_ENV_ERROR = 'The MCP does not write a %<name>s in the %<environment>s environment: change it in ' \
                             'the admin'
        NOT_FOUND_ERROR = 'No %<resource>s has the id %<id>s: give the id that admin_resource_show answers, never ' \
                          'a slug'

        attr_reader :name, :model_class, :dashboard_class, :entry

        def self.find!(name)
          entry = DashboardRegistry.find(name)
          raise InvalidArgumentError, format(UNKNOWN_ERROR, name: name.to_s.inspect) unless entry

          new(entry).tap(&:check_writable!)
        end

        def self.rejected?(model_class)
          names = Administrate::MCP.config.writes.rejected_model_names
          model_class.ancestors.any? { |ancestor| names.include?(ancestor.name) }
        end

        def initialize(entry)
          @entry = entry
          @model_class = entry.model_class
          @dashboard_class = entry.dashboard_class
          @name = model_class.name.underscore
        end

        def dashboard
          dashboard_class.new
        end

        def check_writable!
          refuse_rejected!(model_class)

          environment = Administrate::MCP.config.actions.environment_name
          return unless excluded_environments.include?(environment)

          raise InvalidArgumentError, format(EXCLUDED_ENV_ERROR, name:, environment:)
        end

        def route!(action)
          Actions::Routes.find(dashboard_class, action) ||
            raise(InvalidArgumentError, format(NOT_ROUTED_ERROR, action:, name:))
        end

        def authorize!(admin, action, record = nil)
          target = record || model_class.new
          predicate = :"#{action}?"
          authorization = Administrate::MCP.config.authorization
          return unless authorization.defines?(admin, target, predicate)
          return if authorization.authorized?(admin, target, predicate)

          raise ResourceForbiddenError, "Your admin roles do not let you #{action} this #{name}"
        end

        def find_record!(id, admin:)
          scope = Administrate::MCP.config.authorization.scope(admin, entry.scope)
          record = scope.find_by(id:)
          raise InvalidArgumentError, format(NOT_FOUND_ERROR, resource: name, id:) unless record

          refuse_rejected!(record.class)
          record
        end

        def refuse_rejected_record!(record)
          refuse_rejected!(record.class)
          refuse_rejected_type!(record.attributes)
        end

        def refuse_rejected_type!(attributes)
          column = model_class.inheritance_column
          return unless model_class.columns_hash.key?(column)

          type = model_class.type_for_attribute(column).cast(attributes[column])
          refuse_rejected!(model_class.sti_class_for(type)) if type.present?
        rescue ActiveRecord::SubclassNotFound
          nil
        end

        def shown_columns
          @shown_columns ||= dashboard_class::ATTRIBUTE_TYPES.keys.flat_map { |attribute| columns_of(attribute) } &
                             model_class.column_names
        end

        def hidden_attributes
          encrypted = model_class.respond_to?(:encrypted_attributes) ? model_class.encrypted_attributes.to_a : []
          (DashboardRegistry.skipped_attributes(dashboard_class) + skipped_fields + encrypted)
            .flat_map { |attribute| [attribute.to_s, *written_names(attribute)] }.uniq
        end

        def columns_of(attribute)
          reflection = model_class.reflect_on_association(attribute)
          return [attribute.to_s] unless reflection&.belongs_to?

          [reflection.foreign_key.to_s, (reflection.foreign_type.to_s if reflection.polymorphic?)].compact
        end

        private

        def refuse_rejected!(written_class)
          return unless self.class.rejected?(written_class)

          raise InvalidArgumentError, format(REJECTED_ERROR, name: written_class.name.underscore)
        end

        def skipped_fields
          skipped = Administrate::MCP.config.skipped_field_classes
          dashboard_class::ATTRIBUTE_TYPES.keys.select do |attribute|
            field_class = FieldSerializer.resolve_field_class(dashboard_class::ATTRIBUTE_TYPES[attribute])
            field_class.is_a?(Class) && field_class.ancestors.any? { |ancestor| skipped.include?(ancestor.name) }
          end
        end

        def written_names(attribute)
          reflection = model_class.reflect_on_association(attribute)
          reflection&.collection? ? ["#{attribute.to_s.singularize}_ids"] : columns_of(attribute)
        end

        def excluded_environments
          return [] unless dashboard_class.const_defined?(:MCP_WRITE_EXCLUDED_ENVS, false)

          Array(dashboard_class.const_get(:MCP_WRITE_EXCLUDED_ENVS, false)).map(&:to_s)
        end
      end
    end
  end
end
