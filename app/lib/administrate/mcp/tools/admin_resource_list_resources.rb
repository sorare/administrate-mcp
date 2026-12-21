# frozen_string_literal: true

module Administrate
  module MCP
    module Tools
      # Lists available admin resources. Without a resource param, returns a lightweight catalog
      # (name + first sentence of the description). With a resource param, returns full detail (fields + filters).
      class AdminResourceListResources < AdminDashboardTool
        CATALOG_DESCRIPTION_LENGTH = 160

        tool_name 'admin_resource_list_resources'
        description 'Discover available admin resources. ' \
                    'Without a resource param: returns the resource names you can read, with the first sentence of ' \
                    'their description (lightweight catalog). ' \
                    'With a resource param: returns fields and filters for that resource.'
        annotations read_only_hint: true, destructive_hint: false, open_world_hint: true

        input_schema(
          properties: {
            resource: {
              type: 'string',
              description:
                'Resource name to inspect (optional). When provided, returns fields and filters for that ' \
                'resource. Must be an exact name from the no-argument catalog — many resources are ' \
                'namespaced (e.g. "shop/order") and bare names are not aliased.'
            }
          }
        )

        def self.execute(admin:, resource: nil)
          return detail_response(admin, resource) if resource.present?

          catalog_response(admin)
        end

        def self.catalog_response(admin)
          resources =
            DashboardRegistry.resource_names.filter_map do |name|
              entry = DashboardRegistry.find(name)
              next unless entry
              next unless authorized?(admin, entry.model_class, :index?)

              result = { name: }
              result[:description] = catalog_description(entry.description) if entry.description.present?
              result
            end

          json_response(resources)
        end

        def self.catalog_description(description)
          first_sentence = description.to_s.squish[/\A.*?[.!?](?=\s|\z)/] || description.to_s.squish
          first_sentence.truncate(CATALOG_DESCRIPTION_LENGTH, separator: ' ', omission: '…')
        end

        def self.detail_response(admin, resource_name)
          entry = find_dashboard_entry!(admin, resource_name)
          authorize_resource!(admin, entry.model_class, :index?)

          json_response(build_detail(resource_name, entry))
        end

        def self.build_detail(name, entry)
          dashboard = entry.dashboard_class.new
          result = { name:, fields: FieldSerializer.exposed_attributes(dashboard).map(&:to_s) }
          result[:description] = entry.description if entry.description.present?
          enrich_detail!(result, entry, dashboard)
          result
        end

        def self.enrich_detail!(result, entry, dashboard)
          filters = collection_filters(dashboard, entry.model_class)
          result[:filters] = filters if filters.present?
          expandable = expandable_associations(dashboard)
          result[:expandable] = expandable if expandable.present?
        end

        def self.expandable_associations(dashboard)
          dashboard.attribute_types.filter_map do |attr_name, spec|
            next unless FieldSerializer.expandable_field?(FieldSerializer.resolve_field_class(spec))

            attr_name.to_s
          end
        end

        def self.collection_filters(dashboard, model_class)
          dashboard_filters = visible_dashboard_filters(dashboard).map do |name, filter|
            { name:, type: filter.arity == 1 ? 'boolean' : 'value' }
          end
          dashboard_filter_names = dashboard_filters.to_set { |f| f[:name] }

          assoc_filters =
            visible_filter_columns(dashboard, model_class)
            .reject { |col| dashboard_filter_names.include?(col) }
            .sort
            .map { |col| { name: col, type: 'value' } }

          dashboard_filters + assoc_filters
        end
      end
    end
  end
end
