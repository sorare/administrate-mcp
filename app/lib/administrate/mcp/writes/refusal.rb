# frozen_string_literal: true

module Administrate
  module MCP
    module Writes
      # The answer of an `admin_resource_write` call the admin or the engine refused: the errors, the
      # names of every attribute the admin form sets, and the JSON schema of the attributes in error,
      # or of those given when no error names one, or of all of them when none was given. An attachment
      # is named by its upload param (Attachments).
      class Refusal
        def initialize(resource:, attributes:, attachments:)
          @resource = resource
          @attributes = attributes
          @attachments = attachments
        end

        def result(errors, record)
          schema_record = record || @resource.model_class.new
          return result_of(errors, schema_for(schema_record)) if @attributes.empty?

          names = FormSchema.attribute_names(@resource.dashboard, schema_record)
          schema = schema_for(schema_record, @attributes, only: names_in_error(record, names))
          result_of(errors, schema, attributes: @attachments.advertised_names(names),
                                    instruction: Invocation::PARTIAL_SCHEMA_INSTRUCTION)
        end

        private

        def schema_for(record, *, **)
          @attachments.advertised_schema(FormSchema.for(@resource.dashboard, record, *, **))
        end

        def result_of(errors, schema, **details)
          Invocation::Result.new(error: errors.join("\n"),
                                 data: { status: 'invalid', errors:, **details, attributes_schema: schema })
        end

        def names_in_error(record, names)
          in_error = Array(record&.errors&.attribute_names).flat_map do |attribute|
            [attribute.to_s, "#{attribute}_id", "#{attribute.to_s.singularize}_ids"]
          end
          (in_error & names).presence || ((@attributes.keys + @attachments.given) & names)
        end
      end
    end
  end
end
