# frozen_string_literal: true

module Administrate
  module MCP
    module Writes
      # Rewrites the enums of a JSON schema. An enum with more than `max` values becomes a string with
      # `note` in its description, since listing every value can weigh more than the rest of the schema.
      # A kept enum with JSON Editor `enum_titles` becomes a oneOf of consts with their titles, so the
      # titles survive a host stripping editor-only options.
      module JsonSchemaEnums
        class << self
          def rewrite(node, max:, note:)
            case node
            when Hash then rewrite_node(node, max, note).to_h { |key, value| [key, rewrite(value, max:, note:)] }
            when Array then node.map { |child| rewrite(child, max:, note:) }
            else node
            end
          end

          private

          def rewrite_node(node, max, note)
            enum_key = key(node, 'enum')
            return node unless enum_key && node[enum_key].is_a?(Array)
            return capped(node, enum_key, note) if max && node[enum_key].size > max

            titled(node, enum_key)
          end

          def capped(node, enum_key, note)
            text = format(note, count: node[enum_key].size)
            description_key = key(node, 'description') || same_kind(enum_key, 'description')
            type_key = key(node, 'type') || same_kind(enum_key, 'type')
            without_titles(node).except(enum_key).merge(
              type_key => node[type_key] || 'string',
              description_key => [node[description_key], text].compact.join(' ')
            )
          end

          def titled(node, enum_key)
            titles = enum_titles(node)
            return node unless titles.is_a?(Array) && titles.size == node[enum_key].size && !key(node, 'oneOf')

            one_of = node[enum_key].zip(titles).map { |value, title| { 'const' => value, 'title' => title } }
            without_titles(node).except(enum_key).merge(same_kind(enum_key, 'oneOf') => one_of)
          end

          def enum_titles(node)
            options = node[key(node, 'options')]
            options[key(options, 'enum_titles')] if options.is_a?(Hash) && key(options, 'enum_titles')
          end

          def without_titles(node)
            options_key = key(node, 'options')
            options = node[options_key]
            return node unless options.is_a?(Hash) && key(options, 'enum_titles')

            options = options.except(key(options, 'enum_titles'))
            options.empty? ? node.except(options_key) : node.merge(options_key => options)
          end

          def key(node, name)
            [name, name.to_sym].find { |candidate| node.key?(candidate) }
          end

          def same_kind(reference, name)
            reference.is_a?(Symbol) ? name.to_sym : name
          end
        end
      end
    end
  end
end
