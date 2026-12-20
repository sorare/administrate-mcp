# frozen_string_literal: true

module Administrate
  module MCP
    # Settings for `admin_resource_write`, the tool that creates and updates records through their
    # Administrate form. `enabled` publishes it to callers with the `write` scope (off by default);
    # `rejected_models` names the models it never writes, whatever the admin's roles (the admin class
    # and the engine's API keys always are); `time_zones` labels the zones a time is shown in;
    # `live_flags` and `draft_states` tell a record that can wait in a draft state, which a create
    # must leave it in. `register_field` says how a host field class posts a value and describes it.
    class WritesConfiguration
      FieldSettings = Struct.new(:form_value, :schema, keyword_init: true)

      LIVE_FLAGS = %w[active enabled published live].freeze
      DRAFT_STATES = %w[draft unpublished inactive pending created].freeze
      ALWAYS_REJECTED = ['Administrate::MCP::ApiKey'].freeze
      PREVIEW_ENV_KEY = 'administrate_mcp.preview'

      attr_accessor :enabled, :rejected_models, :time_zones, :live_flags, :draft_states
      attr_reader :fields

      def initialize
        @enabled = false
        @rejected_models = []
        @time_zones = { 'utc' => 'UTC' }
        @live_flags = LIVE_FLAGS.dup
        @draft_states = DRAFT_STATES.dup
        @fields = {}
      end

      def register_field(class_name, form_value: nil, schema: nil)
        @fields[class_name.to_s] = FieldSettings.new(form_value:, schema:)
      end

      def field_settings(field_class)
        return unless field_class.is_a?(Class)

        field_class.ancestors.each do |ancestor|
          settings = @fields[ancestor.name.to_s]
          return settings if settings
        end
        nil
      end

      def rejected_model_names
        [Administrate::MCP.config.admin_class_name, *ALWAYS_REJECTED, *rejected_models].map(&:to_s).uniq
      end
    end
  end
end
