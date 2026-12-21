# frozen_string_literal: true

module Administrate
  module MCP
    module Writes
      # Tells, from the model alone, whether a record can sit in a state before it goes live, and
      # whether a record is in it. A model has one when it has a boolean column named as a live flag
      # (`config.writes.live_flags`), or a state column, an enum or an AASM machine, with a draft-like
      # value (`config.writes.draft_states`). `admin_resource_write` creates such a record in that state
      # only: going live is an update of its own. A date column that makes a record live by itself
      # (`config.writes.live_dates`) is only told apart, since it may be in the future.
      module DraftState
        class << self
          def live_attributes(record)
            draft_states = config.draft_states
            flags = live_flags(record.class).select { |name| record[name] == true }.index_with(false)
            states = state_columns(record.class).filter_map do |column, values|
              [column, (values & draft_states).first] unless record[column].to_s.in?(draft_states)
            end
            flags.merge(states.to_h)
          end

          def goes_live?(model_class, changes)
            flags = live_flags(model_class)
            states = state_columns(model_class)
            draft_states = config.draft_states
            changes.any? do |name, (before, after)|
              (flags.include?(name) && !before && after == true) ||
                (states.key?(name) && before.to_s.in?(draft_states) && !after.to_s.in?(draft_states))
            end
          end

          def sets_live_date?(changes)
            changes.any? { |name, (_, after)| name.in?(config.live_dates) && after.present? }
          end

          private

          def config
            Administrate::MCP.config.writes
          end

          def live_flags(model_class)
            model_class.columns.select { |column| column.type == :boolean && column.name.in?(config.live_flags) }
                       .map(&:name)
          end

          def state_columns(model_class)
            columns = model_class.defined_enums.transform_values(&:keys).merge(aasm_columns(model_class))
            columns.select { |_, values| values.intersect?(config.draft_states) }
          end

          def aasm_columns(model_class)
            return {} unless model_class.respond_to?(:aasm) && defined?(::AASM::StateMachineStore)

            ::AASM::StateMachineStore.fetch(model_class, true).machine_names.to_h do |name|
              machine = model_class.aasm(name)
              [machine.attribute_name.to_s, machine.states.map { |state| state.name.to_s }]
            end
          end
        end
      end
    end
  end
end
