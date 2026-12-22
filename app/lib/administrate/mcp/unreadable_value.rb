# frozen_string_literal: true

module Administrate
  module MCP
    # Matches, in a rescue, the errors FieldSerializer shows as an empty field or as an error of that field.
    # A query the database cancelled is not one: it fails the call, so a value nobody read never looks empty.
    module UnreadableValue
      def self.===(error)
        error.is_a?(StandardError) && !error.is_a?(ActiveRecord::QueryCanceled)
      end
    end
  end
end
