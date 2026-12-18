# frozen_string_literal: true

module Administrate
  module MCP
    module Actions
      # What one `mcp_action` declares on a dashboard: a description, the parameters, whether another
      # action undoes it, and either a `run` block or nothing, in which case the action is routed
      # through the admin controller action of the same name.
      #
      #   mcp_action :refund, reversible: false do
      #     description 'Refund the order to the card it was paid with.'
      #     param :reason, :string, description: 'Why the order is refunded.', enum: %w[damaged late]
      #     param :note, :string, optional: true
      #     param :coupon, :string, nullable: true
      #   end
      class Declaration
        PARAM_TYPES = %w[string integer number boolean array object file].freeze

        TARGETS = %i[member collection].freeze

        RESERVED_PARAMS = %w[admin id].freeze

        attr_reader :name, :params, :reversible, :uploads, :excluded_envs, :controller, :runner

        SCHEMA_KEYS_FROM_OPTIONS = %i[type description enum].freeze

        def initialize(name, reversible:, description: nil, on: nil, predicate: nil, pundit: nil, uploads: false,
                       excluded_envs: [], controller: nil, &block)
          @name = name.to_s
          @reversible = reversible
          @description = description
          @on = on&.to_sym
          @predicate = (predicate || pundit)&.to_sym
          @uploads = Uploads::Declarations.normalize(uploads, action_name: @name)
          @excluded_envs = Array(excluded_envs).map(&:to_s)
          @controller = controller&.to_s
          @params = {}
          Builder.new(self).instance_eval(&block) if block
          validate!
        end

        def description(text = nil)
          return @description if text.nil?

          @description = text.to_s.strip
        end

        def add_param(name, type, description: nil, optional: false, nullable: false, enum: nil, items: nil,
                      filename: nil, schema: nil)
          key = name.to_s
          raise ArgumentError, "#{@name}: param #{key} is declared twice" if @params.key?(key)
          raise ArgumentError, "#{@name}: reserved param name #{key}" if RESERVED_PARAMS.include?(key)

          @params[key] = {
            type: param_type!(key, type), description:, required: !optional, nullable: nullable!(key, type, nullable),
            enum: enum&.map(&:to_s), items: items && item_spec!(key, items), filename:,
            schema: schema && extra_schema!(key, schema, items)
          }.compact
        end

        def run=(block)
          raise ArgumentError, "#{@name}: run is declared twice" if @runner

          @runner = block
        end

        def routed?
          @runner.nil?
        end

        def on
          @on || :member
        end

        def predicate
          @predicate || :"#{@name}?"
        end

        def predicate_declared?
          !@predicate.nil?
        end

        private

        def validate!
          raise ArgumentError, "#{@name}: a description is required" if @description.blank?
          raise ArgumentError, "#{@name}: reversible: must be true or false" unless [true, false].include?(@reversible)
          raise ArgumentError, "#{@name}: on: must be :member or :collection" if @on && TARGETS.exclude?(@on)

          validate_routed! if routed?
        end

        def validate_routed!
          raise ArgumentError, "#{@name}: on: is read from the routes of an action without run" if @on
          raise ArgumentError, "#{@name}: uploads: needs a run block; declare a file param instead" if @uploads.present?
        end

        def extra_schema!(key, schema, items)
          raise ArgumentError, "#{@name}: schema: of param #{key} must be a Hash" unless schema.is_a?(Hash)

          schema = schema.deep_symbolize_keys
          taken = SCHEMA_KEYS_FROM_OPTIONS & schema.keys
          taken << :items if items && schema.key?(:items)
          return schema if taken.empty?

          raise ArgumentError, "#{@name}: schema: of param #{key} redefines #{taken.join(', ')}, which param declares"
        end

        def param_type!(key, type)
          type = type.to_s
          return type if PARAM_TYPES.include?(type)

          raise ArgumentError, "#{@name}: param #{key} has unknown type #{type} (#{PARAM_TYPES.join(', ')})"
        end

        def nullable!(key, type, nullable)
          raise ArgumentError, "#{@name}: nullable: of param #{key} must be true or false" unless
            [true, false].include?(nullable)
          raise ArgumentError, "#{@name}: param #{key} is a file, which cannot be null" if
            nullable && type.to_s == 'file'

          true if nullable
        end

        def item_spec!(key, items)
          spec = items.is_a?(Hash) ? items.symbolize_keys : { type: items }
          spec.merge(type: param_type!("#{key} items", spec[:type]), enum: spec[:enum]&.map(&:to_s)).compact
        end

        # The block of `mcp_action` runs in a Builder, so that only the declaration words are in reach.
        class Builder
          delegate :description, to: :@declaration

          def initialize(declaration)
            @declaration = declaration
          end

          def param(name, type, **)
            @declaration.add_param(name, type, **)
          end

          def run(&block)
            raise ArgumentError, "#{@declaration.name}: run needs a block" unless block

            @declaration.run = block
          end
        end
      end
    end
  end
end
