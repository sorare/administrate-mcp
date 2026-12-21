# frozen_string_literal: true

module Administrate
  module MCP
    module Tools
      # Lists/searches admin resources using Administrate dashboard definitions and search.
      class AdminResourceList < AdminDashboardTool
        MAX_PER_PAGE = 25
        UNSORTABLE_TYPES = %i[json jsonb xml].freeze
        TOGGLE_FILTER_ERROR = '%<name>s takes no value: give true to apply it, or leave it out'
        MAX_EXPAND = 2
        REFUSED_ATTRIBUTES_MESSAGE = 'You are not authorized to show the records at these positions in rows, counted ' \
                                     'from 0: these attributes are left out of them, null or not expanded.'

        def self.policy_action
          :index?
        end

        tool_name 'admin_resource_list'
        description 'Search and list admin resources. ' \
                    'Supports text search, filters, sorting, field selection, and HasMany expansion.'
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
            query: {
              type: 'string',
              description:
                'Search query (optional). Searches across searchable string fields ' \
                '(e.g., slug, display_name). Uses exact matching by default — ' \
                'use * as wildcard for partial matches (e.g., "*stellar*ligue*"). When nothing matches exactly, ' \
                'it falls back to a partial match and says so with meta.match "fuzzy": the rows then only ' \
                'contain the query, so confirm the record before acting on it.'
            },
            filters: {
              type: 'object',
              description:
                'Filters to apply (optional). Keys are filter names, values are filter arguments. ' \
                'Use admin_resource_list_resources to discover available filters per resource.'
            },
            sort: {
              type: 'string',
              description: 'Field to sort by (e.g., "created_at", "ranking"). ' \
                           'Must be a dashboard attribute the database can sort by, such as a column.'
            },
            sort_direction: {
              type: 'string',
              enum: %w[asc desc],
              description: 'Sort direction (default: desc)'
            },
            fields: {
              type: 'array',
              items: {
                type: 'string'
              },
              description: 'Specific fields to return (optional). Returns all collection fields if omitted.'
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
            },
            page: {
              type: 'number',
              description: 'Page number (default: 1)'
            },
            per_page: {
              type: 'number',
              description: "Results per page (default: 10, max: #{MAX_PER_PAGE})"
            }
          },
          required: %w[resource]
        )

        def self.execute(
          admin:,
          resource:,
          query: nil,
          filters: nil,
          sort: nil,
          sort_direction: 'desc',
          fields: nil,
          expand: nil,
          page: 1,
          per_page: 10
        )
          entry = find_dashboard_entry!(admin, resource)
          dashboard = entry.dashboard_class.new
          per_page = per_page.to_i.clamp(1, MAX_PER_PAGE)
          page = [page.to_i, 1].max
          scope = apply_includes(admin_scope(admin, entry), dashboard, fields)
          scope, match = build_scope(scope, entry, dashboard, query, filters)
          scope = apply_sort(scope, dashboard, sort, sort_direction)
          records = scope.page(page).per(per_page)

          response = build_response(records, dashboard, page, per_page, fields:, expand:, admin:)
          response[:meta][:match] = match if match
          columns = response[:columns].drop(1).map(&:to_sym)
          json_response(response, meta: ToolViews::FieldHints.meta(entry, dashboard, columns, admin:))
        end

        def self.build_response(records, dashboard, page, per_page, fields: nil, expand: nil, admin: nil)
          attrs, expand_set =
            resolve_attributes_and_expansions(dashboard, fields, expand, :collection_attributes, MAX_EXPAND)
          columns = FieldSerializer.resolve_columns(dashboard, attrs)
          show_only = show_only_attributes(dashboard, columns, expand_set)
          refused = show_only.empty? ? [] : refused_rows(records, admin)

          {
            columns: %w[url] + columns.map(&:to_s),
            rows:
              records.each_with_index.map do |r, index|
                next listed_row(r, dashboard, columns, admin) if refused.include?(index)

                [FieldSerializer.admin_url_for(r)] +
                  FieldSerializer.serialize_row(r, dashboard, columns:, expand: expand_set, admin:)
              end,
            meta: { **page_meta(records, page, per_page), **refusal_meta(show_only, refused) }
          }
        end

        def self.page_meta(records, page, per_page)
          { page:, per_page:, total_count: records.total_count, total_pages: records.total_pages }
        end

        def self.refusal_meta(attributes, rows)
          return {} if rows.empty?

          { not_authorized: { attributes:, rows:, message: REFUSED_ATTRIBUTES_MESSAGE } }
        end

        def self.show_only_attributes(dashboard, columns, expand_set)
          columns - (listed_attributes(dashboard) - expand_set.to_a)
        end

        def self.listed_attributes(dashboard)
          dashboard.collection_attributes | [:id]
        end

        def self.refused_rows(records, admin)
          return [] if admin.nil?

          records.each_with_index.filter_map do |record, index|
            index unless FieldSerializer.permitted?(admin, record, :show?)
          end
        end

        def self.listed_row(record, dashboard, columns, admin)
          listed = columns & listed_attributes(dashboard)
          values = listed.zip(FieldSerializer.serialize_row(record, dashboard, columns: listed, admin:)).to_h

          [FieldSerializer.admin_url_for(record), *values.values_at(*columns)]
        end

        def self.build_scope(scope, entry, dashboard, query, filters)
          scope = apply_filters(scope, entry, dashboard, filters) if filters.present?
          scope, match = apply_search(scope, dashboard, query) if query.present?
          [scope, match]
        end

        def self.apply_includes(scope, dashboard, fields)
          includes = dashboard.collection_includes
          includes = includes_for(scope.klass, dashboard, includes, fields.map(&:to_sym)) if fields.present?
          includes.any? ? scope.preload(*includes) : scope
        end

        def self.includes_for(model_class, dashboard, defaults, names)
          requested = names.select { |name| preloadable?(model_class, dashboard, name) }
          return defaults | requested unless names.all? { |name| reads_only_itself?(model_class, dashboard, name) }

          defaults.select { |default| names.intersect?(default.is_a?(Hash) ? default.keys : [default]) } | requested
        end

        def self.preloadable?(model_class, dashboard, name)
          reflection = model_class.reflect_on_association(name)
          reflection&.belongs_to? && !reflection.polymorphic? && dashboard.attribute_types[name]&.eager_load?
        end

        def self.reads_only_itself?(model_class, dashboard, name)
          stored = model_class.has_attribute?(name) || model_class.reflect_on_association(name)
          stored && FieldSerializer.serializer_for(dashboard.attribute_types[name]).is_a?(Symbol)
        end

        def self.apply_filters(scope, entry, dashboard, filters)
          dashboard_filters = visible_dashboard_filters(dashboard)
          valid_columns = visible_filter_columns(dashboard, entry.model_class)

          reject_unknown!('filters', filters.keys, dashboard_filters.keys + valid_columns.to_a)

          filters.each do |name, value|
            dashboard_filter = dashboard_filters[name.to_s]
            scope =
              if dashboard_filter
                apply_dashboard_filter(scope, name, dashboard_filter, value)
              else
                scope.where(name.to_s => value)
              end
          end
          scope
        end

        def self.apply_dashboard_filter(scope, name, dashboard_filter, value)
          return dashboard_filter.call(scope, value) unless dashboard_filter.arity == 1
          raise InvalidArgumentError, format(TOGGLE_FILTER_ERROR, name:) unless [true, 'true'].include?(value)

          dashboard_filter.call(scope)
        end

        def self.reject_hidden_query_filters!(dashboard, query)
          hidden = hidden_filters(dashboard)
          return if hidden.empty?

          used = query.to_s.split.filter_map { |word| word[/\A([^:\s]+):/, 1] }
          reject_unknown!('filters', used & hidden, visible_dashboard_filters(dashboard).keys)
        end

        def self.apply_search(scope, dashboard, query)
          reject_hidden_query_filters!(dashboard, query)
          search = FastSearch.new(scope, dashboard, query)
          results = [search.run_on_primary_key, search.run].compact.find(&:exists?)
          return [results, 'exact'] if results

          [Search.new(scope, dashboard, query).run, 'fuzzy']
        end

        def self.apply_sort(scope, dashboard, sort, direction)
          return scope if sort.blank?

          reject_unknown!('sort fields', sort, sortable_attributes(scope, dashboard))

          safe_direction = direction.to_s == 'asc' ? :asc : :desc
          scope.order(sort.to_sym => safe_direction, **tie_breaker(scope, sort, safe_direction))
        end

        def self.tie_breaker(scope, sort, direction)
          primary_key = scope.klass.primary_key
          return {} unless primary_key.is_a?(String) && scope.select_values.empty? && scope.group_values.empty?

          column = scope.klass.attribute_aliases.fetch(sort.to_s, sort.to_s)
          column == primary_key || indexed?(scope.klass, column) ? {} : { primary_key.to_sym => direction }
        end

        def self.indexed?(model_class, column)
          indexes = model_class.connection_pool.schema_cache.indexes(model_class.table_name)
          indexes.any? { |index| Array(index.columns).first == column }
        end

        def self.sortable_attributes(scope, dashboard)
          names = sortable_columns(scope.klass) | selected_names(scope)
          FieldSerializer.resolve_columns(dashboard, nil).select { |name| names.include?(name.to_s) }
        end

        def self.sortable_columns(model_class)
          columns = model_class.columns.reject { |column| UNSORTABLE_TYPES.include?(column.type) }.map(&:name)
          columns -= model_class.encrypted_attributes.to_a.map(&:to_s)
          columns + model_class.attribute_aliases.select { |_, name| columns.include?(name) }.keys
        end

        def self.selected_names(scope)
          return [] if scope.select_values.empty?

          scope.klass.with_connection { |connection| connection.select_all(scope.limit(0).to_sql).columns } -
            scope.klass.column_names
        end
      end
    end
  end
end
