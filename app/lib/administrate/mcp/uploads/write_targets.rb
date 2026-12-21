# frozen_string_literal: true

module Administrate
  module MCP
    module Uploads
      # Uploads for `admin_resource_write`: an attachment attribute that the admin form of a resource
      # posts takes an `<attribute>_upload_id` in the attributes of a create or an update. A batch is
      # prepared for one write (`create` or `update`) of one resource and one attribute, after the
      # checks of any write of that resource: writes enabled, the resource writable and routed, the
      # roles of the write tool and the authorization adapter's `create?` or `update?`.
      module WriteTargets
        ACTIONS = %w[create update].freeze
        FORM_ACTIONS = { 'create' => 'new', 'update' => 'edit' }.freeze
        DISABLED_ERROR = 'admin_resource_write is not enabled, so it takes no upload'
        ACTION_ERROR = 'write must be create or update'
        NOT_AN_ATTACHMENT_ERROR = '%<attribute>s is not an attachment attribute that the admin form sets on ' \
                                  '%<write>s of a %<resource>s (%<attributes>s)'
        PARAM_DESCRIPTION = 'An upload_id from uploads_prepare (with write: create or update, as this call), to ' \
                            'set %<attribute>s to that file.'

        class << self
          def key(resource, action)
            "#{resource.name}#write:#{action}"
          end

          def param_name(attribute)
            "#{attribute}_upload_id"
          end

          def attachment_field?(field_spec)
            FieldSerializer.serializer_for(field_spec) == :attachment
          end

          def attachment_attributes(resource)
            resource.dashboard.attribute_types.filter_map do |attribute, field_spec|
              attribute.to_s if attachment_field?(field_spec)
            end
          end

          def form_property(attribute, posted_names)
            return {} unless config.enabled && posted_names.include?(attribute.to_s)

            { param_name(attribute) => { type: 'string', description: format(PARAM_DESCRIPTION, attribute:) } }
          end

          def attributes(resource, form_names)
            return [] unless config.enabled

            attachment_attributes(resource) & form_names
          end

          def prepare!(admin, resource_name, action, attribute)
            action = action.to_s
            resource = writable!(admin, resource_name, action)
            allowed = form_attributes(resource, action)
            unless allowed.include?(attribute.to_s)
              raise InvalidArgumentError, format(NOT_AN_ATTACHMENT_ERROR, attribute:, resource: resource.name,
                                                                          write: action,
                                                                          attributes: allowed.join(', ').presence ||
                                                                                      'none')
            end

            [key(resource, action), config.rules]
          end

          def any?(admin)
            return false unless Administrate::MCP.config.writes.enabled

            routed_attachments.any? { |name, action| available?(admin, name, action) }
          end

          def reset!
            @routed_attachments = nil
          end

          private

          def routed_attachments
            @routed_attachments ||= DashboardRegistry.resource_names.product(ACTIONS).select do |name, action|
              resource = Writes::Resource.new(DashboardRegistry.find(name))
              attachment_attributes(resource).any? && resource.route!(action)
            rescue Administrate::MCP::Error
              false
            end
          end

          def config
            Administrate::MCP.config.uploads
          end

          def writable!(admin, resource_name, action)
            raise InvalidArgumentError, DISABLED_ERROR unless Administrate::MCP.config.writes.enabled
            raise InvalidArgumentError, ACTION_ERROR unless ACTIONS.include?(action)

            resource = Writes::Resource.find!(resource_name)
            resource.route!(action)
            authorize_roles!(admin)
            resource.authorize!(admin, action)
            resource
          end

          def authorize_roles!(admin)
            Administrate::MCP.config.authorization.authorize_roles!(admin, Tools::AdminResourceWrite.required_roles)
          rescue UnauthorizedError => e
            raise ResourceForbiddenError, e.message
          end

          def form_attributes(resource, action)
            names = Writes::FormSchema.attribute_names(resource.dashboard, resource.model_class.new,
                                                       action: FORM_ACTIONS.fetch(action))
            attributes(resource, names)
          end

          def available?(admin, name, action)
            resource = Writes::Resource.find!(name)
            return false if form_attributes(resource, action).empty?

            writable!(admin, name, action)
            true
          rescue Administrate::MCP::Error
            false
          end
        end
      end
    end
  end
end
