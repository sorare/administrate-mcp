# frozen_string_literal: true

module Administrate
  module MCP
    module Writes
      # Writes the definitions that several properties of a schema carry once, at its root. A registered
      # field schema keeps its own `definitions` or `$defs` and an `$id` its references resolve against;
      # when two or more properties carry them, each property whose references all point into its
      # definitions, and whose definitions agree with the others' of the same name, gives them up to
      # the root and drops its `$id`, so its references resolve against the root instead.
      module JsonSchemaDefinitions
        KEYS = %w[definitions $defs].freeze
        LOCAL_REF_PREFIXES = ['#/definitions/', '#/$defs/'].freeze

        class << self
          def hoist(properties)
            candidates = properties.select { |_, property| hoistable?(property) }
            return [properties, {}] if candidates.size < 2

            definitions = KEYS.index_with { {} }
            hoisted = properties.to_h do |name, property|
              [name, candidates.key?(name) ? take_definitions(property, definitions) : property]
            end
            [hoisted, definitions.reject { |_, schemas| schemas.empty? }]
          end

          private

          def take_definitions(property, definitions)
            return property unless consistent?(property, definitions)

            KEYS.each { |key| definitions[key].merge!(property[key] || {}) }
            property.except('$id', *KEYS)
          end

          def hoistable?(property)
            return false unless property.is_a?(Hash) && property.key?('$id')

            property.to_json.scan(/"\$ref":"([^"]*)"/).flatten.all? { |ref| ref.start_with?(*LOCAL_REF_PREFIXES) }
          end

          def consistent?(property, definitions)
            KEYS.all? do |key|
              (property[key] || {}).all? { |name, schema| definitions[key].fetch(name, schema) == schema }
            end
          end
        end
      end
    end
  end
end
