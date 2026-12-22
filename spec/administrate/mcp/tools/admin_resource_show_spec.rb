# frozen_string_literal: true

RSpec.describe Administrate::MCP::Tools::AdminResourceShow do
  let(:admin) { create(:admin, :full_access) }
  let(:server_context) { { admin: } }
  let!(:widget) { create(:widget) }

  def call(**args)
    JSON.parse(described_class.call(server_context:, **args).content.first[:text])
  end

  describe '.call' do
    it 'returns the show page attributes for one record' do
      data = call(resource: 'widget', id: widget.id)

      expect(data).to include('id' => widget.id, 'name' => widget.name)
      expect(data['url']).to end_with("/admin/widgets/#{widget.to_param}")
    end

    it 'restricts the response to the requested fields' do
      expect(call(resource: 'widget', id: widget.id, fields: %w[id name]).keys).to contain_exactly('url', 'id', 'name')
    end

    describe 'a dashboard without the id on its show page' do
      before { stub_const('WidgetDashboard::SHOW_PAGE_ATTRIBUTES', %i[name]) }

      it 'answers the id, which a write needs' do
        expect(call(resource: 'widget', id: widget.id)).to include('id' => widget.id, 'name' => widget.name)
      end

      it 'answers only the requested fields' do
        expect(call(resource: 'widget', id: widget.id, fields: %w[name]).keys).to contain_exactly('url', 'name')
      end

      it 'leaves out an id MCP_SKIPPED_ATTRIBUTES hides' do
        stub_const('WidgetDashboard::MCP_SKIPPED_ATTRIBUTES', %i[id])

        expect(call(resource: 'widget', id: widget.id)).not_to have_key('id')
      end
    end

    it 'reports a missing record' do
      result = described_class.call(server_context:, resource: 'widget', id: SecureRandom.uuid)

      expect(result.content.first[:text]).to include('not found for')
    end

    describe 'authorization of the record' do
      let!(:other) { create(:widget) }

      it 'does not find a record outside the scope the authorization adapter gives the admin' do
        Administrate::MCP.config.authorization = Class.new(Administrate::MCP::Authorization::Base) do
          def scope(_admin, relation) = relation.where.not(name: 'hidden')
        end.new
        other.update!(name: 'hidden')

        result = described_class.call(server_context:, resource: 'widget', id: other.id)

        expect(result.content.first[:text]).to include('not found for')
      end

      it 'checks show? on the record itself' do
        Administrate::MCP.config.authorization = Class.new(Administrate::MCP::Authorization::Base) do
          def authorized?(_admin, target, _action) = !target.is_a?(Widget) || target.name != 'hidden'
        end.new
        other.update!(name: 'hidden')

        result = described_class.call(server_context:, resource: 'widget', id: other.id)

        expect(result.error?).to be(true)
        expect(result.content.first[:text]).to include('not authorized to show')
        expect(call(resource: 'widget', id: widget.id)['id']).to eq(widget.id)
      end

      it 'asks a predicate that reads the record about the record only' do
        Administrate::MCP.config.authorization = Class.new(Administrate::MCP::Authorization::Base) do
          def authorized?(_admin, target, action) = action != :show? || target.price.positive?
        end.new

        expect(call(resource: 'widget', id: widget.id, fields: %w[id])['id']).to eq(widget.id)
        expect(described_class.call(server_context:, resource: 'widget', id: SecureRandom.uuid).content.first[:text])
          .to include('not found for')
      end

      it 'reports a record refused on show? as a row error in a batch' do
        Administrate::MCP.config.authorization = Class.new(Administrate::MCP::Authorization::Base) do
          def authorized?(_admin, target, _action) = !target.is_a?(Widget) || target.name != 'hidden'
        end.new
        other.update!(name: 'hidden')

        rows = call(resource: 'widget', id: [widget.id, other.id], fields: %w[id])['rows']

        expect(rows.first.last).to eq(widget.id)
        expect(rows.last).to include('id' => other.id, 'error' => include('not authorized'))
      end
    end

    it 'does not tell an admin refused on the resource which ids of a batch exist' do
      Administrate::MCP.config.authorization = Class.new(Administrate::MCP::Authorization::Base) do
        def authorized?(_admin, _target, action) = action != :show?
      end.new

      rows = call(resource: 'widget', id: [widget.id, SecureRandom.uuid], fields: %w[id])['rows']

      expect(rows.pluck('error')).to all(eq('You are not authorized to show this widget'))
    end

    describe 'associated records the admin may not read' do
      before { create(:gadget, widget:, label: 'Dial') }
      after { Administrate::MCP::DashboardRegistry.reset! }

      it 'refuses to expand an association whose resource the admin may not list' do
        Administrate::MCP.config.authorization = Class.new(Administrate::MCP::Authorization::Base) do
          def authorized?(_admin, target, action) = !(target == Gadget && action == :index?)
        end.new

        gadgets = call(resource: 'widget', id: widget.id, fields: %w[id], expand: %w[gadgets])['gadgets']

        expect(gadgets).to eq('count' => 1, 'error' => 'You are not authorized to list gadget')
      end

      it 'expands only the associated records in the scope of the admin' do
        create(:gadget, widget:, label: 'Knob')
        Administrate::MCP.config.authorization = Class.new(Administrate::MCP::Authorization::Base) do
          def scope(_admin, relation) = relation.klass == Gadget ? relation.where(label: 'Dial') : relation
        end.new

        gadgets = call(resource: 'widget', id: widget.id, fields: %w[id], expand: %w[gadgets])['gadgets']

        expect(gadgets['count']).to eq(1)
        expect(gadgets['items'].pluck('label')).to eq(%w[Dial])
      end

      it 'counts but does not expand an association whose dashboard sets MCP_EXPOSED to false' do
        stub_const('GadgetDashboard::MCP_EXPOSED', false)
        Administrate::MCP::DashboardRegistry.reset!

        gadgets = call(resource: 'widget', id: widget.id, fields: %w[id], expand: %w[gadgets])['gadgets']

        expect(gadgets).to eq('count' => 1, 'error' => 'The MCP does not expose gadget')
      end

      it 'expands only the associated records within the MCP_BASE_SCOPE of their dashboard' do
        create(:gadget, widget:, label: 'Knob')
        create(:gadget, label: 'Dial')
        stub_const('GadgetDashboard::MCP_BASE_SCOPE', lambda {
          Gadget.joins(:widget).select('gadgets.*', 'widgets.name').where(label: 'Dial').order('widgets.name')
        })
        Administrate::MCP::DashboardRegistry.reset!

        gadgets = call(resource: 'widget', id: widget.id, fields: %w[id], expand: %w[gadgets])['gadgets']

        expect(gadgets['count']).to eq(1)
        expect(gadgets['items'].pluck('label')).to eq(%w[Dial])
      end

      it 'expands the associated records of a model without a dashboard as text' do
        hide_const('GadgetDashboard')
        Administrate::MCP::DashboardRegistry.registry.except!('gadget')

        gadgets = call(resource: 'widget', id: widget.id, fields: %w[id], expand: %w[gadgets])['gadgets']

        expect(gadgets).to include('count' => 1, 'items' => [start_with('#<Gadget')])
      end

      it 'gives only the id of an associated record the admin may not show' do
        gadget = Gadget.first
        Administrate::MCP.config.authorization = Class.new(Administrate::MCP::Authorization::Base) do
          def authorized?(_admin, target, action) = !(target.is_a?(Widget) && action == :show? && target.name == 'x')
        end.new
        widget.update!(name: 'x')

        expect(call(resource: 'gadget', id: gadget.id)['widget']).to eq('id' => widget.id)
      end
    end

    it 'finds a record the model default scope hides, through MCP_BASE_SCOPE' do
      archived = create(:widget, status: :archived)

      expect(call(resource: 'widget', id: archived.id)['id']).to eq(archived.id)
    end

    it 'expands a HasMany inline' do
      create(:gadget, widget:)

      data = call(resource: 'widget', id: widget.id, fields: %w[id], expand: %w[gadgets])

      expect(data['gadgets']).to include('count' => 1)
      expect(data['gadgets']['items'].size).to eq(1)
    end

    it_behaves_like 'a tool reporting resource errors', verb: 'show', arguments: { id: 'any' }

    describe 'batch lookup' do
      let!(:other) { create(:widget) }

      it 'returns a columns/rows payload' do
        data = call(resource: 'widget', id: [widget.id, other.id], fields: %w[id name])

        expect(data['columns']).to eq(%w[url id name])
        expect(data['rows'].pluck(1)).to contain_exactly(widget.id, other.id)
      end

      it 'reports the ids it could not find inline' do
        data = call(resource: 'widget', id: [widget.id, SecureRandom.uuid], fields: %w[id])

        expect(data['rows'].last).to include('error' => 'Widget not found')
      end

      it 'loads the records in one query, and answers them in the order of the ids' do
        third = create(:widget)
        ids = [third.id, widget.id, other.id, widget.id]
        queries = []
        record = ->(*, payload) { queries << payload[:sql] if payload[:sql].include?('FROM "widgets"') }

        data = ActiveSupport::Notifications.subscribed(record, 'sql.active_record') do
          call(resource: 'widget', id: ids, fields: %w[id])
        end

        expect(data['rows'].pluck(1)).to eq(ids)
        expect(queries.size).to eq(1)
      end

      it 'finds a record by another way to write its id, and by its slug' do
        former_slugs = Class.new do
          def self.find(id) = Widget.find_by(slug: id) || raise(ActiveRecord::RecordNotFound)
        end
        Widget.define_singleton_method(:friendly) { former_slugs }

        rows = call(resource: 'widget', id: [widget.id.upcase, other.slug, 'nope'], fields: %w[id])['rows']

        expect(rows.first(2).pluck(1)).to eq([widget.id, other.id])
        expect(rows.last).to eq('id' => 'nope', 'error' => 'Widget not found')
      ensure
        Widget.singleton_class.remove_method(:friendly)
      end

      it 'does not find a record outside the scope the authorization adapter gives the admin' do
        Administrate::MCP.config.authorization = Class.new(Administrate::MCP::Authorization::Base) do
          def scope(_admin, relation) = relation.where.not(name: 'hidden')
        end.new
        other.update!(name: 'hidden')

        rows = call(resource: 'widget', id: [widget.id, other.id], fields: %w[id])['rows']

        expect(rows.first.last).to eq(widget.id)
        expect(rows.last).to include('error' => 'Widget not found')
      end

      it 'refuses more ids than the cap allows' do
        result = described_class.call(server_context:, resource: 'widget', id: Array.new(11) { SecureRandom.uuid })

        expect(result.content.first[:text]).to include('Too many ids')
      end
    end
  end
end
