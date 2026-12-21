# frozen_string_literal: true

module Administrate
  module MCP
    module Writes
      # Describes, as a JSON schema, the attributes the Administrate form of a record posts: the new
      # form for a new record; for a stored one, the form of its AASM state when the dashboard declares
      # FORM_ATTRIBUTES_<STATE>, the edit form otherwise. Each attribute is named as the form posts it,
      # so an association is its foreign key. A field class registered with a `schema:` answers that
      # schema, narrowed to the variants the given value picks (JsonSchemaVariants), with each part it
      # repeats written once (JsonSchemaRefs) and an $id, so its references resolve inside it.
      module FormSchema
        TIME_PROPERTY = { type: 'string', description: 'ISO 8601, with a UTC offset' }.freeze
        PROPERTIES = {
          'Administrate::Field::Boolean' => { type: 'boolean' },
          'Administrate::Field::Number' => { type: 'number' },
          'Administrate::Field::HasMany' => { type: 'array', items: { type: 'string' } },
          'Administrate::Field::DateTime' => TIME_PROPERTY,
          'Administrate::Field::Date' => TIME_PROPERTY,
          'Administrate::Field::Time' => TIME_PROPERTY
        }.freeze

        class << self
          def for(dashboard, record, values = {}, only: nil)
            action = form_action(dashboard, record)
            properties = form_attributes(dashboard, action).flat_map do |attribute|
              next [] if only && !permitted_names(dashboard, record, action, attribute).intersect?(only)

              properties_of(dashboard, record, action, attribute, values)
            rescue StandardError => e
              BaseTool.report_error(e)
              []
            end
            properties = properties.to_h
            properties = properties.slice(*only) if only
            properties, definitions = JsonSchemaDefinitions.hoist(properties)
            writes = Administrate::MCP.config.writes
            schema = { type: 'object', properties:, additionalProperties: false, **definitions }
            JsonSchemaEnums.rewrite(schema, max: writes.max_enum_values, note: writes.enum_note)
          end

          def attribute_names(dashboard, record)
            action = form_action(dashboard, record)
            form_attributes(dashboard, action).flat_map do |attribute|
              permitted_names(dashboard, record, action, attribute)
            rescue StandardError => e
              BaseTool.report_error(e)
              []
            end
          end

          def form_action(dashboard, record)
            return 'new' if record.new_record?

            state = record.try(:aasm_state).to_s
            state.present? && dashboard.class.const_defined?("FORM_ATTRIBUTES_#{state.upcase}") ? state : 'edit'
          end

          private

          def form_attributes(dashboard, action)
            attributes = dashboard.form_attributes(action)
            attributes.is_a?(Hash) ? attributes.values.flatten : attributes
          end

          def permitted_names(dashboard, record, action, attribute)
            field_type = dashboard.attribute_types[attribute]
            permitted = field_type.permitted_attribute(attribute, resource_class: record.class, action:)
            Array.wrap(permitted).flat_map { |name| name.is_a?(Hash) ? name.keys : name }.map(&:to_s)
          end

          def properties_of(dashboard, record, action, attribute, values)
            field_type = dashboard.attribute_types[attribute]
            permitted = field_type.permitted_attribute(attribute, resource_class: record.class, action:)
            field = field_type.new(attribute, record.try(attribute), :form, resource: record)
            Array.wrap(permitted).flat_map { |name| named_properties(name, field, values) }
          end

          def named_properties(name, field, values)
            return [[name.keys.first.to_s, polymorphic_property]] if field.is_a?(Administrate::Field::Polymorphic)
            return name.keys.map { |key| [key.to_s, nested_property(field, values[key.to_s])] } if name.is_a?(Hash)

            [[name.to_s, property(field, values[name.to_s])]]
          end

          def property(field, value)
            settings = Administrate::MCP.config.writes.field_settings(field.class)
            return registered_property(settings.schema, field, value) if settings&.schema
            return select_property(field) if field.is_a?(Administrate::Field::Select)

            builtin_property(field)
          end

          def nested_property(field, value)
            settings = Administrate::MCP.config.writes.field_settings(field.class)
            settings&.schema ? registered_property(settings.schema, field, value) : { type: 'array' }
          end

          def builtin_property(field)
            ancestors = field.class.ancestors.map(&:name)
            PROPERTIES.find { |class_name, _| ancestors.include?(class_name) }&.last || { type: 'string' }
          end

          def registered_property(schema_for, field, value)
            schema = JsonSchemaRefs.dedupe(JsonSchemaVariants.narrow(schema_for.call(field) || {}, value))
            return schema unless schema.to_json.include?('"$ref"')

            schema.reverse_merge('$id' => "#{field.attribute}.schema.json")
          end

          def select_property(field)
            values = field.selectable_options.map { |option| option.is_a?(Array) ? option.last : option }.map(&:to_s)
            { type: 'string', enum: values.presence }.compact
          end

          def polymorphic_property
            app = defined?(GlobalID) && GlobalID.app ? GlobalID.app : 'app'
            { type: 'string', description: "The GlobalID of the record, such as gid://#{app}/Model/<id>" }
          end
        end
      end
    end
  end
end
