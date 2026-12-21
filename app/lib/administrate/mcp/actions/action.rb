# frozen_string_literal: true

module Administrate
  module MCP
    module Actions
      # One declared action of one registered resource: its declaration, read together with the
      # resource's dashboard and, for an action without `run`, the route of its controller action.
      # It checks the parameters a call passes against the declaration, and answers whether the
      # authorization adapter lets an admin run it.
      class Action
        NOT_ROUTED_ERROR = 'The admin routes no %<action>s action for %<resource>s'

        SCALAR_TYPES = {
          'string' => [String], 'integer' => [Integer], 'number' => [Numeric], 'boolean' => [TrueClass, FalseClass]
        }.freeze

        attr_reader :entry, :declaration

        delegate :name, :description, :params, :excluded_envs, :routed?, :predicate, to: :declaration

        def initialize(entry, declaration)
          @entry = entry
          @declaration = declaration
        end

        def resource_name
          entry.model_class.name.underscore
        end

        def key
          "#{resource_name}##{name}"
        end

        def reversible?
          declaration.reversible
        end

        def available?
          excluded_envs.exclude?(Administrate::MCP.config.actions.environment_name)
        end

        def route
          return @route if defined?(@route)

          @route = routed? ? Routes.find(entry.dashboard_class, name, controller: declaration.controller) : nil
        end

        def route!
          route || raise(InvalidArgumentError, format(NOT_ROUTED_ERROR, action: name, resource: resource_name))
        end

        def callable?
          !routed? || !route.nil?
        end

        def member?
          routed? ? route!.member : declaration.on == :member
        end

        def uploads
          @uploads ||= Uploads::Declarations.action_attributes(entry.dashboard_class, name, declaration.uploads)
        end

        def allowed_for(admin, record)
          target = authorization_target(record)
          authorization = Administrate::MCP.config.authorization
          return nil if routed? && !declaration.predicate_declared? && !authorization.defines?(admin, target, predicate)

          authorization.authorized?(admin, target, predicate)
        end

        def authorization_target(record)
          return record if record
          return entry.model_class.new if !routed? && declaration.on == :collection

          entry.model_class
        end

        def display_name(record)
          entry.dashboard_class.new.display_resource(record)
        end

        def params_schema
          properties = params.transform_values { |param| property_schema(param) }
                             .merge(Uploads::Declarations.param_schemas(self).transform_keys(&:to_s))
          required = params.select { |_, param| param[:required] }.keys
          { type: 'object', properties:, required:, additionalProperties: false }
        end

        def param_errors(values)
          values = values.to_h.transform_keys(&:to_s)
          errors = [unknown_params_error(values.keys - params_schema[:properties].keys), missing_params_error(values),
                    *type_errors(values), *enum_errors(values)].compact
          errors.presence || schema_errors(values)
        end

        def file_param?(key)
          param = params[key.to_s]
          param.present? && (param[:type] == 'file' || (param[:type] == 'array' && param.dig(:items, :type) == 'file'))
        end

        def default_filename(key)
          params.dig(key.to_s, :filename) || "#{key}.txt"
        end

        def summary(allowed:, allowed_reason: nil)
          {
            name:,
            description:,
            on: member? ? 'one record (give its id)' : 'the resource (no id)',
            reversible: reversible?,
            params: params_schema,
            allowed:,
            **(allowed_reason ? { allowed_reason: } : {})
          }
        end

        private

        def unknown_params_error(unknown)
          return if unknown.empty?

          "#{unknown.join(', ')}: not a parameter of #{name} (#{params_schema[:properties].keys.join(', ').presence ||
            'none'})"
        end

        def missing_params_error(values)
          missing = params.select { |key, param| param[:required] && absent?(values, key, param) }.keys
          "#{missing.join(', ')}: missing" if missing.any?
        end

        def absent?(values, key, param)
          param[:nullable] ? !values.key?(key) : values[key].nil?
        end

        def type_errors(values)
          params.filter_map do |key, param|
            next null_error(key, param) if values.key?(key) && values[key].nil?
            next if values[key].nil? || param[:type] == 'file' || of_type?(values[key], param)

            "#{key} must be #{type_description(param)}"
          end
        end

        def null_error(key, param)
          return if param[:nullable] || param[:required]

          "#{key} must be #{value_description(param)}, not null: leave it out to not set it"
        end

        def of_type?(value, param)
          return value.is_a?(Array) && value.all? { |item| item_of_type?(item, param[:items], param[:schema]) } if
            param[:type] == 'array'
          return value.is_a?(Hash) if param[:type] == 'object'

          SCALAR_TYPES.fetch(param[:type], []).any? { |type| value.is_a?(type) }
        end

        def item_of_type?(item, items, schema = nil)
          return true if items.nil? && schema&.key?(:items)
          return SCALAR_TYPES.values.flatten.any? { |type| item.is_a?(type) } if items.nil?

          items[:type] == 'file' || of_type?(item, items)
        end

        def type_description(param)
          param[:nullable] ? "#{value_description(param)} or null" : value_description(param)
        end

        def value_description(param)
          return "an array of #{param.dig(:items, :type) || 'scalar'} values" if param[:type] == 'array'

          "#{%w[integer object].include?(param[:type]) ? 'an' : 'a'} #{param[:type]}"
        end

        def enum_errors(values)
          params.filter_map do |key, param|
            next if param[:enum].nil? || values[key].nil? || !of_type?(values[key], param)
            next if Array.wrap(values[key]).all? { |value| param[:enum].include?(value.to_s) }

            "#{key} must be one of #{param[:enum].join(', ')}"
          end
        end

        def property_schema(param)
          return file_schema(param[:description]) if param[:type] == 'file'

          schema = param.slice(:type, :description, :enum).compact
          schema[:items] = property_schema(param[:items]) if param[:items]
          schema = nullable_schema(schema) if param[:nullable]
          schema.merge(param[:schema] || {})
        end

        def nullable_schema(schema)
          schema.merge(type: [schema[:type], 'null'], enum: schema[:enum] && [*schema[:enum], nil]).compact
        end

        def schema_errors(values)
          JSONSchemer.schema(params_schema.deep_stringify_keys)
                     .validate(given_values(values).deep_stringify_keys)
                     .pluck('error')
        end

        def given_values(values)
          values.reject { |key, value| value.nil? && !params.dig(key, :nullable) }
        end

        def file_schema(description)
          {
            description: [description, 'The text of the file, or an object with filename and either content (text) ' \
                                       'or base64 (binary).'].compact.join(' '),
            oneOf: [
              { type: 'string' },
              {
                type: 'object',
                properties: { filename: { type: 'string' }, content: { type: 'string' }, base64: { type: 'string' } },
                required: %w[filename],
                additionalProperties: false
              }
            ]
          }
        end
      end
    end
  end
end
