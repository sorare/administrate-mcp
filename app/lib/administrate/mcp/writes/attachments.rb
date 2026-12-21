# frozen_string_literal: true

module Administrate
  module MCP
    module Writes
      # The attachment attributes of one `admin_resource_write` call. An attachment the admin form sets
      # takes an `<attribute>_upload_id` from `uploads_prepare` (Uploads::WriteTargets), which
      # `form_attributes` resolves into the checked file (Uploads.resolve) under the attribute's own
      # name, as the form posts it. An attachment attribute given a value of its own is refused: the
      # file must come through the checks of an upload. The attributes and schema a refusal answers name
      # the upload param instead of the attachment, and leave it out while uploads are disabled. A file
      # is shown by its name, size and type.
      class Attachments
        NOT_AN_ATTACHMENT_ERROR = '%<name>s: only an attachment attribute that the admin form sets takes an ' \
                                  'upload_id (%<attributes>s)'
        RAW_VALUE_ERROR = '%<attribute>s takes a file: upload it with uploads_prepare and give its upload_id as ' \
                          '%<param>s'
        UPLOADS_DISABLED_ERROR = '%<attribute>s takes a file, which admin_resource_write cannot set while ' \
                                 'uploads are disabled: set it in the admin'
        SUFFIX = '_upload_id'

        def initialize(resource:, admin:, attributes:, record: nil)
          @resource = resource
          @admin = admin
          @attributes = attributes
          @record = record
        end

        def errors
          @attributes.filter_map do |name, value|
            all_attachments.include?(name) && value.present? ? raw_value_error(name) : upload_param_error(name)
          end
        end

        def given
          @given ||= @attributes.keys.filter_map { |name| upload_param(name) }
        end

        def form_attributes
          @form_attributes ||= @attributes.each_with_object({}) do |(name, value), resolved|
            attribute = upload_param(name)
            next resolved[name] = value unless attribute
            next if value.blank?

            resolved[attribute] = Uploads.resolve(admin: @admin, upload_id: value, attribute:,
                                                  action: Uploads::WriteTargets.key(@resource, action),
                                                  rules: Administrate::MCP.config.uploads.rules)
          end
        end

        def advertised_names(names)
          names.flat_map do |name|
            all_attachments.include?(name) ? Uploads::WriteTargets.form_property(name, names).keys : name
          end
        end

        def advertised_schema(schema)
          properties = schema[:properties].flat_map do |name, property|
            next [[name, property]] unless all_attachments.include?(name)

            Uploads::WriteTargets.form_property(name, [name]).to_a
          end
          schema.merge(properties: properties.to_h)
        end

        def params
          @attributes.keys.select { |name| upload_param(name) }
        end

        def attachment?(name)
          all_attachments.include?(name)
        end

        def values(record)
          given.index_with { |attribute| record && summary(record.public_send(attribute)) }
        end

        def summary(file)
          return unless file

          {
            'filename' => (file.try(:original_filename) || file.try(:filename))&.to_s,
            'size' => file.try(:size) || file.try(:byte_size),
            'mime_type' => file.try(:mime_type) || file.try(:content_type)
          }.compact
        end

        private

        def action
          @record ? 'update' : 'create'
        end

        def upload_param(name)
          attribute = name.delete_suffix(SUFFIX)
          attribute if name.end_with?(SUFFIX) && attachments.include?(attribute)
        end

        def upload_param_error(name)
          return unless name.end_with?(SUFFIX) && upload_param(name).nil? && form_names.exclude?(name)

          format(NOT_AN_ATTACHMENT_ERROR, name:, attributes: attachments.join(', ').presence || 'none')
        end

        def raw_value_error(attribute)
          return format(UPLOADS_DISABLED_ERROR, attribute:) unless Administrate::MCP.config.uploads.enabled

          format(RAW_VALUE_ERROR, attribute:, param: Uploads::WriteTargets.param_name(attribute))
        end

        def attachments
          @attachments ||= Uploads::WriteTargets.attributes(@resource, form_names)
        end

        def all_attachments
          @all_attachments ||= Uploads::WriteTargets.attachment_attributes(@resource)
        end

        def form_names
          @form_names ||= FormSchema.attribute_names(@resource.dashboard, @record || @resource.model_class.new)
        end
      end
    end
  end
end
