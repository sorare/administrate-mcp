# frozen_string_literal: true

module Administrate
  module MCP
    module Tools
      # Hands out presigned upload URLs for one attachment attribute of one action, so a client can
      # upload a file and then pass its upload_id to that action. Published only when uploads are
      # enabled and the caller has an action that accepts uploads.
      class UploadsPrepare < BaseTool
        tool_name 'uploads_prepare'
        requires_scope :write
        description 'Prepare file uploads for an action that accepts them. Pass the `resource` and the `action` ' \
                    'as admin_resource_action lists them, the `attribute` the files are for (the action takes ' \
                    'the param `<attribute>_upload_id`), and `files` as an ' \
                    'object of filename to size in bytes. Each file gets an `upload_id`, a `method`, a `url` and ' \
                    'either `fields` or `headers`. For `POST`, send a multipart form to `url` with every entry of ' \
                    '`fields` followed by the file as `file`, for example ' \
                    '`curl -F key=... -F policy=... (one -F per field) -F file=@logo.png "<url>"`. For `PUT`, ' \
                    'send the file as the body with every header in `headers`. Then pass the `upload_id` as ' \
                    'the param `<attribute>_upload_id` of that action. URLs expire after 15 minutes by default ' \
                    'and upload ids after an hour.'
        annotations(read_only_hint: false, destructive_hint: false, open_world_hint: true)

        input_schema(
          properties: {
            resource: { type: 'string', description: 'The resource of the action, for example widget.' },
            action: { type: 'string', description: 'The action the files are for, for example create_draft.' },
            attribute: { type: 'string', description: 'The attachment attribute, for example picture.' },
            files: {
              type: 'object',
              description: 'Filename to size in bytes, for example {"logo.png": 48213}.',
              additionalProperties: { type: 'integer' }
            }
          },
          required: %w[resource action attribute files],
          additionalProperties: false
        )

        def self.execute(admin:, resource:, action:, attribute:, files:)
          json_response(Administrate::MCP::Uploads.prepare(admin:, resource:, action:, attribute:, files:))
        end
      end
    end
  end
end
