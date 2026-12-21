# frozen_string_literal: true

module Administrate
  module MCP
    module Writes
      # The attributes of a call that no shown column holds, such as a store accessor, a rich text or
      # another virtual attribute: each is read through its own reader, before and after, so the person
      # confirming a write sees it. Only the names the admin form posts are read, and only plain data is
      # shown (strings, numbers, booleans, times, and lists or hashes of them), since another object could
      # carry a whole record. An attribute whose reader is missing, answers anything else, writes to the
      # database, or does not follow the value given is named by `unread`, for the answer to show it as
      # given. `renamed` tells the attributes of the form that the controller posts to the model under
      # another name: the reader of each holds the value given.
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

        def renamed(names, record)
          read(record, names & @form_names).filter_map { |name, value| name if holds?(value, @attributes[name]) }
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

        def holds?(value, given)
          return as_given?(value, given) unless value.is_a?(Hash) && given.is_a?(Hash) && given.any?

          given.all? { |key, part| value.key?(key) && holds?(value[key], part) }
        end

        def read(record, names)
          names.each_with_object({}) do |name, values|
            next unless record.respond_to?(name)

            value = readable(name, ActiveRecord::Base.while_preventing_writes { record.public_send(name) })
            values[name] = value.acts_like?(:time) ? value : value.as_json if plain?(value)
          rescue StandardError
            next
          end
        end

        def readable(name, value)
          return @attachments.summary(value) if @attachments.attachment?(name)
          return value.body&.to_html if defined?(::ActionText::RichText) && value.is_a?(::ActionText::RichText)

          value
        end

        def plain?(value)
          case value
          when Hash then value.values.all? { |part| plain?(part) }
          when Array then value.all? { |part| plain?(part) }
          when nil, true, false, Numeric, String, Symbol, Date then true
          else value.acts_like?(:time)
          end
        end
      end
    end
  end
end
