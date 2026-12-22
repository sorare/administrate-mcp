# frozen_string_literal: true

module Administrate
  module MCP
    # Base class for all MCP tools — provides role gating, auditing, and response helpers.
    class BaseTool < ::MCP::Tool
      UnauthorizedError = Administrate::MCP::UnauthorizedError
      ResourceForbiddenError = Administrate::MCP::ResourceForbiddenError
      InvalidArgumentError = Administrate::MCP::InvalidArgumentError

      RESERVED_ARGUMENTS = %i[admin].freeze
      INTERNAL_ERROR = 'Internal error (id %<error_id>s): the server could not complete this call and reported it. ' \
                       'A call that writes or runs an action may have done part of its work: look the record up ' \
                       'before calling it again.'
      QUERY_CANCELED_ERROR = 'The query took too long and the database cancelled it (id %<error_id>s). Do not retry ' \
                             'the same call: add a filter on an indexed column, narrow the search or ask for fewer ' \
                             'fields.'

      class << self
        def input_schema(value = NOT_SET)
          reject_reserved_properties!(value) if value.is_a?(Hash)
          super
        end

        def requires_roles(*roles)
          @required_roles = roles.flatten
        end

        def required_roles
          @required_roles || Administrate::MCP.config.default_required_roles
        end

        def requires_scope(*scopes)
          @required_scopes = scopes.map(&:to_sym)
        end

        def required_scopes
          @required_scopes || []
        end

        def tool_view(view = nil, visibility: nil)
          if view
            @tool_view = view
            @tool_view_visibility = visibility&.map(&:to_s)
          end
          resolve_tool_view(@tool_view)
        end

        def meta_value
          view = tool_view
          return super unless view && Administrate::MCP.config.tool_views

          ::MCP::Apps.tool_meta(resource_uri: view.uri, visibility: @tool_view_visibility, meta: super)
        end

        def call(server_context:, **args)
          instrument(server_context) { call_with_context(server_context, **args) }
        rescue UnauthorizedError => e
          (server_context[:authorization_errors] ||= []).push(e.message) unless e.is_a?(ResourceForbiddenError)
          error_response(e.message)
        rescue Administrate::MCP::Error => e
          error_response(e.message)
        rescue StandardError => e
          error_response(format(unexpected_error(e), error_id: report_error(e)))
        end

        def report_error(exception)
          error_id = SecureRandom.hex(6)
          hook = Administrate::MCP.config.on_error
          parameters = hook.respond_to?(:parameters) ? hook.parameters : hook.method(:call).parameters
          keyword = parameters.any? { |type, name| name == :error_id || type == :keyrest }
          keyword ? hook.call(exception, error_id:) : hook.call(exception)
          error_id
        rescue StandardError
          error_id
        end

        private

        def unexpected_error(exception)
          read_only = annotations_value&.read_only_hint
          read_only && exception.is_a?(ActiveRecord::QueryCanceled) ? QUERY_CANCELED_ERROR : INTERNAL_ERROR
        end

        def instrument(server_context, &)
          Administrate::MCP.config.instrument.call(tool_name: name_value, admin: server_context[:admin], &)
        end

        def call_with_context(server_context, **args)
          admin = server_context[:admin]
          check_scopes!(server_context)
          check_roles!(admin, **args)
          audit!(admin, args, server_context)
          reject_reserved_arguments!(args)
          execute(**args, admin:, **execute_context(server_context))
        end

        def execute_context(_server_context)
          {}
        end

        def reject_reserved_arguments!(args)
          reserved = args.keys & RESERVED_ARGUMENTS
          return if reserved.empty?

          raise InvalidArgumentError, "Reserved argument(s) cannot be passed: #{reserved.join(', ')}"
        end

        def reject_reserved_properties!(schema)
          properties = (schema[:properties] || schema['properties'] || {}).keys.map(&:to_sym)
          reserved = properties & RESERVED_ARGUMENTS
          raise ArgumentError, "#{name}: reserved input property name(s): #{reserved.join(', ')}" if reserved.any?
        end

        def check_scopes!(server_context)
          return if required_scopes.empty?

          granted = (server_context[:scopes] || []).map(&:to_sym)
          missing = required_scopes - granted
          return if missing.empty?

          raise UnauthorizedError, "Missing required scope(s): #{missing.join(', ')}"
        end

        def check_roles!(admin, **)
          Administrate::MCP.config.authorization.authorize_roles!(admin, required_roles)
        end

        def audit!(admin, args, server_context)
          Administrate::MCP.config.on_tool_call.call(
            tool_name: name_value,
            admin:,
            arguments: audited_arguments(args),
            scopes: server_context[:scopes] || []
          )
        end

        def audited_arguments(args)
          args
        end

        def execute(admin:, **args)
          raise NotImplementedError, "#{name} must implement .execute"
        end

        def text_response(text)
          ::MCP::Tool::Response.new([{ type: 'text', text: }])
        end

        def json_response(data, structured: false, meta: nil)
          structured_content = structured ? { structured_content: data } : {}
          ::MCP::Tool::Response.new([{ type: 'text', text: data.to_json }], **structured_content, meta:)
        end

        def resolve_tool_view(view)
          view.is_a?(String) ? view.constantize : view
        end

        def error_response(message, data: nil)
          content = [{ type: 'text', text: message }]
          return ::MCP::Tool::Response.new(content, error: true) if data.nil?

          structured = { error: message, data: }
          content << { type: 'text', text: structured.to_json }
          ::MCP::Tool::Response.new(content, error: true, structured_content: structured)
        end
      end
    end
  end
end
