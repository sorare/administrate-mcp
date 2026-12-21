# frozen_string_literal: true

module Administrate
  module MCP
    module Writes
      # The attributes of a call that no shown column holds, such as a store accessor, a rich text or
      # another virtual attribute: each is read through its own reader, before and after, so the person
      # confirming a write sees it. Only the names the admin form posts are read. An attribute whose
      # reader is missing, answers records, or does not follow the value given is named by `unread`, for
      # the answer to show it as given.
      class ReaderValues
        attr_reader :names

        def initialize(attributes:, form_names:, listed:, attachments:)
          @attributes = attributes
          @form_names = form_names
          @attachments = attachments
          @given_names = attributes.keys - listed
          @names = @given_names & form_names
        end

        def values(record)
          read(record, @names)
        end

        def unread(old_values, record)
          @given_names - followed(@names, old_values, record)
        end

        # A controller may post an attribute of its form to the model under another name.
        def renamed(names, before, after)
          names &= @form_names
          followed(names, read(before, names), after)
        end

        private

        def followed(names, old_values, record)
          read(record, names).filter_map do |name, value|
            name if value != old_values[name] || as_given?(value, @attributes[name])
          end
        end

        def as_given?(value, given)
          value.as_json == given.as_json || value.to_s == given.to_s
        end

        def read(record, names)
          names.each_with_object({}) do |name, values|
            next unless record.respond_to?(name)

            value = plain(name, record.public_send(name))
            values[name] = value unless records?(value)
          rescue StandardError
            next
          end
        end

        def plain(name, value)
          return @attachments.summary(value) if @attachments.attachment?(name)
          return value.body&.to_html if defined?(::ActionText::RichText) && value.is_a?(::ActionText::RichText)
          return value if value.acts_like?(:time) || records?(value)

          value.as_json
        end

        def records?(value)
          value.is_a?(ActiveRecord::Base) || value.is_a?(ActiveRecord::Relation) ||
            (value.is_a?(Array) && value.any?(ActiveRecord::Base))
        end
      end
    end
  end
end
