# frozen_string_literal: true

module Administrate
  module MCP
    module Writes
      # Keeps, of each oneOf of a JSON schema, the variant a value picks: the variant whose single-value
      # properties (a template, a type) all match the value. A value that picks none gets the names of
      # the variants and the property that picks one, rather than the schema of every variant, which
      # can weigh megabytes.
      module JsonSchemaVariants
        def self.narrow(schema, value)
          narrowed = narrow_node(schema.deep_stringify_keys, parse(value))
          narrowed.to_json.include?('"$ref"') ? narrowed : narrowed.except('definitions')
        end

        def self.parse(value)
          return value unless value.is_a?(String)

          JSON.parse(value)
        rescue JSON::ParserError
          nil
        end

        def self.narrow_node(schema, value)
          return schema unless schema.is_a?(Hash)

          keys = discriminators(schema['oneOf'])
          return narrow_variants(schema, keys, value) if keys.any?
          return schema unless schema['properties'].is_a?(Hash)

          object = value.is_a?(Hash) ? value : {}
          schema.merge(
            'properties' => schema['properties'].to_h { |name, property| [name, narrow_node(property, object[name])] }
          )
        end

        def self.narrow_variants(schema, keys, value)
          variants = schema['oneOf']
          picked = picked_variant(variants, keys, value)
          return schema.merge('oneOf' => [narrow_node(picked, value)]) if picked

          schema.except('oneOf').merge(
            'description' => [schema['description'], variants_description(variants, keys)].compact.join(' '),
            'properties' =>
              (schema['properties'] || {}).merge(
                keys.index_with do |key|
                  { 'type' => 'string', 'enum' => variants.map do |variant|
                    single_value(variant, key)
                  end }
                end
              )
          )
        end

        def self.picked_variant(variants, keys, value)
          return unless value.is_a?(Hash)

          variants.find { |variant| keys.all? { |key| single_value(variant, key) == value[key].to_s } }
        end

        def self.variants_description(variants, keys)
          "One of #{variants.size} variants, picked by #{keys.join(' and ')}: set it and preview again to get the " \
            'schema of that variant.'
        end

        def self.discriminators(variants)
          return [] unless variants.is_a?(Array) && variants.size > 1

          variants
            .map { |variant| variant.is_a?(Hash) ? variant.fetch('properties', {}).keys : [] }
            .reduce(:&)
            .select { |key| variants.all? { |variant| single_value(variant, key) } }
        end

        def self.single_value(variant, key)
          property = variant.dig('properties', key)
          return unless property.is_a?(Hash)
          return property['const'].to_s if property.key?('const')

          property['enum'].first.to_s if property['enum'].is_a?(Array) && property['enum'].size == 1
        end
      end
    end
  end
end
