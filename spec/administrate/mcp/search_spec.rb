# frozen_string_literal: true

RSpec.describe Administrate::MCP::Search do
  def search(query)
    described_class.new(Widget.all, WidgetDashboard.new, query).run
  end

  it 'compares the text of a column without padding it' do
    expect(search('idget').to_sql).not_to include('CHAR(')
  end

  it 'finds a term within the first 256 characters of a column, and none after' do
    within = create(:widget, name: "#{'a' * 250}needle")
    create(:widget, name: "#{'a' * 251}needle")

    expect(search('NEEDLE')).to eq([within])
  end

  it 'ignores the spaces a value ends with' do
    create(:widget, name: 'needle ')

    expect(search('needle_')).to be_empty
  end

  describe 'an exact search on a slug' do
    def exact(query)
      Administrate::MCP::FastSearch.new(Widget.all, WidgetDashboard.new, query).run
    end

    it 'finds a slug stored with capitals, as typed' do
      widget = create(:widget, slug: 'Upper-Slug')
      create(:widget, slug: 'Upper-Slug-2')

      expect(exact('Upper-Slug')).to eq([widget])
      expect(exact('Upper-S*g')).to eq([widget])
    end

    it 'finds a lowercase slug whatever the case of the term' do
      widget = create(:widget, slug: 'lower-slug')

      expect(exact('Lower-Slug')).to eq([widget])
      expect(exact('LOWER-S*')).to eq([widget])
    end
  end

  describe 'a uuid column' do
    let(:widget) { create(:widget) }
    let(:conditions) { %w[exact fuzzy].zip([Administrate::MCP::FastSearch, described_class]).to_h }

    before { stub_const('SearchedDashboard', dashboard_searching(:id)) }

    def dashboard_searching(*attributes)
      Class.new(Administrate::BaseDashboard) do
        const_set(:ATTRIBUTE_TYPES, attributes.index_with { Administrate::Field::String }.freeze)
      end
    end

    def run(kind, query)
      conditions.fetch(kind).new(Widget.all, SearchedDashboard.new, query).run
    end

    def sql_of(kind, query)
      run(kind, query).to_sql[/WHERE.*AND(.*)/m, 1].to_s
    end

    it 'is compared as a uuid, which its index serves, when the term is a complete one' do
      [widget.id, widget.id.upcase, "*#{widget.id}*"].each do |query|
        expect(run('exact', query)).to eq([widget]), query
        expect(sql_of('exact', query)).to include("\"id\" = '#{widget.id}'"), query
      end
      expect(run('fuzzy', widget.id)).to eq([widget])
      expect(sql_of('fuzzy', widget.id)).to include("\"id\" = '#{widget.id}'")
    end

    it 'still matches a part of a uuid as text' do
      part = widget.id[4, 12]

      expect(run('exact', "*#{part}*")).to eq([widget])
      expect(run('exact', "#{widget.id.first(18)}*")).to eq([widget])
      expect(run('fuzzy', part.upcase)).to eq([widget])
    end

    it 'answers no rows, without a query, for a term no uuid can hold' do
      widget
      terms = { 'exact' => ['zorglub', '*zorglub*', 'abc', 'abc def*'], 'fuzzy' => ['zorglub', '*abc*', 'abc def'] }

      terms.each do |kind, queries|
        queries.each { |query| expect(run(kind, query)).to be_null_relation, "#{kind} #{query}" }
      end
    end

    it 'leaves the other columns searched when no uuid can hold the term' do
      stub_const('SearchedDashboard', dashboard_searching(:id, :name))
      widget.update!(name: 'zorglub')

      expect(run('exact', 'zorglub')).to eq([widget])
      expect(run('fuzzy', 'orglu')).to eq([widget])
      expect(sql_of('fuzzy', 'orglu')).not_to include('"id"')
    end

    it 'is compared as a uuid on an associated table too' do
      searched_widget = Administrate::Field::BelongsTo.with_options(searchable: true, searchable_fields: %w[id name])
      stub_const('GadgetDashboard::ATTRIBUTE_TYPES', { widget: searched_widget })
      gadget = create(:gadget, widget:)
      create(:gadget)

      results = Administrate::MCP::FastSearch.new(Gadget.all, GadgetDashboard.new, widget.id).run

      expect(results).to eq([gadget])
      expect(results.to_sql).to include("\"widgets\".\"id\" = '#{widget.id}'")
    end

    it 'is not compared when the MCP hides it, on the dashboard or on the one of an association' do
      searched_widget = Administrate::Field::BelongsTo.with_options(searchable: true, searchable_fields: %w[id name])
      stub_const('GadgetDashboard::ATTRIBUTE_TYPES', { widget: searched_widget })
      stub_const('WidgetDashboard::MCP_SKIPPED_ATTRIBUTES', %i[id])
      create(:gadget, widget:)

      [Administrate::MCP::FastSearch, described_class].each do |search_class|
        [widget.id, "*#{widget.id}*", "#{widget.id.first(8)}*", widget.id.first(8)].each do |query|
          expect(search_class.new(Gadget.all, GadgetDashboard.new, query).run).to be_empty
          expect(search_class.new(Widget.all, WidgetDashboard.new, query).run).to be_empty
        end
      end
      expect(Administrate::MCP::FastSearch.new(Widget.all, WidgetDashboard.new, widget.id).run_on_primary_key).to be_nil
    end
  end
end
