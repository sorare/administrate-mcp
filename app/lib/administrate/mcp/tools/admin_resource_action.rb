# frozen_string_literal: true

module Administrate
  module MCP
    module Tools
      # Runs a custom admin action a dashboard declares with `mcp_action`, in two calls: a preview
      # without `preview_token`, then the run with the token of that preview. Without `action` it
      # lists the actions a resource offers. One tool serves every declared action; an action no
      # dashboard declares is never run. See Administrate::MCP::Actions.
      class AdminResourceAction < BaseTool
        tool_name 'admin_resource_action'

        RECORD_DEPENDENT_REASON = 'Depends on the record: preview it with an id to check.'
        description [
          'Run a custom admin action (a button, an upload or a batch action of the admin) on a record or on a',
          'resource, in two calls. Call it without action to list the actions the resource offers, with their',
          'parameters and whether your roles allow them. Before running one, make sure you understand the intent:',
          'restate what will run, on which record and with which parameters, and ask clarifying questions whenever',
          'any of them is ambiguous. First call it with action and without preview_token: nothing runs, and it',
          'answers what the action does, the record, whether it can be undone and a preview_token. Show that to',
          'the person, then ask for an explicit yes. Only after that yes, given after this exact preview, call it',
          'again with the exact same arguments and that preview_token to run it. A token runs once, and any',
          'change to the arguments needs a new preview and a new yes.'
        ].join(' ')
        annotations read_only_hint: false, destructive_hint: true, open_world_hint: true
        requires_scope :write
        tool_view 'Administrate::MCP::ToolViews::ResourceView'

        input_schema(
          properties: {
            resource: { type: 'string', description: 'The resource as admin_resource_list_resources names it.' },
            action: {
              type: 'string',
              description: 'The action, as the list of this tool names it. Omit it to list the actions.'
            },
            id: { type: 'string', description: 'The id or slug of the record, for an action on one record.' },
            params: { type: 'object', description: 'The parameters of the action, as the list describes them.' },
            preview_token: {
              type: 'string',
              description: 'Omit it to preview. To run, the preview_token of the preview of these exact arguments.'
            }
          },
          required: %w[resource],
          additionalProperties: false
        )

        class << self
          def execute(admin:, resource:, action: nil, id: nil, params: nil, preview_token: nil)
            entry = Actions.entry!(resource)
            record = Actions.find_record!(entry, id, admin:) if id.present?
            return json_response(listing(admin, entry, record), structured: true) if action.blank?

            result = Actions::Invocation.new(action: Actions.find!(entry, action), admin:, params: params || {},
                                             record:, preview_token:).call
            return error_response(result.error, data: result.data) if result.error

            json_response(result.data, structured: true)
          end

          private

          def audited_arguments(args)
            action = audited_action(args)
            return args unless action && args[:params].is_a?(Hash)

            args.merge(params: args[:params].to_h do |key, value|
              [key, action.file_param?(key) ? file_summary(value) : value]
            end)
          end

          def audited_action(args)
            Actions.find!(Actions.entry!(args[:resource]), args[:action]) if args[:action].present?
          rescue Administrate::MCP::Error
            nil
          end

          def file_summary(value)
            return value.map { |item| file_summary(item) } if value.is_a?(Array)
            return { 'characters' => value.to_s.size } unless value.is_a?(Hash)

            file = value.stringify_keys
            { 'filename' => file['filename'], 'characters' => (file['content'] || file['base64']).to_s.size }
          end

          def listing(admin, entry, record)
            actions = Actions.all(entry).select(&:callable?).select { |action| record.nil? || action.member? }
            {
              resource: entry.model_class.name.underscore,
              actions: actions.map { |action| action.summary(**allowance(admin, action, record)) }
            }
          end

          def allowance(admin, action, record)
            target = action.member? ? record : nil
            allowed = action.allowed_for(admin, target)
            return { allowed: } unless allowed.nil?

            reason = Actions::Invocation.refusal(action, action.authorization_target(target), undecided: true)
            { allowed: false, allowed_reason: reason }
          rescue Administrate::MCP::Error
            raise
          rescue StandardError
            { allowed: nil, allowed_reason: RECORD_DEPENDENT_REASON }
          end
        end
      end
    end
  end
end
