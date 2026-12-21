# frozen_string_literal: true

require 'did_you_mean'

module Administrate
  module MCP
    # Base class for MCP tools that operate on Administrate dashboard resources.
    class AdminDashboardTool < BaseTool
      LISTED_VALID_VALUES = 40
      MAX_SUGGESTIONS = 5
      ACTION_VERBS = { index?: 'list', show?: 'show' }.freeze

      class << self
        def policy_action
          nil
        end

        def check_roles!(admin, resource: nil, **)
          super
          return unless resource && policy_action

          entry = find_dashboard_entry!(admin, resource)
          authorize_resource!(admin, entry.model_class, policy_action)
        end

        def authorized?(admin, model_class, action)
          Administrate::MCP.config.authorization.authorized?(admin, model_class, action)
        end

        def admin_scope(admin, entry)
          Administrate::MCP.config.authorization.scope(admin, entry.scope)
        end

        # The adapter is the host's and raises a plain UnauthorizedError. Re-raised here so a denial on
        # one resource reaches the caller as a tool error instead of a 403 on the whole response. A
        # message the host wrote is kept, since it may say why; the adapters' generic one adds nothing.
        def authorize_resource!(admin, model_class, action)
          Administrate::MCP.config.authorization.authorize!(admin, model_class, action)
        rescue UnauthorizedError => e
          verb = ACTION_VERBS.fetch(action.to_sym) { action.to_s.delete_suffix('?') }
          class_name = (model_class.is_a?(Class) ? model_class : model_class.class).name
          message = "Resource `#{class_name.underscore}` exists but you are not authorized to #{verb} it."
          reason = e.message unless e.message == Authorization::Base.denial_message(action, class_name)
          raise ResourceForbiddenError, [message, reason].compact.join(' ')
        end

        def find_dashboard_entry!(admin, resource_name)
          entry = DashboardRegistry.find(resource_name)
          return entry if entry

          raise InvalidArgumentError, unknown_resource_message(admin, resource_name)
        end

        def unknown_resource_message(admin, resource_name)
          message = "Unknown resource: #{resource_name}. This name is not registered."
          suggestions = resource_suggestions(admin, resource_name)
          return "#{message} Call admin_resource_list_resources for the catalog." if suggestions.empty?

          "#{message} Closest registered names: #{suggestions.join(', ')}"
        end

        # Only names the caller can read are suggested, as in the catalog, so a typo does not reveal
        # hidden resources.
        def resource_suggestions(admin, resource_name)
          suggestion_candidates(resource_name).lazy.select { |name| readable?(admin, name) }.first(MAX_SUGGESTIONS)
        end

        # Matches on the last path segment too, so a bare "order" finds "shop/order".
        def suggestion_candidates(resource_name)
          key = resource_name.to_s.underscore.singularize
          names = DashboardRegistry.resource_names
          by_segment = names.group_by { |name| name.split('/').last }
          segment = key.split('/').last.to_s
          close_segments = DidYouMean::SpellChecker.new(dictionary: by_segment.keys).correct(segment)

          (
            by_segment.fetch(segment, []) +
              DidYouMean::SpellChecker.new(dictionary: names).correct(key) +
              close_segments.flat_map { |name| by_segment[name] }
          ).uniq
        end

        def readable?(admin, resource_name)
          entry = DashboardRegistry.find(resource_name)
          entry && authorized?(admin, entry.model_class, :index?)
        end

        def reject_unknown!(kind, given, allowed)
          allowed = allowed.to_a.map(&:to_s).sort
          unknown = Array.wrap(given).map(&:to_s) - allowed
          return if unknown.empty?

          raise InvalidArgumentError,
                "Unknown #{kind}: #{unknown.sort.join(', ')}. " \
                "Valid #{kind} for this resource: #{listed(allowed)}"
        end

        def reject_over_limit!(kind, size, max)
          return if size <= max

          raise InvalidArgumentError, "Too many #{kind}: #{size} requested, at most #{max} are allowed per call."
        end

        def listed(allowed)
          return 'none' if allowed.empty?
          return allowed.join(', ') if allowed.size <= LISTED_VALID_VALUES

          "#{allowed.first(LISTED_VALID_VALUES).join(', ')} " \
            "(+#{allowed.size - LISTED_VALID_VALUES} more, see admin_resource_list_resources)"
        end

        def resolve_attributes(dashboard, fields, default_method)
          return dashboard.public_send(default_method) if fields.blank?

          reject_unknown!('fields', fields, FieldSerializer.exposed_attributes(dashboard))

          fields.map(&:to_sym)
        end

        # An expansion only applies to an attribute the response carries, so an expanded association
        # is added to the returned attributes rather than quietly doing nothing.
        def resolve_attributes_and_expansions(dashboard, fields, expand, default_method, max_expand)
          attrs = resolve_attributes(dashboard, fields, default_method)
          expand_set = validated_expand_set(dashboard, expand, attrs, max_expand)
          return attrs, nil unless expand_set

          [attrs | expand_set.to_a, expand_set]
        end

        # Expandable names stay bounded by show_page_attributes so an expansion cannot surface an
        # attribute the dashboard withholds from its show page.
        def validated_expand_set(dashboard, expand, attributes, max_expand)
          return nil if expand.blank?

          exposed = FieldSerializer.exposed_attributes(dashboard) | attributes.to_a
          expandable = expandable_attributes(dashboard) & exposed
          reject_unknown!('expandable associations', expand, expandable)
          reject_over_limit!('expansions', expand.size, max_expand)

          expand.to_set(&:to_sym)
        end

        def expandable_attributes(dashboard)
          dashboard
            .attribute_types
            .select { |_, spec| FieldSerializer.expandable_field?(FieldSerializer.resolve_field_class(spec)) }
            .keys
        end

        def hidden_filters(dashboard)
          return [] unless dashboard.respond_to?(:hidden_filters)

          Array(dashboard.hidden_filters).map(&:to_s)
        end

        def visible_dashboard_filters(dashboard)
          dashboard_class = dashboard.class
          return {} unless dashboard_class.const_defined?(:COLLECTION_FILTERS, false)

          dashboard_class.const_get(:COLLECTION_FILTERS, false).to_h.stringify_keys.except(*hidden_filters(dashboard))
        end

        def visible_filter_columns(dashboard, model_class)
          association_columns(model_class) - hidden_columns(dashboard, model_class) - hidden_filters(dashboard)
        end

        def hidden_columns(dashboard, model_class)
          DashboardRegistry.hidden_attributes(dashboard).flat_map do |name|
            reflection = model_class.reflect_on_association(name)
            next [name.to_s] unless reflection&.belongs_to?

            [name, reflection.foreign_key, reflection.foreign_type].map(&:to_s)
          end
        end

        def association_columns(model_class)
          column_names = model_class.column_names.to_set
          model_class
            .reflect_on_all_associations(:belongs_to)
            .each_with_object(Set.new) do |reflection, columns|
              fk = reflection.foreign_key.to_s
              columns << fk if column_names.include?(fk)
              next unless reflection.options[:polymorphic]

              ft = reflection.foreign_type.to_s
              columns << ft if column_names.include?(ft)
            end
        end
      end
    end
  end
end
