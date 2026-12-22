# frozen_string_literal: true

RSpec.describe Administrate::MCP::Tools::AdminResourceList do
  let(:admin) { create(:admin, :full_access) }
  let(:server_context) { { admin: } }

  def call(**args)
    JSON.parse(described_class.call(server_context:, **args).content.first[:text])
  end

  describe '.call' do
    before { create_list(:widget, 3) }

    it 'returns columns, rows and pagination meta' do
      data = call(resource: 'widget')

      expect(data['columns']).to eq(%w[url id name status])
      expect(data['rows'].size).to eq(3)
      expect(data['meta']).to include('page' => 1, 'per_page' => 10, 'total_count' => 3, 'total_pages' => 1)
    end

    it 'caps per_page at the maximum' do
      expect(call(resource: 'widget', per_page: 500)['meta']['per_page']).to eq(described_class::MAX_PER_PAGE)
    end

    it 'honours the MCP_BASE_SCOPE, which sees rows the model default scope hides' do
      create(:widget, status: :archived)

      expect(call(resource: 'widget')['meta']['total_count']).to eq(4)
    end

    it 'lists only the records the authorization adapter scopes the admin to' do
      kept = Widget.first
      Administrate::MCP.config.authorization = Class.new(Administrate::MCP::Authorization::Base) do
        define_method(:scope) { |_admin, relation| relation.where(id: kept.id) }
      end.new

      data = call(resource: 'widget')

      expect(data['meta']['total_count']).to eq(1)
      expect(data['rows'].pluck(1)).to eq([kept.id])
    end

    it 'restricts the columns to the requested fields' do
      expect(call(resource: 'widget', fields: %w[id name])['columns']).to eq(%w[url id name])
    end

    it 'rejects an unknown field' do
      result = described_class.call(server_context:, resource: 'widget', fields: %w[nope])

      expect(result.content.first[:text]).to include('Unknown fields: nope')
    end

    it 'answers that the query took too long when the database cancels it' do
      Administrate::MCP.config.authorization = Class.new(Administrate::MCP::Authorization::Base) do
        def scope(_admin, relation) = relation.where('pg_sleep(1) IS NOT NULL')
      end.new

      result = nil
      ActiveRecord::Base.transaction do
        ActiveRecord::Base.connection.execute('SET LOCAL statement_timeout = 20')
        result = described_class.call(server_context:, resource: 'widget')
        raise ActiveRecord::Rollback
      end

      expect(result).to be_error
      expect(result.content.first[:text]).to include('took too long', 'Do not retry')
    end

    it_behaves_like 'a tool reporting resource errors', verb: 'list'

    describe 'search' do
      def total_counts(resource, queries)
        queries.map { |query| call(resource:, query:)['meta']['total_count'] }
      end

      it 'does not search an attribute the MCP never reads' do
        stub_const('WidgetDashboard::MCP_SKIPPED_ATTRIBUTES', %i[slug])
        Widget.first.update!(slug: 'zebra-4821')

        ['zebra-4821', 'zebra-4*', 'zebra-4'].each do |query|
          expect(call(resource: 'widget', query:)['meta']['total_count']).to eq(0), query
        end
      end

      it 'finds nothing when the MCP reads none of the searchable attributes' do
        stub_const('WidgetDashboard::MCP_SKIPPED_ATTRIBUTES', WidgetDashboard.new.search_attributes)

        expect(call(resource: 'widget', query: 'zebra-4821')['meta']['total_count']).to eq(0)
      end

      it 'does not search an attribute whose field class the MCP never reads' do
        stub_const('SecretField', Class.new(Administrate::Field::String))
        Administrate::MCP.config.skip_field('SecretField')
        stub_const('WidgetDashboard::ATTRIBUTE_TYPES', WidgetDashboard::ATTRIBUTE_TYPES.merge(slug: SecretField))
        Widget.first.update!(slug: 'zebra-4821')

        expect(total_counts('widget', %w[zebra-4821 zebra-4* zebra-4])).to all(eq(0))
        expect(total_counts('widget', [Widget.first.name])).to eq([1])
      end

      it 'searches the attributes the dashboard chooses, without those the MCP never reads' do
        stub_const('WidgetDashboard::MCP_SKIPPED_ATTRIBUTES', %i[slug])
        WidgetDashboard.define_method(:search_attributes) { %i[slug name] }
        widget = create(:widget, name: 'giraffe', slug: 'zebra-4821')

        expect(total_counts('widget', ['giraffe', 'zebra-4821', widget.id])).to eq([1, 0, 0])
      ensure
        WidgetDashboard.remove_method(:search_attributes)
      end

      context 'with an association the dashboard searches' do
        before do
          stub_const('GadgetDashboard::ATTRIBUTE_TYPES', GadgetDashboard::ATTRIBUTE_TYPES.merge(
                                                           widget: Administrate::Field::BelongsTo.with_options(
                                                             searchable: true, searchable_fields: %w[name slug]
                                                           )
                                                         ))
          create(:gadget, label: 'collar', widget: create(:widget, name: 'giraffe', slug: 'zebra-4821'))
        end

        it 'searches the fields of the associated record' do
          expect(total_counts('gadget', %w[giraffe zebra-4821 collar])).to all(eq(1))
        end

        it 'does not search a field the associated dashboard hides by name' do
          stub_const('WidgetDashboard::MCP_SKIPPED_ATTRIBUTES', %i[slug])

          expect(total_counts('gadget', %w[giraffe collar])).to all(eq(1))
          expect(total_counts('gadget', %w[zebra-4821 zebra-4* zebra-4])).to all(eq(0))
        end

        it 'does not search a field the associated dashboard hides by field class' do
          stub_const('WidgetDashboard::ATTRIBUTE_TYPES',
                     WidgetDashboard::ATTRIBUTE_TYPES.merge(slug: Administrate::Field::Password))

          expect(total_counts('gadget', %w[giraffe collar])).to all(eq(1))
          expect(total_counts('gadget', %w[zebra-4821 zebra-4* zebra-4])).to all(eq(0))
        end

        it 'still searches the other attributes when the associated dashboard hides every field' do
          stub_const('WidgetDashboard::MCP_SKIPPED_ATTRIBUTES', %i[name slug])

          expect(total_counts('gadget', %w[collar colla giraffe])).to eq([1, 1, 0])
        end

        it 'does not search an association whose dashboard sets MCP_EXPOSED to false' do
          stub_const('WidgetDashboard::MCP_EXPOSED', false)
          Administrate::MCP::DashboardRegistry.reset!

          expect(total_counts('gadget', %w[collar giraffe giraf zebra-4*])).to eq([1, 0, 0, 0])
        ensure
          Administrate::MCP::DashboardRegistry.reset!
        end
      end

      it 'matches an exact slug' do
        widget = Widget.first

        expect(call(resource: 'widget', query: widget.slug)['meta']['total_count']).to eq(1)
      end

      it 'returns an empty page rather than erroring when the term is not a uuid' do
        data = call(resource: 'widget', query: 'zorglub')

        expect(data['meta']['total_count']).to eq(0)
        expect(data['rows']).to eq([])
      end

      it 'matches an exact id, which is a uuid column' do
        widget = Widget.first

        expect(call(resource: 'widget', query: widget.id)['meta']['total_count']).to eq(1)
      end

      describe 'a complete uuid' do
        let(:widget) { Widget.first }

        def queries_of(...)
          queries = []
          record = ->(*, payload) { queries << payload[:sql] if payload[:sql].include?('FROM "widgets"') }
          ActiveSupport::Notifications.subscribed(record, 'sql.active_record') { call(...) }
          queries
        end

        it 'is looked up by the primary key alone when a record has it' do
          expect(queries_of(resource: 'widget', query: widget.id)).to all(match(/WHERE "widgets"\."id" = \S+ LIMIT/))
        end

        it 'answers only the record it is the id of, not one that holds it in a text column' do
          Widget.last.update!(name: widget.id)

          data = call(resource: 'widget', query: widget.id)

          expect(data['rows'].pluck(1)).to eq([widget.id])
          expect(data['meta']).to include('match' => 'exact', 'total_count' => 1)
        end

        it 'finds the records that hold it in a text column when it is the id of none' do
          uuid = SecureRandom.uuid
          Widget.last.update!(name: uuid)

          expect(call(resource: 'widget', query: uuid)['meta']).to include('match' => 'exact', 'total_count' => 1)
        end

        it 'finds every record that contains it when the query asks for it with a wildcard' do
          Widget.where.not(id: widget.id).first.update!(name: "copy of #{widget.id}")

          expect(call(resource: 'widget', query: "*#{widget.id}*")['meta']['total_count']).to eq(2)
        end

        it 'finds no record outside the scope of the admin, nor one a filter leaves out' do
          Administrate::MCP.config.authorization = Class.new(Administrate::MCP::Authorization::Base) do
            def scope(_admin, relation) = relation.where.not(name: 'hidden')
          end.new
          widget.update!(status: :published)

          expect(call(resource: 'widget', query: "published:true #{widget.id}")['meta']['total_count']).to eq(1)
          expect(call(resource: 'widget', query: "named:other #{widget.id}")['meta']['total_count']).to eq(0)

          widget.update!(name: 'hidden')
          expect(call(resource: 'widget', query: widget.id)['meta']['total_count']).to eq(0)
        end

        it 'does not reveal an id the MCP never reads' do
          stub_const('WidgetDashboard::MCP_SKIPPED_ATTRIBUTES', %i[id])

          expect(call(resource: 'widget', query: widget.id)['meta']['total_count']).to eq(0)
        end

        it 'searches every column when another uuid column is searchable' do
          owned = create(:widget, admin: create(:admin, id: widget.id))
          stub_const('WidgetDashboard::ATTRIBUTE_TYPES', WidgetDashboard::ATTRIBUTE_TYPES.merge(
                                                           admin_id: Administrate::Field::String
                                                         ))

          expect(call(resource: 'widget', query: widget.id)['rows'].pluck(1)).to contain_exactly(widget.id, owned.id)
        end
      end

      it 'matches a wildcard' do
        expect(call(resource: 'widget', query: '*widget*')['meta']['total_count']).to eq(3)
      end

      it 'says the match was exact when the query found rows as given' do
        expect(call(resource: 'widget', query: Widget.first.slug)['meta']).to include('match' => 'exact')
      end

      it 'says the match was fuzzy when it found rows only by a partial match' do
        expect(call(resource: 'widget', query: 'idget')['meta']).to include('match' => 'fuzzy', 'total_count' => 3)
      end

      it 'decides between exact and fuzzy among the records the filters keep' do
        kept = Widget.first
        kept.update!(name: 'Blue widget', status: :published)
        create(:widget, name: 'blue')

        data = call(resource: 'widget', query: 'blue', filters: { 'published' => true })

        expect(data['rows'].pluck(1)).to eq([kept.id])
        expect(data['meta']).to include('match' => 'fuzzy', 'total_count' => 1)
        expect(call(resource: 'widget', query: 'blue')['meta']).to include('match' => 'exact', 'total_count' => 1)
      end

      it 'gives no match without a query' do
        expect(call(resource: 'widget')['meta']).not_to have_key('match')
      end
    end

    describe 'filters' do
      it 'applies a boolean dashboard filter' do
        Widget.first.update!(status: :published)

        expect(call(resource: 'widget', filters: { 'published' => true })['meta']['total_count']).to eq(1)
      end

      it 'refuses false for a filter that takes no value, rather than applying it' do
        Widget.first.update!(status: :published)

        result = described_class.call(server_context:, resource: 'widget', filters: { 'published' => false })

        expect(result).to be_error
        expect(result.content.first[:text])
          .to eq(format(Administrate::MCP::Tools::AdminResourceList::TOGGLE_FILTER_ERROR, name: 'published'))
      end

      it 'applies a value dashboard filter' do
        widget = Widget.first

        expect(call(resource: 'widget', filters: { 'named' => widget.name })['meta']['total_count']).to eq(1)
      end

      it 'applies a foreign key filter that no dashboard declares' do
        widget = Widget.first

        expect(call(resource: 'widget', filters: { 'admin_id' => widget.admin_id })['meta']['total_count']).to eq(1)
      end

      it 'rejects the foreign key filter of an association MCP_SKIPPED_ATTRIBUTES hides' do
        stub_const('ArticleDashboard::MCP_SKIPPED_ATTRIBUTES', %i[author subject])

        %w[author_id subject_id subject_type].each do |name|
          result = described_class.call(server_context:, resource: 'article', filters: { name => admin.id })

          expect(result.content.first[:text]).to include("Unknown filters: #{name}").and include('featured_widget_slug')
        end
      end

      it 'rejects a foreign key filter MCP_SKIPPED_ATTRIBUTES hides by its column' do
        stub_const('ArticleDashboard::MCP_SKIPPED_ATTRIBUTES', %i[author_id])

        result = described_class.call(server_context:, resource: 'article', filters: { 'author_id' => admin.id })

        expect(result.content.first[:text]).to include('Unknown filters: author_id')
      end

      it 'applies a filter the dashboard declares on the foreign key of an association it hides' do
        stub_const('ArticleDashboard::MCP_SKIPPED_ATTRIBUTES', %i[author])
        stub_const('ArticleDashboard::COLLECTION_FILTERS',
                   { 'author_id' => ->(scope, value) { scope.where(author_id: value) } })
        create(:article)
        create(:article, author: admin)

        data = call(resource: 'article', filters: { 'author_id' => admin.id })

        expect(data['meta']['total_count']).to eq(1)
      end

      it 'rejects an unknown filter' do
        result = described_class.call(server_context:, resource: 'widget', filters: { 'nope' => 1 })

        expect(result.content.first[:text]).to include('Unknown filters: nope')
      end

      context 'when the dashboard hides a filter from this admin' do
        before { WidgetDashboard.define_method(:hidden_filters) { %w[named admin_id] } }
        after { WidgetDashboard.remove_method(:hidden_filters) }

        it 'rejects the hidden dashboard filter as unknown' do
          result = described_class.call(server_context:, resource: 'widget', filters: { 'named' => 'x' })

          expect(result.content.first[:text]).to include('Unknown filters: named')
          expect(result.content.first[:text]).not_to include('named,')
        end

        it 'rejects a hidden foreign key filter' do
          result = described_class.call(server_context:, resource: 'widget', filters: { 'admin_id' => 1 })

          expect(result.content.first[:text]).to include('Unknown filters: admin_id')
        end

        it 'rejects the hidden filter written into the query' do
          result = described_class.call(server_context:, resource: 'widget', query: 'named:x')

          expect(result).to be_error
          expect(result.content.first[:text]).to include('Unknown filters: named')
        end

        it 'still applies a filter the dashboard does not hide' do
          Widget.first.update!(status: :published)

          expect(call(resource: 'widget', filters: { 'published' => true })['meta']['total_count']).to eq(1)
        end
      end
    end

    describe 'loading the associations' do
      before do
        Widget.find_each { |widget| widget.update!(admin: create(:admin)) }
        stub_const('WidgetDashboard::COLLECTION_ATTRIBUTES', %i[id name admin])
      end

      def admin_queries(**)
        queries = []
        record = ->(*, payload) { queries << payload[:sql] if payload[:sql].include?('FROM "admins"') }
        admin
        ActiveSupport::Notifications.subscribed(record, 'sql.active_record') { call(resource: 'widget', **) }
        queries.size
      end

      it 'loads those of the collection page in one query without fields' do
        expect(admin_queries).to eq(1)
      end

      it 'loads none for fields that need none' do
        expect(admin_queries(fields: %w[id name gadgets])).to eq(0)
      end

      it 'loads one only the fields ask for in one query' do
        stub_const('WidgetDashboard::COLLECTION_ATTRIBUTES', %i[id])

        expect(admin_queries(fields: %w[name admin])).to eq(1)
        expect(call(resource: 'widget', fields: %w[admin])['rows'].map { |row| row.last['id'] })
          .to match_array(Widget.pluck(:admin_id))
      end

      it 'keeps those of the collection page for a field that may read them' do
        Widget.define_method(:owner_email) { admin.email }
        stub_const('WidgetDashboard::ATTRIBUTE_TYPES',
                   WidgetDashboard::ATTRIBUTE_TYPES.merge(owner_email: Administrate::Field::String))
        stub_const('WidgetDashboard::SHOW_PAGE_ATTRIBUTES', %i[id owner_email])

        expect(admin_queries(fields: %w[owner_email])).to eq(1)
      ensure
        Widget.remove_method(:owner_email)
      end

      it 'keeps what the dashboard loads with an association' do
        WidgetDashboard.define_method(:collection_includes) { [{ admin: :widgets }, :gadgets] }
        relation = nil
        allow(described_class).to receive(:build_response).and_wrap_original do |build, records, *args, **options|
          relation = records
          build.call(records, *args, **options)
        end

        call(resource: 'widget', fields: %w[name admin])

        expect(relation.preload_values).to eq([{ admin: :widgets }, :admin])
      ensure
        WidgetDashboard.remove_method(:collection_includes)
      end

      it 'leaves alone a field named after no association' do
        Widget.define_method(:owner) { admin }
        stub_const('WidgetDashboard::ATTRIBUTE_TYPES',
                   WidgetDashboard::ATTRIBUTE_TYPES.merge(owner: Administrate::Field::BelongsTo))
        stub_const('WidgetDashboard::SHOW_PAGE_ATTRIBUTES', %i[id owner])

        expect(call(resource: 'widget', fields: %w[owner])['rows'].map { |row| row.last['id'] })
          .to match_array(Widget.pluck(:admin_id))
      ensure
        Widget.remove_method(:owner)
      end
    end

    describe 'sorting' do
      it 'sorts by a dashboard attribute' do
        names = call(resource: 'widget', sort: 'name', sort_direction: 'asc')['rows'].pluck(2)

        expect(names).to eq(names.sort)
      end

      describe 'records with the same value' do
        before do
          Widget.delete_all
          40.times { create(:widget, price: 5) }
        end

        def index_price(**)
          index =
            ActiveRecord::ConnectionAdapters::IndexDefinition.new('widgets', 'by_price', false, %w[price status], **)
          allow(Widget.connection_pool.schema_cache).to receive(:indexes).and_return([index])
        end

        def orders_of(**)
          queries = []
          record = ->(*, payload) { queries << payload[:sql][/ORDER BY (.*?) LIMIT/, 1] }
          ActiveSupport::Notifications.subscribed(record, 'sql.active_record') { call(resource: 'widget', **) }
          queries.compact
        end

        it 'come once each over the pages, by primary key' do
          pages = (1..5).map { |page| call(resource: 'widget', sort: 'price', page:, per_page: 9)['rows'].pluck(1) }

          expect(pages.flatten).to eq(Widget.order(id: :desc).ids)
        end

        it 'keep the order of an index that serves the sort, or of the primary key itself' do
          index_price(using: :btree)

          expect(orders_of(sort: 'price')).to eq(['"widgets"."price" DESC'])
          expect(orders_of(sort: 'status')).to eq(['"widgets"."status" DESC, "widgets"."id" DESC'])
          expect(orders_of(sort: 'id', sort_direction: 'asc')).to eq(['"widgets"."id" ASC'])
        end

        it 'come by primary key when the index cannot sort every row' do
          [{ using: :gin }, { using: :btree, where: 'price > 0' }, { using: :btree, valid: false },
           { using: :btree, orders: { price: 'DESC NULLS LAST' } },
           { using: :btree, opclasses: { price: :text_pattern_ops } }].each do |options|
            index_price(**options)

            expect(orders_of(sort: 'price')).to eq(['"widgets"."price" DESC, "widgets"."id" DESC'])
          end
        end

        it 'are not ordered by a primary key the MCP hides' do
          stub_const('WidgetDashboard::MCP_SKIPPED_ATTRIBUTES', %i[id])

          expect(orders_of(sort: 'price')).to eq(['"widgets"."price" DESC'])
        end

        it 'keep the order of the sort alone when the model has no single primary key' do
          allow(Widget).to receive(:primary_key).and_return(%w[id slug])

          expect(described_class.tie_breaker(Widget.all, WidgetDashboard.new, 'price', :desc)).to eq({})
        end
      end

      it 'rejects a sort on an attribute MCP_SKIPPED_ATTRIBUTES hides' do
        stub_const('WidgetDashboard::MCP_SKIPPED_ATTRIBUTES', %i[slug])

        result = described_class.call(server_context:, resource: 'widget', sort: 'slug')

        expect(result.content.first[:text]).to include('Unknown sort fields: slug')
      end

      it 'rejects a sort on an attribute whose field class the MCP never reads' do
        result = described_class.call(server_context:, resource: 'widget', sort: 'secret')

        expect(result.content.first[:text]).to include('Unknown sort fields: secret')
      end

      it 'rejects a sort on an encrypted attribute' do
        allow(Widget).to receive(:encrypted_attributes).and_return(Set[:slug])

        result = described_class.call(server_context:, resource: 'widget', sort: 'slug')

        expect(result.content.first[:text]).to include('Unknown sort fields: slug')
      end

      it 'rejects a sort on a jsonb column' do
        result = described_class.call(server_context:, resource: 'article', sort: 'metadata')

        expect(result.content.first[:text]).to include('Unknown sort fields: metadata')
      end

      it 'rejects an unknown sort field' do
        result = described_class.call(server_context:, resource: 'widget', sort: 'nope')

        expect(result.content.first[:text]).to include('Unknown sort fields: nope')
      end

      it 'rejects an attribute the database cannot sort by, such as an association' do
        result = described_class.call(server_context:, resource: 'widget', sort: 'gadgets')

        expect(result.content.first[:text]).to include('Unknown sort fields: gadgets').and include('name')
      end

      it 'sorts by an attribute the scope computes in its select' do
        Administrate::MCP.config.authorization = Class.new(Administrate::MCP::Authorization::Base) do
          def scope(_admin, relation) = relation.select('widgets.*', 'length(widgets.name) AS name_length')
        end.new
        stub_const('WidgetDashboard::ATTRIBUTE_TYPES',
                   WidgetDashboard::ATTRIBUTE_TYPES.merge(name_length: Administrate::Field::Number))
        stub_const('WidgetDashboard::SHOW_PAGE_ATTRIBUTES', %i[id name name_length])
        longest = create(:widget, name: 'a' * 60)

        expect(call(resource: 'widget', sort: 'name_length')['rows'].first).to include(longest.id)
      end

      it 'sorts a scope that computes a select and eager loads with a condition' do
        Administrate::MCP.config.authorization = Class.new(Administrate::MCP::Authorization::Base) do
          def scope(_admin, relation)
            relation.select('widgets.*', 'length(widgets.name) AS name_length')
                    .includes(:admin).where(admins: { email: 'owner@example.com' })
          end
        end.new
        owned = create(:widget, admin: create(:admin, email: 'owner@example.com'))

        expect(call(resource: 'widget', sort: 'name')['rows'].pluck(1)).to eq([owned.id])
      end

      it 'rejects a column of a type the database has no order for' do
        columns = Widget.columns.map { |column| column.name == 'slug' ? column.dup : column }
        allow(columns.find { |column| column.name == 'slug' }).to receive(:type).and_return(:json)
        allow(Widget).to receive(:columns).and_return(columns)

        result = described_class.call(server_context:, resource: 'widget', sort: 'slug')

        expect(result.content.first[:text]).to include('Unknown sort fields: slug')
      end
    end

    describe 'expansion' do
      it 'adds the expanded association to the columns' do
        widget = Widget.first
        create(:gadget, widget:)

        data = call(resource: 'widget', fields: %w[id], expand: %w[gadgets])

        expect(data['columns']).to eq(%w[url id gadgets])
      end

      it 'rejects more expansions than the cap allows' do
        result = described_class.call(server_context:, resource: 'widget', expand: %w[gadgets gadgets gadgets])

        expect(result.content.first[:text]).to include('Too many expansions')
      end

      it 'rejects an association that is not expandable' do
        result = described_class.call(server_context:, resource: 'widget', expand: %w[name])

        expect(result.content.first[:text]).to include('Unknown expandable associations: name')
      end
    end

    describe 'attributes outside the collection of a record the admin may not show' do
      let(:refused) { create(:widget, name: 'refused', slug: 'refused-slug') }
      let(:shown) { create(:widget, name: 'shown', slug: 'shown-slug') }
      let(:adapter) do
        Class.new(Administrate::MCP::Authorization::Base) do
          attr_reader :asked

          def authorized?(_admin, target, action)
            return true unless action == :show? && target.is_a?(Widget)

            (@asked ||= []) << target.id
            target.name != 'refused'
          end
        end.new
      end

      before do
        create(:gadget, widget: refused)
        create(:gadget, widget: shown)
        Administrate::MCP.config.authorization = adapter
      end

      def row(data, record) = data['columns'].zip(data['rows'].find { |values| values.include?(record.id) }).to_h

      it 'leaves them out of that row alone, and says so' do
        data = call(resource: 'widget', fields: %w[id name slug], sort: 'name')
        position = data['rows'].index { |values| values.include?(refused.id) }

        expect(row(data, refused)).to include('name' => 'refused', 'slug' => nil)
        expect(row(data, shown)).to include('slug' => 'shown-slug')
        expect(data['meta']['not_authorized']).to include('attributes' => %w[slug], 'rows' => [position])
      end

      it 'does not expand an association of that row' do
        data = call(resource: 'widget', expand: %w[gadgets])

        expect(row(data, refused)['gadgets']).to be_nil
        expect(row(data, shown)['gadgets']).to include('count' => 1, 'items' => [include('label')])
        expect(data['meta']['not_authorized']).to include('attributes' => %w[gadgets])
      end

      it 'keeps the count of an association the collection lists' do
        stub_const('WidgetDashboard::COLLECTION_ATTRIBUTES', %i[id name gadgets])

        expect(row(call(resource: 'widget', expand: %w[gadgets]), refused)['gadgets']).to eq('count' => 1)
      end

      it 'does not ask the adapter about each row for the attributes of the collection and the id' do
        stub_const('WidgetDashboard::COLLECTION_ATTRIBUTES', %i[name status])

        expect(call(resource: 'widget')['meta']).not_to have_key('not_authorized')
        expect(row(call(resource: 'widget', fields: %w[id name]), refused)).to include('name' => 'refused')
        expect(adapter.asked).to be_nil
      end

      it 'says nothing when the admin may show every row' do
        refused.update!(name: 'also shown')

        expect(call(resource: 'widget', fields: %w[slug])['meta']).not_to have_key('not_authorized')
      end
    end
  end
end
