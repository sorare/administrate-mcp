# frozen_string_literal: true

require 'administrate/mcp/errors'
require 'administrate/mcp/version'
require 'administrate/mcp/authorization/base'
require 'administrate/mcp/authorization/permissive'
require 'administrate/mcp/authorization/pundit'
require 'administrate/mcp/uploads_configuration'
require 'administrate/mcp/actions_configuration'
require 'administrate/mcp/writes_configuration'

module Administrate
  module MCP
    # Everything a host application supplies to the engine. Every entry has a default that works
    # without the host, except the origins and `current_admin`, which the OAuth flow needs.
    class Configuration
      SKIPPED_FIELD_CLASSES = ['Administrate::Field::Password'].freeze

      HAS_MANY_FIELD_CLASSES = ['Administrate::Field::HasMany'].freeze

      FIELD_SERIALIZERS = {
        'Administrate::Field::HasMany' => :has_many,
        'Administrate::Field::Polymorphic' => :polymorphic,
        'Administrate::Field::BelongsTo' => :belongs_to,
        'Administrate::Field::HasOne' => :belongs_to,
        'Administrate::Field::DateTime' => :datetime,
        'Administrate::Field::Date' => :datetime,
        'Administrate::Field::Time' => :datetime,
        'Administrate::Field::Enum' => :enum,
        'Administrate::Field::Select' => :enum,
        'Administrate::Field::Shrine' => :attachment,
        'Administrate::Field::String' => :scalar,
        'Administrate::Field::Text' => :scalar,
        'Administrate::Field::Email' => :scalar,
        'Administrate::Field::Url' => :scalar,
        'Administrate::Field::Number' => :scalar,
        'Administrate::Field::Boolean' => :scalar
      }.freeze

      attr_accessor :server_name,
                    :server_version,
                    :instructions,
                    :issuer,
                    :admin_origin,
                    :current_admin,
                    :admin_active,
                    :write_access_allowed,
                    :identity_fallback,
                    :oauth,
                    :sign_in,
                    :admin_class_name,
                    :admin_foreign_key,
                    :authorization,
                    :default_required_roles,
                    :tool_paths,
                    :skill_visible,
                    :dashboard_paths,
                    :instrument,
                    :on_tool_call,
                    :on_feedback,
                    :on_error,
                    :allow_localhost_redirects,
                    :default_client_name,
                    :persist_feedback,
                    :feedback_tool,
                    :sidekiq_stats_provider,
                    :action_data_max_bytes,
                    :tool_views,
                    :tool_view_csp,
                    :admin_route_namespace,
                    :admin_url_options,
                    :skipped_field_classes,
                    :has_many_field_classes,
                    :field_serializers

      attr_writer :admin_foreign_key_type

      attr_reader :api_key_token_prefix, :uploads, :actions, :writes, :skill_paths

      def initialize
        assign_identity
        assign_hooks
        assign_fields
      end

      def assign_identity
        @server_name = 'administrate_mcp'
        @server_version = VERSION
        @instructions = nil
        @issuer = nil
        @admin_origin = nil
        @current_admin = ->(_controller) {}
        @admin_active = ->(_admin) { true }
        @write_access_allowed = ->(_admin) { true }
        @identity_fallback = ->(_request) {}
        @oauth = true
        @sign_in = nil
        @admin_class_name = 'Administrator'
        @admin_foreign_key = :admin_id
        @admin_foreign_key_type = nil
        @authorization = default_authorization
        @default_required_roles = []
        @tool_paths = []
        @skill_paths = []
        @skill_visible = ->(_skill, _server_context) { true }
        @dashboard_paths = nil
      end

      def assign_hooks
        @instrument = ->(tool_name:, admin:, &block) { block.call } # rubocop:disable Lint/UnusedBlockArgument
        @on_tool_call = ->(tool_name:, admin:, arguments:, scopes:) {}
        @on_feedback = ->(report) {}
        @on_error = ->(exception) {}
        @allow_localhost_redirects = true
        @api_key_token_prefix = 'amcp_'
        @default_client_name = 'MCP Client'
        @persist_feedback = false
        @feedback_tool = true
        @sidekiq_stats_provider = nil
        @action_data_max_bytes = 32_768
        @uploads = UploadsConfiguration.new
        @actions = ActionsConfiguration.new
        @tool_views = false
        @tool_view_csp = {}
      end

      def assign_fields
        @writes = WritesConfiguration.new
        @admin_route_namespace = :admin
        @admin_url_options = {}
        @skipped_field_classes = SKIPPED_FIELD_CLASSES.dup
        @has_many_field_classes = HAS_MANY_FIELD_CLASSES.dup
        @field_serializers = FIELD_SERIALIZERS.dup
      end

      # The migrations give the admin column the type of the primary key it points at.
      def admin_foreign_key_type
        return @admin_foreign_key_type if @admin_foreign_key_type

        admin_class = admin_class_name.constantize
        admin_class.columns_hash.fetch(admin_class.primary_key).sql_type
      end

      # The prefix is what tells a bearer token apart from an OAuth token, so a blank one would send
      # every OAuth token down the API key path.
      def api_key_token_prefix=(prefix)
        raise ArgumentError, 'api_key_token_prefix cannot be blank' if prefix.blank?

        @api_key_token_prefix = prefix.to_s
      end

      def skill_paths=(paths)
        @skill_paths = Array(paths)
        @skills = nil
      end

      def skills
        @skills ||= skill_paths.flat_map { |path| ::MCP::Skill.from_directory(path.to_s) }
      end

      def register_field(class_name, as: nil, &serializer)
        @field_serializers = @field_serializers.merge(class_name.to_s => as || serializer)
        self
      end

      def skip_field(*class_names)
        @skipped_field_classes |= class_names.map(&:to_s)
        self
      end

      def register_has_many_field(*class_names)
        @has_many_field_classes |= class_names.map(&:to_s)
        self
      end

      def issuer_for(request = nil)
        resolve_origin(@issuer, request)
      end

      def admin_origin_for(request = nil)
        resolve_origin(@admin_origin, request)
      end

      def dashboard_directories
        Array(@dashboard_paths.presence || Rails.root.join('app/dashboards')).map(&:to_s)
      end

      private

      def resolve_origin(origin, request)
        return origin.arity.zero? ? origin.call : origin.call(request) if origin.respond_to?(:call)

        origin.to_s
      end

      def default_authorization
        defined?(::Pundit) ? Authorization::Pundit.new : Authorization::Permissive.new
      end
    end
  end
end
