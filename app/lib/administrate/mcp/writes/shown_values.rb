# frozen_string_literal: true

module Administrate
  module MCP
    module Writes
      # What the answers of `admin_resource_write` show of a record: the columns behind the dashboard's
      # attributes, the other attributes the call set, read through their readers (ReaderValues), and an
      # association set through the form (such as `tag_ids`) as its ids. An attribute the call set that the
      # record does not show is answered as given, under `not_read_back`. An attribute the MCP never reads
      # (MCP_SKIPPED_ATTRIBUTES, a skipped field class, an encrypted attribute) is shown as FILTERED. A
      # belongs_to is shown with the name of the record it points to (LinkedRecords). An attachment set from
      # an upload (Attachments) is shown by the name, size and type of its file.
      class ShownValues
        TIMESTAMPS = %w[id created_at updated_at].freeze
        FILTERED = '[FILTERED]'

        def initialize(resource:, admin:, attributes:, form_names:, attachments:)
          @resource = resource
          @admin = admin
          @attributes = attributes
          @attachments = attachments
          @reader_values = ReaderValues.new(attributes:, form_names:, attachments:,
                                            listed: listed_names + attachments.params)
        end

        delegate :renamed, to: :@reader_values

        # The values of a record at this time, which a later reload of it does not change.
        def state(record)
          record.attributes.merge(association_values(record))
        end

        def preview_changes(outcome, original)
          return {} unless outcome.record

          after = association_values(outcome.record).merge(outcome.association_ids.to_h.slice(*association_names))
          shown_changes(outcome.changes.merge(differences(association_values(original), after)), original)
        end

        def changed?(before, record)
          differences(before, state(record)).any?
        end

        def changes(before, record)
          shown_changes(differences(before, state(record)), record)
        end

        def read_back(record)
          empty = association_names.select { |name| record.public_send(name).empty? }
          state(record).except(*empty).slice(*shown_names).compact.to_h do |name, value|
            [name, hidden?(name) ? FILTERED : shown_value(name, value, linked_records.type_of(name, record))]
          end
        end

        def not_read_back(before, record)
          @reader_values.unread(before, record).index_with do |name|
            hidden?(name) ? FILTERED : @attributes[name]
          end.presence
        end

        def requested_columns
          @attributes.keys.flat_map { |name| [name, *@resource.columns_of(name)] }.uniq + @attachments.given
        end

        private

        def shown_changes(changes, record)
          changes.slice(*shown_names).to_h do |name, (before, after)|
            next [name, { before: FILTERED, after: FILTERED }] if hidden?(name)

            before_type, after_type = linked_records.types(name, changes, record)
            [name, { before: shown_value(name, before, before_type), after: shown_value(name, after, after_type) }]
          end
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
                           .merge(@attachments.values(record), @reader_values.values(record))
        end

        def shown_names
          @shown_names ||= listed_names | @reader_values.names
        end

        def listed_names
          @resource.shown_columns - TIMESTAMPS + association_names + @attachments.given
        end

        def shown_value(name, value, type)
          linked_records.summary(name, value, type) || value(value)
        end

        def linked_records
          @linked_records ||= LinkedRecords.new(resource: @resource, admin: @admin)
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
