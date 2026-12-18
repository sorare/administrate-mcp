# frozen_string_literal: true

require 'administrate/base_dashboard'

class WidgetDashboard < Administrate::BaseDashboard
  MCP_DESCRIPTION = 'Widgets, the dummy app resource used to exercise the engine.'
  MCP_BASE_SCOPE = -> { Widget.unscope(where: :status) }

  COLLECTION_FILTERS = {
    published: ->(scope) { scope.where(status: :published) },
    named: ->(scope, value) { scope.where(name: value) }
  }.freeze

  ATTRIBUTE_TYPES = {
    id: Field::String,
    name: Field::String,
    slug: Field::String,
    status: Field::Select.with_options(collection: Widget.statuses.keys),
    price: Field::Number,
    featured: Field::Boolean,
    admin: Field::BelongsTo,
    gadgets: Field::HasMany,
    created_at: Field::DateTime,
    updated_at: Field::DateTime,
    secret: Field::Password,
    picture: PictureField
  }.freeze

  COLLECTION_ATTRIBUTES = %i[id name status].freeze
  SHOW_PAGE_ATTRIBUTES = %i[id name slug status price featured admin gadgets created_at updated_at secret].freeze
  FORM_ATTRIBUTES = %i[name status price featured].freeze
  COLLECTION_FILTERS_ORDER = [].freeze

  mcp_action :create_draft, on: :collection, predicate: :create?, reversible: true, uploads: true do
    description 'Create a draft widget.'
    param :name, :string, description: 'The name of the new widget.'
    run { |admin:, params:| Widget.create!(name: params[:name], admin:, status: :draft, picture: params[:picture]) }
  end

  mcp_action :import, reversible: true do
    description 'Create one widget per line of a text file.'
    param :file, :file, description: 'One widget name per line.', filename: 'widgets.txt'
    param :featured, :boolean, optional: true
  end

  mcp_action :export, reversible: true do
    description 'Download the names of every widget as CSV.'
  end

  mcp_action :audit, reversible: true do
    description 'Audit one widget.'
  end

  mcp_excluded_action :purge_all, reason: 'Deletes every widget; only done from the admin.'

  def display_resource(widget)
    widget.name
  end
end
