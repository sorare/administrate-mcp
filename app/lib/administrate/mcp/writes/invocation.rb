# frozen_string_literal: true

module Administrate
  module MCP
    module Writes
      # Runs a call of `admin_resource_write`. Without a preview token it previews: it submits the
      # attributes to the admin form of the resource without saving (FormSubmission#preview) and
      # answers the record the admin would create, or the changes it would make to the record, with a
      # token for those exact arguments and, for an update, that state of the record. With that token
      # it submits them to the admin for real. Every check is the admin's: the fields of its form, its
      # policy, its validations and its controller. Only the columns behind the dashboard's attributes are
      # shown, and an association set through the form (such as `tag_ids`) is shown as the ids before and
      # after. An attribute the MCP never reads (MCP_SKIPPED_ATTRIBUTES, a skipped field class, an
      # encrypted attribute) is shown as FILTERED. A belongs_to is shown with the name of the record it
      # points to (LinkedRecords). An attachment set from an upload (Attachments) is shown by the name, size
      # and type of its file.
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
        DATA_INSTRUCTION = Actions::Invocation::DATA_INSTRUCTION
        WRITTEN_INSTRUCTION = 'Show every warning to the user.'
        UNIDENTIFIED_RECORD_INSTRUCTION = 'The admin saved it without showing which record it created: find it ' \
                                          'with admin_resource_list before anything else, and never create it again.'
        PARTIAL_SCHEMA_INSTRUCTION = 'attributes_schema describes only the attributes in error, or those given when ' \
                                     'no error names one; attributes names every attribute the admin form sets. Call ' \
                                     'the tool with attributes: {} to get the schema of all of them.'
        MAYBE_SAVED_ERROR = 'The admin may have saved it anyway, so this preview_token is spent: look the record up ' \
                            'before previewing this write again'
        TIMESTAMPS = %w[id created_at updated_at].freeze
        FILTERED = '[FILTERED]'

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
          unknown = outcome.unknown_attributes.to_a
          return [format(OUTSIDE_ADMIN_FORM_ERROR, names: unknown.join(', '))] if unknown.any?
          return outcome.errors if outcome.errors.any?
          return (shown_changes(outcome).empty? ? [NO_CHANGE_ERROR] : []) if @record

          draft_state_errors(outcome.record)
        end

        def draft_state_errors(record)
          live = DraftState.live_attributes(record).slice(*form_attribute_names)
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
            read_back: (read_back(outcome.record) unless @record)
          }.compact
        end

        def shown_changes(outcome)
          changes(outcome.changes.merge(association_changes(outcome)))
        end

        def split_changes(changes)
          requested = requested_columns
          { changes: changes.slice(*requested), unrequested_changes: changes.except(*requested).presence }
        end

        def requested_columns
          @attributes.keys.flat_map { |name| [name, *@resource.columns_of(name)] }.uniq + attachments.given
        end

        def form_attribute_names
          @resource.dashboard.permitted_attributes(:create).flat_map do |attribute|
            attribute.is_a?(Hash) ? attribute.keys : attribute
          end.map(&:to_s)
        end

        def instruction(outcome)
          return "#{CREATE_INSTRUCTION} #{DATA_INSTRUCTION}" unless @record

          [
            UPDATE_INSTRUCTION,
            DATA_INSTRUCTION,
            (UNREQUESTED_CHANGES_INSTRUCTION if split_changes(shown_changes(outcome))[:unrequested_changes]),
            (GOES_LIVE_INSTRUCTION if DraftState.goes_live?(@resource.model_class, outcome.changes))
          ].compact.join(' ')
        end

        def write
          attachments.form_attributes
          error = PreviewToken.claim_error(@preview_token, **token_scope, fingerprint:)
          return Result.new(error:) if error

          submit
        end

        def submit
          before = @record&.attributes&.merge(association_values(@record))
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
            (WRITTEN_INSTRUCTION if outcome.warnings.present?)
          ].compact.join(' ')
          Result.new(data: data.merge(warnings: outcome.warnings.presence, instruction: instruction.presence).compact)
        end

        def refused_by_alert?(outcome, record, before)
          before && record && outcome.alerts.present? &&
            written_differences(record, before).empty?
        end

        def written_data(record, before)
          {
            status: before ? 'updated' : 'created',
            environment:,
            id: record.id,
            record: record_summary(record),
            admin_url: FieldSerializer.admin_url_for(record),
            **(before ? split_changes(changes(written_differences(record, before))) : {}),
            read_back: (read_back(record) unless before)
          }.compact
        end

        def written_differences(record, before)
          differences(before, record.attributes.merge(association_values(record)))
        end

        def environment
          Administrate::MCP.config.actions.environment_name
        end

        def record_summary(record)
          return unless record

          name = @resource.dashboard.display_resource(record).to_s
          { id: record.id, name: name.truncate(Actions::Invocation::NAME_LENGTH) }
        end

        def differences(before, after)
          after.to_h { |name, value| [name, [before[name], value]] }.reject { |_, (old, new)| old == new }
        end

        def association_names
          @association_names ||= @attributes.keys.select do |name|
            name.end_with?('_ids') && @resource.model_class.reflect_on_association(name.delete_suffix('_ids').pluralize)
          end
        end

        def association_values(record)
          association_names.index_with { |name| Array.wrap(record.public_send(name)).map(&:to_s).sort }
                           .merge(attachments.values(record))
        end

        def association_changes(outcome)
          return {} unless outcome.record

          after = association_values(outcome.record).merge(outcome.association_ids.to_h.slice(*association_names))
          differences(association_values(@record), after)
        end

        def submission
          FormSubmission.new(resource: @resource, admin: @admin, attributes: attachments.form_attributes,
                             record: @record)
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

        def changes(changes)
          changes = linked_records.with_relinked_keys(changes, @record)
          changes.slice(*shown_names).to_h do |name, (before, after)|
            next [name, { before: FILTERED, after: FILTERED }] if hidden?(name)

            before_type, after_type = linked_records.types(name, changes, @record)
            [name, { before: shown_value(name, before, before_type), after: shown_value(name, after, after_type) }]
          end
        end

        def read_back(record)
          values = record.attributes.merge(association_values(record).compact_blank)
          values.slice(*shown_names).compact.to_h do |name, value|
            [name, hidden?(name) ? FILTERED : shown_value(name, value, linked_records.type_of(name, record))]
          end
        end

        def shown_value(name, value, type)
          linked_records.summary(name, value, type) || value(value)
        end

        def linked_records
          @linked_records ||= LinkedRecords.new(resource: @resource, admin: @admin)
        end

        def shown_names
          @shown_names ||= @resource.shown_columns - TIMESTAMPS + association_names + attachments.given
        end

        def hidden?(name)
          @hidden ||= @resource.hidden_attributes.to_set
          @hidden.include?(name)
        end

        def value(value)
          return value.as_json unless value.acts_like?(:time)

          Administrate::MCP.config.writes.time_zones.to_h do |label, zone|
            [label.to_s, value.in_time_zone(zone).iso8601]
          end
        end
      end
    end
  end
end
