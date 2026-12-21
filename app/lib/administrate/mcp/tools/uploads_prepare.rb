# frozen_string_literal: true

module Administrate
  module MCP
    module Tools
      # Hands out presigned upload URLs for one attachment attribute of one action or one write, so a
      # client can upload a file and then pass its upload_id to that action or write. Published only
      # when uploads are enabled and the caller has an action that accepts uploads or can write a
      # resource whose form sets an attachment.
      class UploadsPrepare < BaseTool
        tool_name 'uploads_prepare'
        requires_scope :write
        description 'Prepare file uploads for an action that accepts them, or for an attachment attribute of ' \
                    'admin_resource_write. Pass the `resource`, then either the `action` as admin_resource_action ' \
                    'lists it or `write` (`create` or `update`, the write the files are for), the `attribute` the ' \
                    'files are for (the action or the write takes `<attribute>_upload_id`), and `files` as an ' \
                    'object of filename to size in bytes. Each file gets an `upload_id`, a `method`, a `url` and ' \
                    'either `fields` or `headers`. For `POST`, send a multipart form to `url` with every entry of ' \
                    '`fields` followed by the file as `file`, for example ' \
                    '`curl -F key=... -F policy=... (one -F per field) -F file=@logo.png "<url>"`. For `PUT`, ' \
                    'send the file as the body with every header in `headers`. Then pass the `upload_id` as ' \
                    '`<attribute>_upload_id` in the params of that action, or in the attributes of that write. ' \
                    'URLs expire after 15 minutes by default and upload ids after an hour.'
        annotations(read_only_hint: false, destructive_hint: false, open_world_hint: true)

        input_schema(
          properties: {
            resource: { type: 'string', description: 'The resource of the action, for example widget.' },
            action: { type: 'string', description: 'The action the files are for, for example create_draft.' },
            write: {
              type: 'string',
              enum: %w[create update],
              description: 'Instead of action: the admin_resource_write the files are for, a create or an update.'
            },
            attribute: { type: 'string', description: 'The attachment attribute, for example picture.' },
            files: {
              type: 'object',
              description: 'Filename to size in bytes, for example {"logo.png": 48213}.',
              additionalProperties: { type: 'integer' }
            }
          },
          required: %w[resource attribute files],
          additionalProperties: false
        )

        def self.execute(admin:, resource:, attribute:, files:, action: nil, write: nil)
          json_response(Administrate::MCP::Uploads.prepare(admin:, resource:, attribute:, files:, action:, write:))
        end
      end
    end
  end
end
