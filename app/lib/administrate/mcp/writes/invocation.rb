# frozen_string_literal: true

module Administrate
  module MCP
    module Writes
      # Runs a call of `admin_resource_write`. Without a preview token it previews: it submits the
      # attributes to the admin form of the resource without saving (FormSubmission#preview) and
      # answers the record the admin would create, or the changes it would make to the record, with a
      # token for those exact arguments and, for an update, that state of the record. With that token
      # it submits them to the admin for real. Every check is the admin's: the fields of its form, its
      # policy, its validations and its controller. ShownValues says what the answers show.
      class Invocation
        NO_ATTRIBUTES_ERROR = 'Give the attributes to write: attributes_schema lists those the admin form sets'
        NO_CHANGE_ERROR = 'These attributes change nothing on the record'
        OUTSIDE_ADMIN_FORM_ERROR = 'The admin form of this record does not set %<names>s, so neither does the MCP: ' \
                                   'attributes_schema lists those it sets'
        DRAFT_STATE_ERROR = 'A %<resource>s can wait in a state before it goes live, and the MCP creates it in that ' \
                            'state only: set %<attributes>s, or leave it out. Making it live is a separate update, ' \
                            'with its own preview and its own yes, once the record has been reviewed'
        CREATE_INSTRUCTION = 'Nothing was created. Show the full read_back to the user, then ask them: "Do I create ' \
                             'this exactly as shown?" Call the tool again with the exact same arguments and this ' \
                             'preview_token only after their explicit yes, given after this preview. Any change to ' \
                             'the arguments needs a new preview and a new yes. A record that can wait in a draft, ' \
                             'inactive or pending state is created in it: making it live is a separate update, ' \
                             'with its own preview and its own yes.'
        UPDATE_INSTRUCTION = 'Nothing was changed. Show every entry of changes (before and after) to the user, then ' \
                             'ask them: "Do I apply these changes exactly as shown?" Call the tool again with the ' \
                             'exact same arguments and this preview_token only after their explicit yes, given ' \
                             'after this preview. Any change to the arguments, or to the record in the meantime, ' \
                             'needs a new preview and a new yes.'
        UNREQUESTED_CHANGES_INSTRUCTION = 'unrequested_changes lists what the admin would also change although ' \
                                          'the call did not set it: show it apart, and say the yes covers it too.'
        GOES_LIVE_INSTRUCTION = 'This update makes the record live: say so in the question, and make sure the user ' \
                                'reviewed the record first.'
        LIVE_DATE_INSTRUCTION = 'This sets the date the record goes live, with no other step: say so, with the ' \
                                'date, in the question, and make sure the user reviewed the whole record first.'
        NOT_READ_BACK_INSTRUCTION = 'not_read_back lists attributes of the call that the record does not show ' \
                                    'after setting them, as they were given: show them apart, and say that ' \
                                    'their effect could not be checked.'
        DATA_INSTRUCTION = Actions::Invocation::DATA_INSTRUCTION
        WRITTEN_INSTRUCTION = 'Show every warning to the user.'
        UNIDENTIFIED_RECORD_INSTRUCTION = 'The admin saved it without showing which record it created: find it ' \
                                          'with admin_resource_list before anything else, and never create it again.'
        PARTIAL_SCHEMA_INSTRUCTION = 'attributes_schema describes only the attributes in error, or those given when ' \
                                     'no error names one; attributes names every attribute the admin form sets. Call ' \
                                     'the tool with attributes: {} to get the schema of all of them.'
        MAYBE_SAVED_ERROR = 'The admin may have saved it anyway, so this preview_token is spent: look the record up ' \
                            'before previewing this write again'
        FILTERED = ShownValues::FILTERED

        Result = Struct.new(:data, :error, keyword_init: true)

        def initialize(resource:, admin:, attributes:, record: nil, preview_token: nil)
          @resource = resource
          @admin = admin
          @attributes = attributes.to_h.deep_stringify_keys
          @record = record
          @preview_token = preview_token
        end

        def call
          return invalid([NO_ATTRIBUTES_ERROR]) if @attributes.empty?

          errors = attachments.errors
          return invalid(errors) if errors.any?

          @preview_token ? write : preview
        end

        private

        def preview
          outcome = submission.preview
          errors = preview_errors(outcome)
          return invalid(errors, outcome.record) if errors.any?

          Result.new(data: preview_data(outcome))
        end

        def preview_errors(outcome)
          unknown = unknown_attributes(outcome)
          return [format(OUTSIDE_ADMIN_FORM_ERROR, names: unknown.join(', '))] if unknown.any?
          return outcome.errors if outcome.errors.any?
          return draft_state_errors(outcome) unless @record

          shown_changes(outcome).empty? && not_read_back(outcome).nil? ? [NO_CHANGE_ERROR] : []
        end

        def unknown_attributes(outcome)
          unknown = outcome.unknown_attributes.to_a
          unknown.empty? ? [] : unknown - shown.renamed(unknown, outcome.record)
        end

        def not_read_back(outcome)
          shown.not_read_back(shown.state(original), outcome.record)
        end

        def original
          @record || @resource.model_class.new
        end

        def draft_state_errors(outcome)
          set_names = outcome.unknown_attributes.to_a.any? ? form_names | outcome.changes.keys : form_names
          live = DraftState.live_attributes(outcome.record).slice(*set_names)
          return [] if live.empty?

          attributes = live.map { |name, value| "#{name} to #{value.to_json}" }.join(' and ')
          [format(DRAFT_STATE_ERROR, resource: @resource.name, attributes:)]
        end

        def preview_data(outcome)
          {
            status: 'preview',
            environment:,
            record: record_summary(@record),
            instruction: instruction(outcome),
            preview_token: PreviewToken.generate(**token_scope, fingerprint:),
            expires_in_minutes: Actions::PreviewToken.ttl / 60,
            **(@record ? split_changes(shown_changes(outcome)) : {}),
            read_back: (shown.read_back(outcome.record) unless @record),
            not_read_back: not_read_back(outcome)
          }.compact
        end

        def shown_changes(outcome)
          shown.preview_changes(outcome, original)
        end

        def split_changes(changes)
          requested = shown.requested_columns
          { changes: changes.slice(*requested), unrequested_changes: changes.except(*requested).presence }
        end

        def form_names
          @form_names ||= FormSchema.attribute_names(@resource.dashboard, original)
        end

        def instruction(outcome)
          [
            (@record ? UPDATE_INSTRUCTION : CREATE_INSTRUCTION),
            DATA_INSTRUCTION,
            (NOT_READ_BACK_INSTRUCTION if not_read_back(outcome)),
            *(update_instructions(outcome) if @record),
            (LIVE_DATE_INSTRUCTION if DraftState.sets_live_date?(outcome.changes))
          ].compact.join(' ')
        end

        def update_instructions(outcome)
          [
            (UNREQUESTED_CHANGES_INSTRUCTION if split_changes(shown_changes(outcome))[:unrequested_changes]),
            (GOES_LIVE_INSTRUCTION if DraftState.goes_live?(@resource.model_class, outcome.changes))
          ]
        end

        def write
          attachments.form_attributes
          error = PreviewToken.claim_error(@preview_token, **token_scope, fingerprint:)
          return Result.new(error:) if error

          submit
        end

        def submit
          before = shown.state(original)
          outcome = submission.submit
          return written(outcome, before) if outcome.errors.empty?
          return invalid([*outcome.errors, MAYBE_SAVED_ERROR], outcome.record) unless outcome.unsaved

          PreviewToken.release(@preview_token)
          invalid(outcome.errors, outcome.record)
        end

        def written(outcome, before)
          record = outcome.record&.reload
          return invalid([*outcome.alerts, MAYBE_SAVED_ERROR], record) if refused_by_alert?(outcome, record, before)

          data = record ? written_data(record, before) : { status: 'created', environment: }
          instruction = [
            (UNIDENTIFIED_RECORD_INSTRUCTION unless record),
            (NOT_READ_BACK_INSTRUCTION if data[:not_read_back]),
            (WRITTEN_INSTRUCTION if outcome.warnings.present?)
          ].compact.join(' ')
          Result.new(data: data.merge(warnings: outcome.warnings.presence, instruction: instruction.presence).compact)
        end

        def refused_by_alert?(outcome, record, before)
          @record && record && outcome.alerts.present? && !shown.changed?(before, record)
        end

        def written_data(record, before)
          {
            status: @record ? 'updated' : 'created',
            environment:,
            id: record.id,
            record: record_summary(record),
            admin_url: FieldSerializer.admin_url_for(record),
            **(@record ? split_changes(shown.changes(before, record)) : {}),
            read_back: (shown.read_back(record) unless @record),
            not_read_back: shown.not_read_back(before, record)
          }.compact
        end

        def environment
          Administrate::MCP.config.actions.environment_name
        end

        def record_summary(record)
          return unless record

          name = @resource.dashboard.display_resource(record).to_s
          { id: record.id, name: name.truncate(Actions::Invocation::NAME_LENGTH) }
        end

        def submission
          FormSubmission.new(resource: @resource, admin: @admin, attributes: attachments.form_attributes,
                             record: @record)
        end

        def shown
          @shown ||= ShownValues.new(resource: @resource, admin: @admin, attributes: @attributes, form_names:,
                                     attachments:)
        end

        def attachments
          @attachments ||= Attachments.new(resource: @resource, admin: @admin, attributes: @attributes, record: @record)
        end

        def token_scope
          { resource: @resource.name, admin: @admin, arguments: { id: @record&.id, attributes: @attributes } }
        end

        def fingerprint
          PreviewToken.fingerprint(@resource.find_record!(@record.id, admin: @admin)) if @record
        end

        def invalid(errors, record = nil)
          Refusal.new(resource: @resource, attributes: @attributes, attachments:).result(errors, record || @record)
        end
      end
    end
  end
end
