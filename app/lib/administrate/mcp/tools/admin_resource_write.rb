# frozen_string_literal: true

module Administrate
  module MCP
    module Tools
      # Creates or updates a record of any admin resource in two calls: a preview without
      # `preview_token`, then the write with the token of that preview. It submits the attributes to
      # the resource's own Administrate form, so the admin decides everything: the fields its form
      # sets, its policy, its validations and what its controller does on create or update. Without
      # `id` it creates a record, with `id` it updates that exact record: it never matches a record on
      # its slug. A record that can wait in a draft state is created in it (Writes::DraftState).
      # Published when `config.writes.enabled` and the caller has the `write` scope. See
      # Administrate::MCP::Writes.
      class AdminResourceWrite < BaseTool
        tool_name 'admin_resource_write'
        description [
          'Create (without id) or update (with id) a record of any admin resource, in two calls, as its admin',
          'form would. Before the first call, make sure you understand the intent: restate what will be created',
          'or changed, on which record and in which environment, and ask clarifying questions whenever the',
          'record, a value or the environment is ambiguous. First call it without preview_token: nothing is',
          'written, and it answers the record the admin would create (read_back) or the changes of an update',
          '(before and after) and a preview_token, or the errors of the admin with attributes (the names its',
          'form sets) and attributes_schema (the schema of those in error; call with attributes {} for all).',
          'Show the full read_back or changes and every warning to the administrator,',
          'then ask for an explicit yes. Only after that yes, given after this exact preview, call it again',
          'with the exact same arguments and that preview_token to write. A token writes once, any change to',
          'the arguments needs a new preview and a new yes, and so does a record that changed in the meantime.',
          'A record that can wait in a draft, inactive or pending state is always created in it: making it live',
          '(publish, activate, enable) is a separate update, with its own preview and its own yes, after the',
          'record has been reviewed. Attributes are named as the admin form posts them: an association is its',
          'foreign key (author_id), a JSON field is given whole. An update gives only the attributes it',
          'changes. Your admin roles apply as in the admin. Start from a live record of the same kind',
          '(admin_resource_show) rather than from scratch.'
        ].join(' ')
        annotations read_only_hint: false, destructive_hint: false, open_world_hint: false
        requires_scope :write

        input_schema(
          properties: {
            resource: {
              type: 'string',
              description: 'The resource as admin_resource_list_resources names it, such as blog/post.'
            },
            id: {
              type: 'string',
              description: 'Omit it to create. To update, the id of the record (admin_resource_show), never its slug.'
            },
            attributes: {
              type: 'object',
              description: 'The attributes the admin form sets (attributes_schema). On update, only those that change.'
            },
            preview_token: {
              type: 'string',
              description: 'Omit it to preview. To write, the preview_token of the preview of these exact arguments.'
            }
          },
          required: %w[resource attributes],
          additionalProperties: false
        )

        class << self
          def execute(admin:, resource:, attributes:, id: nil, preview_token: nil)
            write_resource = Writes::Resource.find!(resource)
            record = write_resource.find_record!(id, admin:) if id.present?
            authorize_write!(admin, write_resource, record)
            result = Writes::Invocation.new(resource: write_resource, admin:, attributes: attributes || {}, record:,
                                            preview_token:).call
            return error_response(result.error, data: result.data) if result.error

            json_response(result.data, structured: true)
          end

          private

          def audited_arguments(args)
            return args unless args[:attributes].is_a?(Hash)

            hidden = Writes::Resource.find!(args[:resource]).hidden_attributes
            args.merge(attributes: args[:attributes].to_h do |name, value|
              [name, hidden.include?(name.to_s) ? Writes::Invocation::FILTERED : value]
            end)
          rescue Administrate::MCP::Error
            args
          end

          def check_roles!(admin, resource: nil, id: nil, **)
            super
            Writes::Resource.find!(resource).route!(id.present? ? 'update' : 'create')
          end

          def authorize_write!(admin, write_resource, record)
            target = record || write_resource.model_class.new
            predicate = record ? :update? : :create?
            authorization = Administrate::MCP.config.authorization
            return unless authorization.defines?(admin, target, predicate)
            return if authorization.authorized?(admin, target, predicate)

            raise ResourceForbiddenError, "Your admin roles do not let you #{predicate.to_s.delete_suffix('?')} " \
                                          "this #{write_resource.name}"
          end
        end
      end
    end
  end
end
