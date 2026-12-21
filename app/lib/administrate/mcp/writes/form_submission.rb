# frozen_string_literal: true

module Administrate
  module MCP
    module Writes
      # Submits attributes to the admin controller of a resource as its new or edit form would, for an
      # admin, in the process: the controller reads them with its own `resource_params`, authorizes
      # with its own policy and saves along its own `create` or `update`, with every before_action of
      # an admin request.
      #
      # `preview` stops short of saving: it builds the record the action would save, authorizes it and
      # validates it, while writes to the database are refused, in a transaction it rolls back. The ids
      # of a collection association are not assigned to an existing record, since that writes its join
      # rows: they are only read back. Its request carries `request.env['administrate_mcp.preview']`.
      # `submit` runs the action itself. Neither renders a view: the response tells how it went. A
      # redirect saved, unless the record holds errors or the admin flashes an alert while sending
      # elsewhere than a record; a 4xx response, or a record with errors, saved nothing; any other
      # response may have saved. Both refuse a record that is, or would become, one of a rejected model.
      class FormSubmission
        Outcome = Struct.new(:record, :status, :errors, :warnings, :changes, :unknown_attributes, :unsaved,
                             :association_ids, :alerts, keyword_init: true)
        MISSING_PARAMETER_ERROR = 'The admin form always sends %<param>s: give it too'
        POLYMORPHIC_CLASS_ERROR = '%<name>s takes the GlobalID of a record of one of %<classes>s'
        CONSTRAINTS_ERROR = 'The route of this %<action>s does not accept the request the engine built: one of its ' \
                            'constraints refuses it, so nothing was written. Check config.actions.host and ' \
                            'config.actions.sign_in'
        INVALID_OPTION_ERROR = '%<name>s must be one of %<options>s'
        PREVIEW_WRITE_ERROR = 'The admin %<action>s of this resource writes to the database before it saves, in a ' \
                              'before_action, an attribute setter or a validation, so it cannot be previewed. ' \
                              'Nothing was written'
        FORBIDDEN_STATUSES = [401, 403].freeze

        # Prepended to the controller of one submission only.
        module Overrides
          attr_reader :mcp_authorized_record

          def authorize_resource(resource)
            super
            @mcp_authorized_record = resource
          end

          def render(*args)
            options = args.last.is_a?(Hash) ? args.last : {}
            head(options[:status] || :ok)
          end

          private

          def verified_request?
            true
          end

          def resource_params
            @mcp_resource_params ||= super # rubocop:disable Naming/MemoizedInstanceVariableName
          end
        end

        # Replaces the action of a preview controller by one that builds the record without saving it.
        module PreviewOverrides
          attr_reader :mcp_preview

          def create
            mcp_preview_of(new_resource(resource_params))
          end

          def update
            record = requested_resource
            params = resource_params
            association_ids = mcp_association_ids(record.class, params)
            record.assign_attributes(params.except(*association_ids.keys))
            mcp_preview_of(record, association_ids)
          end

          private

          def mcp_preview_of(record, association_ids = {})
            authorize_resource(record)
            @mcp_preview = { record:, valid: record.valid?, permitted: resource_params.keys.map(&:to_s),
                             association_ids: }
            head :no_content
          end

          def mcp_association_ids(model_class, params)
            names = model_class.reflect_on_all_associations.select(&:collection?).map do |association|
              "#{association.name.to_s.singularize}_ids"
            end
            params.to_h.slice(*names).transform_values { |ids| Array.wrap(ids).compact_blank.map(&:to_s).sort }
          end
        end

        # Refuses a record of a rejected model before the action saves it.
        module SubmitOverrides
          attr_accessor :mcp_resource

          def authorize_resource(resource)
            super
            mcp_resource.refuse_rejected_record!(resource) if resource.is_a?(ActiveRecord::Base)
          end

          private

          def resource_params
            super.tap { |params| mcp_resource.refuse_rejected_type!(params) }
          end
        end

        def initialize(resource:, admin:, attributes:, record: nil)
          @resource = resource
          @admin = admin
          @attributes = attributes.to_h.deep_stringify_keys
          @record = record
        end

        def preview
          controller = build_controller(PreviewOverrides)
          outcome = nil
          ActiveRecord::Base.while_preventing_writes do
            @resource.model_class.transaction(requires_new: true) do
              dispatch(controller, preview: true)
              outcome = preview_outcome(controller)
              raise ActiveRecord::Rollback
            end
          end
          outcome
        rescue ActiveRecord::ReadOnlyError
          Outcome.new(errors: [format(PREVIEW_WRITE_ERROR, action:)], unsaved: true)
        rescue ActionController::ParameterMissing => e
          Outcome.new(errors: [format(MISSING_PARAMETER_ERROR, param: e.param)], unsaved: true)
        rescue ArgumentError
          errors = invalid_option_errors
          raise if errors.empty?

          Outcome.new(errors:, unsaved: true)
        end

        def submit
          controller = build_controller(SubmitOverrides)
          controller.mcp_resource = @resource
          dispatch(controller)
          return failed_outcome(controller) unless saved?(controller)

          record = written_record(controller)
          Outcome.new(record:, status: controller.response.status, errors: [],
                      warnings: written_warnings(controller, record), alerts: alerts(controller))
        end

        private

        def action
          @record ? 'update' : 'create'
        end

        def route
          @route ||= @resource.route!(action)
        end

        def build_controller(*overrides)
          route.controller_class.new.tap do |controller|
            controller.singleton_class.prepend(Overrides, *overrides)
          end
        end

        def dispatch(controller, preview: false)
          request = ActionDispatch::Request.new(request_env(preview))
          raise InvalidArgumentError, format(CONSTRAINTS_ERROR, action:) unless route.accepts?(request)

          controller.dispatch(route.action, request, controller.class.make_response!(request))
          raise ResourceForbiddenError, forbidden_message if FORBIDDEN_STATUSES.include?(controller.response.status)
        rescue Administrate::NotAuthorizedError
          raise ResourceForbiddenError, forbidden_message
        end

        def invalid_option_errors
          @resource.model_class.defined_enums.slice(*@attributes.keys).filter_map do |name, options|
            value = @attributes[name]
            next if value.blank? || options.key?(value) || options.value?(value)

            format(INVALID_OPTION_ERROR, name:, options: options.keys.join(', '))
          end
        end

        def forbidden_message
          "Your admin roles do not let you #{action} this #{@resource.name}"
        end

        def request_env(preview)
          AdminRequest.env(
            admin: @admin,
            path: route.path(@record&.id),
            method: route.verb,
            path_parameters: { controller: route.controller_path, action: route.action, id: @record&.id&.to_s }.compact,
            form: { param_key => form_attributes },
            extra: preview ? { WritesConfiguration::PREVIEW_ENV_KEY => true } : {}
          )
        end

        def preview_outcome(controller)
          preview = controller.mcp_preview
          unless preview
            errors = alerts(controller).presence || [failure_message(controller)]
            return Outcome.new(status: controller.response.status, errors:)
          end

          record = preview[:record]
          @resource.refuse_rejected_record!(record)
          Outcome.new(
            record:,
            status: controller.response.status,
            errors: preview[:valid] ? [] : record.errors.full_messages,
            changes: record.changes,
            unknown_attributes: @attributes.keys - preview[:permitted],
            association_ids: preview[:association_ids]
          )
        end

        def saved?(controller)
          return false unless controller.response.redirect? && unsaved_errors(controller).blank?

          alerts(controller).empty? || shown_id(controller.response.location).present?
        end

        def failed_outcome(controller)
          Outcome.new(
            status: controller.response.status,
            errors: [*unsaved_errors(controller),
                     *flash_messages(controller)].presence || [failure_message(controller)],
            unsaved: unsaved_errors(controller).present? || controller.response.client_error?
          )
        end

        def written_record(controller)
          return @record.reload if @record

          shown_record(controller.response.location) || created_instance(controller)
        end

        def written_warnings(controller, record)
          return alerts(controller) if record && shown_id(controller.response.location)

          flash_messages(controller)
        end

        def shown_id(location)
          recognized = Rails.application.routes.recognize_path(location, method: :get)
          recognized[:id] if recognized[:action] == 'show'
        rescue ActionController::RoutingError
          nil
        end

        def shown_record(location)
          id = shown_id(location)
          return unless id

          model_class = @resource.model_class
          model_class.find_by(id:) || (model_class.friendly.find(id) if model_class.respond_to?(:friendly))
        rescue ActiveRecord::RecordNotFound
          nil
        end

        def created_instance(controller)
          record = controller.mcp_authorized_record
          record if record.is_a?(ActiveRecord::Base) && record.persisted?
        end

        def unsaved_errors(controller)
          unsaved = @record ? controller.send(:requested_resource) : controller.mcp_authorized_record
          unsaved.errors.full_messages if unsaved.is_a?(ActiveRecord::Base)
        end

        def flash_messages(controller)
          [*alerts(controller), *(controller.flash[:notice] if controller.response.redirect?)].map(&:to_s)
        end

        def alerts(controller)
          [*controller.flash[:alert], *controller.flash[:error]].map(&:to_s)
        end

        def failure_message(controller)
          "The admin answered #{controller.response.status} to this #{action}"
        end

        def param_key
          @resource.model_class.model_name.param_key
        end

        def form_attributes
          @attributes.to_h do |name, value|
            field_class = field_class(name)
            check_polymorphic!(name, value) if polymorphic?(field_class)
            [name, form_value(field_class, value)]
          end
        end

        def form_value(field_class, value)
          settings = Administrate::MCP.config.writes.field_settings(field_class)
          return settings.form_value.call(value) if settings&.form_value
          return value.to_json if value.is_a?(Hash) && FieldSerializer.serializer_for(field_class) == :attachment
          return value unless polymorphic?(field_class) && value.is_a?(String)

          { 'type' => Administrate::Field::Polymorphic.to_s, 'value' => value }
        end

        def polymorphic?(field_class)
          field_class.is_a?(Class) && field_class <= Administrate::Field::Polymorphic
        end

        def check_polymorphic!(name, value)
          classes = @resource.dashboard_class::ATTRIBUTE_TYPES[name.to_sym].try(:options).to_h[:classes]
          return if classes.blank? || value.blank?

          model_name = GlobalID.parse(value)&.model_name
          return if Array(classes).map(&:to_s).include?(model_name)

          raise InvalidArgumentError, format(POLYMORPHIC_CLASS_ERROR, name:, classes: Array(classes).join(', '))
        end

        def field_class(name)
          field = @resource.dashboard_class::ATTRIBUTE_TYPES[name.to_sym]
          field && FieldSerializer.resolve_field_class(field)
        end
      end
    end
  end
end
