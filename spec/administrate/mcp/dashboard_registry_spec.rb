# frozen_string_literal: true

RSpec.describe Administrate::MCP::DashboardRegistry do
  after { described_class.reset! }

  describe '.find' do
    it 'returns an entry for a known resource' do
      entry = described_class.find('widget')

      expect(entry).to be_present
      expect(entry.dashboard_class).to eq(WidgetDashboard)
      expect(entry.model_class).to eq(Widget)
    end

    it 'returns nil for an unknown resource' do
      expect(described_class.find('nonexistent_xyz')).to be_nil
    end

    it 'handles singular/plural and case variations' do
      expect(described_class.find('Widgets')&.model_class).to eq(Widget)
    end

    it 'reads MCP_DESCRIPTION off the dashboard' do
      expect(described_class.find('widget').description).to eq(WidgetDashboard::MCP_DESCRIPTION)
    end

    it 'uses MCP_BASE_SCOPE as the entry scope' do
      entry = described_class.find('widget')

      expect(entry.scope.to_sql).to eq(Widget.unscope(where: :status).to_sql)
    end

    it 'defaults the entry scope to the model default scope' do
      entry = described_class.find('gadget')

      expect(entry.base_scope).to be_nil
      expect(entry.scope.to_sql).to eq(Gadget.all.to_sql)
    end
  end

  describe 'Entry#within_base_scope' do
    def within(model_class, relation, &base_scope)
      described_class::Entry.new(model_class:, base_scope:).within_base_scope(relation)
    end

    it 'keeps the records of the relation that the base scope holds' do
      kept, = create_list(:gadget, 2, label: 'Dial')
      create(:gadget, widget: kept.widget, label: 'Knob')

      expect(within(Gadget, kept.widget.gadgets) { Gadget.where(label: 'Dial').order(:label).limit(1) }).to eq([kept])
    end

    it 'takes a base scope that eager loads with a condition' do
      kept, = create_list(:gadget, 2)

      records = within(Gadget, Gadget.all) { Gadget.eager_load(:widget).where(widgets: { name: kept.widget.name }) }

      expect(records).to eq([kept])
    end

    it 'takes a model without a primary key' do
      stub_const('KeylessGadget', Class.new(ApplicationRecord) do
        self.table_name = 'gadgets'
        self.primary_key = nil
      end)
      kept = create(:gadget, label: 'Dial')
      create(:gadget, widget: kept.widget, label: 'Knob')
      create(:gadget, label: 'Dial')

      records = within(KeylessGadget, KeylessGadget.where(widget_id: kept.widget_id)) do
        KeylessGadget.where(label: 'Dial').order(:label).limit(1)
      end

      expect(records.pluck(:id)).to eq([kept.id])
    end

    it 'takes a table name that gives its schema' do
      stub_const('PublicGadget', Class.new(ApplicationRecord) { self.table_name = 'public.gadgets' })
      kept, = create_list(:gadget, 2)

      records = within(PublicGadget, PublicGadget.all) { PublicGadget.where(id: kept.id) }

      expect(records.map(&:id)).to eq([kept.id])
    end

    it 'compares every column of a composite primary key' do
      stub_const('Placement', Class.new(ApplicationRecord) do
        self.table_name = 'article_widgets'
        self.primary_key = %w[article_id widget_id]
      end)
      widgets = create_list(:widget, 2)
      articles = create_list(:article, 2, widgets:)
      kept = articles.zip(widgets).map { |article, widget| [article.id, widget.id] }

      records = within(Placement, Placement.where(article_id: articles.first.id)) do
        Placement.where(Placement.primary_key => kept)
      end

      expect(records.map(&:id)).to eq([kept.first])
    end
  end

  describe 'constants defined at the top level of the host' do
    before do
      stub_const('MCP_DESCRIPTION', 'a stray host constant')
      stub_const('MCP_EXPOSED', false)
      stub_const('MCP_BASE_SCOPE', -> { Gadget.none })
      described_class.reset!
    end

    it 'does not read them off every dashboard' do
      entry = described_class.find('gadget')

      expect(entry).to be_present
      expect(entry.description).to eq(GadgetDashboard::MCP_DESCRIPTION)
      expect(entry.base_scope).to be_nil
    end
  end

  describe '.resource_names' do
    it 'returns a sorted array of resource names' do
      names = described_class.resource_names

      expect(names).to include('widget', 'gadget', 'admin')
      expect(names).to eq(names.sort)
    end

    it 'does not include descriptions as resource names' do
      expect(described_class.resource_names).to all(match(%r{\A[a-z0-9_/]+\z}))
    end
  end

  describe '.registry' do
    it 'builds entries with dashboard and model classes' do
      expect(described_class.registry.values).to all(be_a(described_class::Entry))
    end

    it 'includes only dashboards with a resolvable model class' do
      described_class.registry.each_value do |entry|
        expect(entry.dashboard_class).to be < Administrate::BaseDashboard
        expect(entry.model_class).to be_present
      end
    end
  end

  describe '.dashboard_class_name' do
    it 'derives the fully qualified class name from the file path' do
      file = Rails.root.join('app/dashboards/widget_dashboard.rb').to_s

      expect(described_class.dashboard_class_name(file)).to eq('WidgetDashboard')
    end
  end

  describe 'dashboard constants' do
    def entry_of(name)
      described_class.build_entry(Rails.root.join("app/dashboards/#{name}_dashboard.rb").to_s)
    end

    it 'leaves out a dashboard that sets MCP_EXPOSED to false' do
      stub_const('GadgetDashboard::MCP_EXPOSED', false)
      described_class.reset!

      expect(described_class.find('gadget')).to be_nil
    end

    it 'leaves out the console dashboards of the engine, which a host subclasses' do
      expect(entry_of('administrate_mcp_feedback')).to be_nil
      expect(entry_of('administrate_mcp_api_key')).to be_nil
      expect(described_class.resource_names).not_to include('administrate/mcp/feedback')
    end

    it 'leaves out a subclass of a subclass of a console dashboard' do
      expect(entry_of('writable_administrate_mcp_api_key')).to be_nil
    end

    it 'leaves out a console dashboard that only has a description' do
      stub_const('AdministrateMcpFeedbackDashboard::MCP_DESCRIPTION', 'Reports')

      expect(entry_of('administrate_mcp_feedback')).to be_nil
    end

    it 'includes a console dashboard that sets MCP_EXPOSED to true' do
      stub_const('AdministrateMcpFeedbackDashboard::MCP_EXPOSED', true)
      described_class.reset!

      expect(described_class.find('administrate/mcp/feedback').dashboard_class).to eq(AdministrateMcpFeedbackDashboard)
    end

    it 'does not pass MCP_EXPOSED on from another dashboard to its subclass' do
      stub_const('GadgetDashboard::MCP_EXPOSED', false)
      stub_const('WidgetDashboard', Class.new(GadgetDashboard))

      expect(entry_of('widget').dashboard_class).to eq(WidgetDashboard)
    end

    it 'reads MCP_SKIPPED_ATTRIBUTES as symbols' do
      stub_const('WidgetDashboard::MCP_SKIPPED_ATTRIBUTES', %w[slug])

      expect(described_class.skipped_attributes(WidgetDashboard)).to eq(%i[slug])
    end

    it 'uses the model the dashboard declares' do
      allow(WidgetDashboard).to receive(:model).and_return(Gadget)
      described_class.reset!

      expect(described_class.find('gadget').dashboard_class).to eq(WidgetDashboard)
    end
  end
end
