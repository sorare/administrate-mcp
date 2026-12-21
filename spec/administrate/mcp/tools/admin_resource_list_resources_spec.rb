# frozen_string_literal: true

RSpec.describe Administrate::MCP::Tools::AdminResourceListResources do
  let(:admin) { create(:admin, :full_access) }
  let(:server_context) { { admin: } }

  def call(**args)
    JSON.parse(described_class.call(server_context:, **args).content.first[:text])
  end

  describe '.call' do
    context 'without a resource' do
      it 'returns the catalog with the dashboard descriptions' do
        catalog = call

        expect(catalog.pluck('name')).to include('widget', 'gadget', 'admin')
        expect(catalog.find { |r| r['name'] == 'widget' }['description']).to eq(WidgetDashboard::MCP_DESCRIPTION)
      end

      it 'gives the first sentence of a long description, and the whole of it with the resource' do
        long = "Widgets of the shop. #{'They have many details. ' * 20}".strip
        allow(Administrate::MCP::DashboardRegistry.find('widget')).to receive(:description).and_return(long)

        expect(call.find { |r| r['name'] == 'widget' }['description']).to eq('Widgets of the shop.')
        expect(call(resource: 'widget')['description']).to eq(long)
      end

      it 'cuts a long first sentence' do
        long = "Widgets #{'and more widgets ' * 30}".strip
        allow(Administrate::MCP::DashboardRegistry.find('widget')).to receive(:description).and_return(long)

        description = call.find { |r| r['name'] == 'widget' }['description']

        expect(description.size).to be <= described_class::CATALOG_DESCRIPTION_LENGTH
        expect(description).to end_with('…')
      end

      it 'omits a resource the authorization adapter refuses' do
        Administrate::MCP.config.authorization = Class.new(Administrate::MCP::Authorization::Base) do
          def authorized?(_admin, model_class, _action) = model_class != Widget
        end.new

        expect(call.pluck('name')).not_to include('widget')
      end
    end

    context 'with a resource' do
      it 'returns its fields, filters and expandable associations' do
        detail = call(resource: 'widget')

        expect(detail['fields']).to include('id', 'name', 'status')
        expect(detail['expandable']).to eq(['gadgets'])
        expect(detail['filters']).to include(
          { 'name' => 'published', 'type' => 'boolean' },
          { 'name' => 'named', 'type' => 'value' },
          { 'name' => 'admin_id', 'type' => 'value' }
        )
      end

      context 'when the dashboard hides a filter from this admin' do
        before { WidgetDashboard.define_method(:hidden_filters) { %i[named admin_id] } }
        after { WidgetDashboard.remove_method(:hidden_filters) }

        it 'does not advertise it' do
          expect(call(resource: 'widget')['filters'].pluck('name')).to eq(%w[published])
        end
      end

      it 'does not advertise the foreign key filter of a skipped association' do
        stub_const('ArticleDashboard::MCP_SKIPPED_ATTRIBUTES', %i[author subject])

        expect(call(resource: 'article')['filters'].pluck('name')).to eq(%w[featured_widget_slug])
      end

      context 'with MCP_SKIPPED_ATTRIBUTES' do
        before { stub_const('WidgetDashboard::MCP_SKIPPED_ATTRIBUTES', %i[slug]) }

        it 'does not advertise the skipped attribute' do
          fields = call(resource: 'widget')['fields']

          expect(fields).to include('id', 'name')
          expect(fields).not_to include('slug')
        end
      end

      it_behaves_like 'a tool reporting resource errors', verb: 'list'
    end
  end
end
