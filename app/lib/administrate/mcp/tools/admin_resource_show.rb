# frozen_string_literal: true

module Administrate
  module MCP
    module Tools
      # Shows a single admin resource by ID or slug using its Administrate dashboard definition. The
      # `show?` of a policy may read the record, so it is asked about the record found, and about
      # the class only when there is none.
      class AdminResourceShow < AdminDashboardTool
        MAX_BATCH = 10
        MAX_EXPAND = 2

        tool_name 'admin_resource_show'
        description 'Show admin resource(s) by ID or slug. ' \
                    'Accepts a single ID or an array of up to 10 IDs for batch lookup.'
        annotations read_only_hint: true, destructive_hint: false, open_world_hint: true
        tool_view 'Administrate::MCP::ToolViews::ResourceView'

        input_schema(
          properties: {
            resource: {
              type: 'string',
              description:
                'Resource type name (e.g., "card", "user", "player"). ' \
                'Use admin_resource_list_resources with no arguments to see available ones. ' \
                'Many resources are namespaced (e.g. "shop/order") and bare names are not aliased.'
            },
            id: {
              oneOf: [
                { type: 'string', description: 'Single resource ID or slug — one id, never a list encoded as text' },
                {
                  type: 'array',
                  items: {
                    type: 'string'
                  },
                  maxItems: MAX_BATCH,
                  description:
                    "Multiple IDs (max #{MAX_BATCH}), as a real JSON array. A stringified array is read as one " \
                    'id, matches nothing, and fails with "<Resource> not found for: [...]" echoing the whole ' \
                    'list — that error means the ids never reached the batch path, not that they are wrong, ' \
                    'so re-send them as an array rather than falling back to single calls. ' \
                    'Attributes a dashboard computes per record are not resolved in batch mode and come back ' \
                    'as "[error: could not serialize <field>]" — pass a single ID when you need one of those.'
                }
              ]
            },
            fields: {
              type: 'array',
              items: {
                type: 'string'
              },
              description: 'Specific fields to return (optional). Returns all fields if omitted.'
            },
            expand: {
              type: 'array',
              items: {
                type: 'string'
              },
              description:
                'HasMany associations to expand inline instead of counts. Max 2 associations. An expanded ' \
                'association returns {count, items}: count is the association total, and items is capped at ' \
                '25 rows. Both ship in the same response, so always compare them — count > items.length ' \
                'means the list is clipped and items is NOT the full set. items also come back in no ' \
                'guaranteed order: the sort_by / direction declared on the dashboard attribute is not ' \
                'applied on this path, so a clipped expand is an arbitrary slice and not the newest rows — ' \
                'reading recency off it can report a year-old row as the latest one. There is no way to page ' \
                'past the cap or to sort here: when you need the remaining rows, or the most recent ones, ' \
                'list the related resource directly with a filter on this record and an explicit sort.'
            }
          },
          required: %w[resource id]
        )

        def self.execute(admin:, resource:, id:, fields: nil, expand: nil)
          entry = find_dashboard_entry!(admin, resource)
          dashboard = entry.dashboard_class.new
          attrs, expand_set =
            resolve_attributes_and_expansions(dashboard, fields, expand, :show_page_attributes, MAX_EXPAND)

          if id.is_a?(Array)
            return batch_show(entry, dashboard, id, resource, attributes: attrs, expand: expand_set, admin:)
          end

          record = find_record(admin_scope(admin, entry), entry, id)
          return missing_response(admin, entry, resource, id) unless record

          authorize_resource!(admin, record, :show?)

          data = FieldSerializer.serialize(record, dashboard, attributes: attrs, expand: expand_set,
                                                              resolve_getters: true, admin:)
          json_response(
            fields.blank? ? with_id(data, record, dashboard) : data,
            meta: ToolViews::FieldHints.meta(entry, dashboard, attrs, admin:)
          )
        end

        def self.with_id(data, record, dashboard)
          return data if data.key?(:id) || DashboardRegistry.skipped_attributes(dashboard).include?(:id)

          { url: data[:url], id: record.id, **data }
        end

        # Getters stay unresolved here: they are per-record work, and a batch multiplies them by up
        # to MAX_BATCH. Read one id at a time when a getter-backed attribute matters.
        def self.batch_show(entry, dashboard, ids, resource, attributes:, expand:, admin:)
          reject_over_limit!('ids', ids.size, MAX_BATCH)
          columns = FieldSerializer.resolve_columns(dashboard, attributes)
          records = find_records(admin_scope(admin, entry), entry, ids)

          rows =
            ids.zip(records).map do |single_id, record|
              if record.nil? && !class_refused?(admin, entry)
                { id: single_id, error: "#{resource.capitalize} not found" }
              elsif record.nil? || !authorized?(admin, record, :show?)
                { id: single_id, error: "You are not authorized to show this #{resource}" }
              else
                [FieldSerializer.admin_url_for(record)] +
                  FieldSerializer.serialize_row(record, dashboard, columns:, expand:, admin:)
              end
            end

          json_response(
            { columns: %w[url] + columns.map(&:to_s), rows: },
            meta: ToolViews::FieldHints.meta(entry, dashboard, columns, admin:)
          )
        end

        def self.missing_response(admin, entry, resource, id)
          authorize_resource!(admin, entry.model_class, :show?) if class_refused?(admin, entry)
          error_response("#{resource.capitalize} not found for: #{id}")
        end

        def self.class_refused?(admin, entry)
          authorize_resource!(admin, entry.model_class, :show?)
          false
        rescue ResourceForbiddenError
          true
        rescue StandardError
          false
        end

        def self.find_records(scope, entry, ids)
          found = scope.where(id: ids).index_by { |record| record[:id].to_s }
          ids.map { |id| found[id.to_s] || find_record(scope, entry, id) }
        end

        def self.find_record(scope, entry, id)
          scope.find_by(id:) || friendly_find(scope, entry, id)
        rescue ActiveRecord::RecordNotFound
          nil
        end

        def self.friendly_find(scope, entry, id)
          return nil unless entry.model_class.respond_to?(:friendly)

          scope.friendly.find(id)
        rescue ActiveRecord::RecordNotFound
          nil
        end
      end
    end
  end
end
