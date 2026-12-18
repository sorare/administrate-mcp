# frozen_string_literal: true

module Administrate
  module MCP
    module Actions
      # Runs the `run` block of an action. The block receives `admin:` and `params:`, and `record:`
      # for a member action; uploads are resolved and file params turned into uploaded files first.
      # Its result decides the answer: `false`, an Active Record object that was never saved or has
      # errors, or a result answering `success? == false` is a failure; anything else is done. An
      # `ActionResult`, or any result answering `mcp_data`, sends data back.
      class BlockRun
        Outcome = Struct.new(:record, :data, :error, keyword_init: true)

        def initialize(action:, admin:, params:, record: nil)
          @action = action
          @admin = admin
          @record = record
          @values = FormValues.new(action, params)
        end

        def call
          returned = @action.declaration.runner.call(**arguments)
          result = returned.is_a?(ActionResult) ? returned.record : returned
          data = ResultData.extract!(returned, tool_name: @action.key)
          failures = [returned, result].select { |candidate| failed?(candidate) }
          return Outcome.new(error: failure_message(failures.first), data:) unless failures.empty?

          Outcome.new(record: answered_record(result), data:)
        ensure
          @values.close
        end

        private

        def arguments
          params = Uploads::Declarations.resolve_params(@action, @admin, @values.typed.symbolize_keys)
          arguments = { admin: @admin, params: params.with_indifferent_access }
          arguments[:record] = @record if @action.member?
          arguments
        end

        def answered_record(result)
          return @record if @action.member?

          result if result.is_a?(ActiveRecord::Base) && result.persisted?
        end

        def failed?(result)
          return true if result == false
          return result.new_record? || result.errors.any? if result.is_a?(ActiveRecord::Base)

          result.respond_to?(:success?) && !result.success?
        end

        def failure_message(result)
          invalid = result.is_a?(ActiveRecord::Base) ? result : (@record if result == false)
          message = invalid ? invalid.errors.full_messages.to_sentence : result.try(:error)
          message.presence || "#{@action.name} failed"
        end
      end
    end
  end
end
