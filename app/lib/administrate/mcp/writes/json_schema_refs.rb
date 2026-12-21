# frozen_string_literal: true

module Administrate
  module MCP
    module Writes
      # Writes each part of at least MIN_BYTES a JSON schema repeats once, under $defs, and points every
      # copy to it with a $ref, so a schema that nests the same large definition many times stays small.
      module JsonSchemaRefs
        MIN_BYTES = 1024
        SCHEMA_MAPS = %w[properties patternProperties definitions $defs dependencies].freeze
        SCHEMA_KEYWORDS = %w[
          items
          additionalItems
          additionalProperties
          not
          if
          then
          else
          contains
          propertyNames
          oneOf
          anyOf
          allOf
        ].freeze

        def self.dedupe(schema)
          counts = Hash.new(0)
          count(schema, counts)
          repeated = counts.select { |_json, count| count > 1 }.keys.to_set
          return schema if repeated.empty?

          defs = {}
          deduped = replace(schema, repeated, defs, root: true)
          deduped.merge('$defs' => deduped.fetch('$defs', {}).merge(defs.values.to_h))
        end

        def self.count(node, counts)
          each_schema(node) do |child|
            json = child.to_json
            next unless json.bytesize >= MIN_BYTES

            counts[json] += 1
            counts[json] == 1
          end
        end

        def self.replace(node, repeated, defs, root: false)
          return node unless node.is_a?(Hash)
          return ref(node, repeated, defs) if !root && repeated.include?(node.to_json)

          node.to_h { |key, value| [key, replace_value(key, value, repeated, defs)] }
        end

        def self.replace_value(key, value, repeated, defs)
          if SCHEMA_MAPS.include?(key) && value.is_a?(Hash)
            return value.transform_values do |child|
              replace(child, repeated, defs)
            end
          end
          return value unless SCHEMA_KEYWORDS.include?(key)

          value.is_a?(Array) ? value.map { |child| replace(child, repeated, defs) } : replace(value, repeated, defs)
        end

        def self.ref(node, repeated, defs)
          json = node.to_json
          unless defs.key?(json)
            name = "shared_#{defs.size + 1}"
            defs[json] = [name, nil]
            defs[json] = [name, replace(node, repeated, defs, root: true)]
          end
          { '$ref' => "#/$defs/#{defs[json].first}" }
        end

        def self.each_schema(node, &visit)
          return unless node.is_a?(Hash)

          node.each { |key, value| each_child(key, value) { |child| each_schema(child, &visit) if yield(child) } }
        end

        def self.each_child(key, value, &)
          children =
            if SCHEMA_MAPS.include?(key) && value.is_a?(Hash)
              value.values
            elsif SCHEMA_KEYWORDS.include?(key)
              Array.wrap(value)
            else
              []
            end
          children.grep(Hash).each(&)
        end
      end
    end
  end
end
