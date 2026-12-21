# frozen_string_literal: true

module Administrate
  module MCP
    module Writes
      # Names the record a belongs_to of a written record points to, so the person confirming a write sees
      # which record it links and not a bare id: `{ id:, name: }`, with the `type` of a polymorphic one. The
      # name is the `display_resource` of the linked model's dashboard, for the record found in that
      # resource's MCP_BASE_SCOPE and the admin's authorization scope. The bare id stays when the linked
      # model has no dashboard, the admin cannot list that resource or show that record, no such record is
      # found, or `display_resource` raises. One lookup per linked record, and none for a has_many.
      class LinkedRecords
        def initialize(resource:, admin:)
          @model_class = resource.model_class
          @admin = admin
          @names = {}
        end

        def type_of(column, record)
          type_column = type_column(column)
          record.public_send(type_column) if type_column
        end

        def types(column, changes, record)
          type_column = type_column(column)
          return [] unless type_column

          changes.fetch(type_column) { [record&.public_send(type_column)] * 2 }
        end

        def with_relinked_keys(changes, record)
          keys = reflections.keys.select { |key| changes.key?(type_column(key)) && !changes.key?(key) }
          changes.merge(keys.index_with { |key| [record.public_send(key)] * 2 })
        end

        def summary(column, id, type = nil)
          reflection = reflections[column]
          return if reflection.nil? || id.blank?

          resource_name = resource_name(reflection, type)
          name = resource_name && name_of(reflection, resource_name, id)
          { type: (type if reflection.polymorphic?), id:, name: }.compact if name
        end

        private

        def type_column(column)
          reflection = reflections[column]
          reflection.foreign_type.to_s if reflection&.polymorphic?
        end

        def resource_name(reflection, type)
          return type.to_s.underscore.presence if reflection.polymorphic?

          reflection.klass.name.underscore
        rescue NameError
          nil
        end

        def reflections
          @reflections ||= @model_class.reflect_on_all_associations(:belongs_to).index_by { |r| r.foreign_key.to_s }
        end

        def name_of(reflection, resource_name, id)
          key = [reflection.name, resource_name, id]
          @names.fetch(key) { @names[key] = lookup(reflection, resource_name, id) }
        end

        def lookup(reflection, resource_name, id)
          entry = DashboardRegistry.registry[resource_name]
          return unless entry && AdminDashboardTool.readable?(@admin, resource_name)

          primary_key = reflection.association_primary_key(entry.model_class)
          record = AdminDashboardTool.admin_scope(@admin, entry).find_by(primary_key => id)
          return unless record && AdminDashboardTool.authorized?(@admin, record, :show?)

          entry.dashboard_class.new.display_resource(record).to_s.truncate(Actions::Invocation::NAME_LENGTH)
        rescue StandardError
          nil
        end
      end
    end
  end
end
