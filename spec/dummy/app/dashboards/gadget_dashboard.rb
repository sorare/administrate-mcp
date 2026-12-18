# frozen_string_literal: true

require 'administrate/base_dashboard'

class GadgetDashboard < Administrate::BaseDashboard
  MCP_DESCRIPTION = 'Gadgets belong to a widget.'

  ATTRIBUTE_TYPES = { id: Field::String, label: Field::String, widget: Field::BelongsTo }.freeze

  COLLECTION_ATTRIBUTES = %i[id label widget].freeze
  SHOW_PAGE_ATTRIBUTES = %i[id label widget].freeze
  FORM_ATTRIBUTES = %i[label].freeze

  mcp_action :relabel, reversible: true do
    description 'Rename a gadget.'
    param :label, :string, description: 'The new label.'
    run { |record:, params:, **| record.update!(label: params[:label]) }
  end

  mcp_action :polish, reversible: false do
    description <<~TEXT
      Polish a gadget with a finish, which is added to its label.
    TEXT
    param :finish, :string, description: 'The finish.', enum: %w[matte gloss]
  end

  mcp_action :scrap, reversible: false do
    description 'Scrap a gadget that is no longer in use.'
  end

  mcp_action :lock, reversible: true do
    description 'Lock a gadget.'
  end

  mcp_action :seal, reversible: false do
    description 'Seal a gadget, from the office network only.'
  end

  def display_resource(gadget)
    gadget.label
  end
end
