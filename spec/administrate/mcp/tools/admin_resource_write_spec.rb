# frozen_string_literal: true

RSpec.describe Administrate::MCP::Tools::AdminResourceWrite do
  include ActiveSupport::Testing::TimeHelpers

  let(:admin) { create(:admin, :full_access) }
  let(:attributes) { { 'title' => 'Launch notes', 'body' => 'What changed', 'metadata' => { 'tags' => %w[launch] } } }

  before { Administrate::MCP.config.actions.token_store = ActiveSupport::Cache::MemoryStore.new }

  it 'tells clients it can overwrite data and reach outside the server, as the host controllers it runs do' do
    expect(described_class.annotations.to_h).to include(readOnlyHint: false, destructiveHint: true, openWorldHint: true)
  end

  def call_tool(admin: self.admin, scopes: ['write'], resource: 'article', **arguments)
    described_class.call(server_context: { admin:, scopes: }, resource:, **arguments)
  end

  def data_of(response)
    response.structured_content.then { |content| content[:data] || content }
  end

  def text_of(response)
    response.content.first[:text]
  end

  def token_for(**arguments)
    data_of(call_tool(**arguments))[:preview_token] || raise("No preview: #{text_of(call_tool(**arguments))}")
  end

  describe 'a create' do
    it 'previews the record the admin would create without creating it' do
      response = call_tool(attributes:)

      expect(response).not_to be_error
      expect(data_of(response)).to include(
        status: 'preview',
        instruction: start_with(Administrate::MCP::Writes::Invocation::CREATE_INSTRUCTION),
        expires_in_minutes: 30,
        read_back: include('title' => 'Launch notes', 'status' => 'draft', 'metadata' => { 'tags' => %w[launch] })
      )
      expect(Article.count).to eq(0)
    end

    it 'names the options of an enum given another value, which Rails refuses to assign' do
      response = call_tool(attributes: attributes.merge('status' => 'retired'))

      expect(response).to be_error
      expect(data_of(response)).to include(status: 'invalid', errors: ['status must be one of draft, published'])
    end

    it 'reads the form once per call, for a controller that parses its params in place' do
      allow_any_instance_of(Console::ArticlesController).to( # rubocop:disable RSpec/AnyInstance
        receive(:resource_params).and_wrap_original do |original|
          form = original.receiver.params[:article]
          raise TypeError, 'no implicit conversion of Hash into String' if form[:read]

          form[:read] = true
          original.call
        end
      )

      response = call_tool(attributes:)
      written = call_tool(attributes:, preview_token: data_of(response)[:preview_token])

      expect(data_of(response)).to include(status: 'preview')
      expect(data_of(written)).to include(status: 'created')
    end

    it 'logs the form of the preview and of the write with the parameters the host filters' do
      logged = []

      ActiveSupport::Notifications.subscribed(->(event) { logged << event.payload[:params] },
                                              'process_action.action_controller') do
        call_tool(attributes:, preview_token: token_for(attributes:))
      end

      expect(Article.last.body).to eq('What changed')
      expect(logged.pluck('article')).to match([include('title' => 'Launch notes', 'body' => '[FILTERED]')] * 2)
    end

    it 'logs the redirect of the write with the locations the host filters' do
      locations = []
      token = token_for(attributes:)

      ActiveSupport::Notifications.subscribed(->(event) { locations << event.payload[:location] },
                                              'redirect_to.action_controller') do
        expect(data_of(call_tool(attributes:, preview_token: token))).to include(status: 'created')
      end

      expect(locations).to eq(['[FILTERED]'])
    end

    it 'reads back the records the form assigns to an association' do
      widgets = create_list(:widget, 2)
      arguments = { attributes: attributes.merge('widget_ids' => widgets.map(&:id)) }

      read_backs = [call_tool(**arguments), call_tool(**arguments, preview_token: token_for(**arguments))]

      widget_ids = read_backs.map { |response| data_of(response)[:read_back]['widget_ids'] }
      expect(widget_ids).to all(eq(widgets.map(&:id).sort))
    end

    it 'creates the record through the admin controller with the token of the preview' do
      response = call_tool(attributes:, preview_token: token_for(attributes:))

      article = Article.sole
      expect(data_of(response)).to include(
        status: 'created', id: article.id, admin_url: "https://admin.example.com/admin/articles/#{article.id}"
      )
      expect(article).to have_attributes(title: 'Launch notes', metadata: { 'tags' => %w[launch] })
    end

    it 'tells the controller the request comes from the MCP, and a preview from a preview' do
      seen = []
      allow_any_instance_of(Console::ArticlesController).to receive(:refuse_restricted) do |controller| # rubocop:disable RSpec/AnyInstance
        seen << controller.request.env.slice('administrate_mcp.action', 'administrate_mcp.preview')
      end

      call_tool(attributes:, preview_token: token_for(attributes:))

      expect(seen).to eq([{ 'administrate_mcp.action' => true, 'administrate_mcp.preview' => true },
                          { 'administrate_mcp.action' => true }])
    end

    it 'writes once with a token' do
      token = token_for(attributes:)
      call_tool(attributes:, preview_token: token)

      response = call_tool(attributes:, preview_token: token)

      expect(text_of(response)).to eq(Administrate::MCP::Writes::PreviewToken::USED_ERROR)
      expect(Article.count).to eq(1)
    end

    it 'refuses the token of other arguments' do
      token = token_for(attributes:)

      response = call_tool(attributes: attributes.merge('title' => 'Other'), preview_token: token)

      expect(text_of(response)).to eq(Administrate::MCP::Writes::PreviewToken::INVALID_ERROR)
      expect(Article.count).to eq(0)
    end

    it 'refuses the token of another admin' do
      token = token_for(attributes:)

      response = call_tool(admin: create(:admin, :full_access), attributes:, preview_token: token)

      expect(text_of(response)).to eq(Administrate::MCP::Writes::PreviewToken::INVALID_ERROR)
    end

    it 'refuses an expired token' do
      token = token_for(attributes:)

      travel 31.minutes do
        expect(text_of(call_tool(attributes:, preview_token: token)))
          .to eq(Administrate::MCP::Writes::PreviewToken::INVALID_ERROR)
      end
    end

    it 'answers the errors of the admin with the schema of the attributes in error and every attribute name' do
      response = call_tool(attributes: { 'body' => 'No title' })

      expect(response).to be_error
      expect(data_of(response)).to include(
        status: 'invalid',
        errors: ["Title can't be blank"],
        attributes: %w[title body status metadata published_at author_id subject internal_note passcode widget_ids
                       subtitle],
        attributes_schema: { type: 'object', additionalProperties: false,
                             properties: { 'title' => { type: 'string' } } },
        instruction: Administrate::MCP::Writes::Invocation::PARTIAL_SCHEMA_INSTRUCTION
      )
    end

    it 'answers the schema of the given attributes when no error names one' do
      response = call_tool(admin: create(:admin, role: 'restricted'), attributes:)

      expect(data_of(response)[:attributes_schema][:properties].keys).to contain_exactly('title', 'body', 'metadata')
    end

    it 'answers the schema of every attribute of the form when given none' do
      response = call_tool(attributes: {})

      expect(data_of(response)).to include(errors: [Administrate::MCP::Writes::Invocation::NO_ATTRIBUTES_ERROR])
      expect(data_of(response)[:attributes_schema]).to eq(
        type: 'object',
        additionalProperties: false,
        properties: {
          'title' => { type: 'string' },
          'body' => { type: 'string' },
          'status' => { type: 'string', enum: %w[draft published] },
          'metadata' => MetadataField::SCHEMA,
          'published_at' => { type: 'string', description: 'ISO 8601, with a UTC offset' },
          'author_id' => { type: 'string' },
          'subject' => { type: 'string', description: 'The GlobalID of the record, such as gid://dummy/Model/<id>' },
          'internal_note' => { type: 'string' },
          'passcode' => { type: 'string' },
          'widget_ids' => { type: 'array' },
          'subtitle' => TranslationsField::SCHEMA
        }
      )
      expect(data_of(response)).not_to have_key(:instruction)
    end

    it 'refuses an attribute the admin form does not set' do
      response = call_tool(attributes: attributes.merge('author' => 'x', 'slug' => 'launch'))

      expect(data_of(response)[:errors])
        .to eq([format(Administrate::MCP::Writes::Invocation::OUTSIDE_ADMIN_FORM_ERROR, names: 'author, slug')])
    end

    it 'refuses to create the record live when it can wait in a draft' do
      response = call_tool(attributes: attributes.merge('status' => 'published'))

      expect(data_of(response)[:errors]).to eq(
        [format(Administrate::MCP::Writes::Invocation::DRAFT_STATE_ERROR, resource: 'article',
                                                                          attributes: 'status to "draft"')]
      )
    end

    it 'creates a record live when its form cannot set the state it would wait in' do
      arguments = { attributes: }

      call_tool(**arguments, preview_token: token_for(**arguments))

      expect(Article.sole).to have_attributes(live: true, status: 'draft')
    end

    it 'shows the attributes the MCP never reads as filtered' do
      read_back = data_of(call_tool(attributes: attributes.merge('internal_note' => 'n',
                                                                 'passcode' => 'p')))[:read_back]

      expect(read_back).to include('internal_note' => '[FILTERED]', 'passcode' => '[FILTERED]')
    end

    it 'posts a field whose form sends one input per key as a hash' do
      arguments = { attributes: attributes.merge('subtitle' => { 'en' => 'Notes', 'fr' => 'Notes de version' }) }

      call_tool(**arguments, preview_token: token_for(**arguments))

      expect(Article.sole.subtitle).to eq('en' => 'Notes', 'fr' => 'Notes de version')
    end

    it 'shows only the columns behind the attributes of the dashboard' do
      arguments = { attributes: }

      read_back = data_of(call_tool(**arguments, preview_token: token_for(**arguments)))[:read_back]

      expect(Article.sole.edit_token).to be_present
      expect(read_back).not_to include('edit_token')
    end

    it 'hides the attributes the MCP never reads from the audit of the call' do
      audited = []
      original = Administrate::MCP.config.on_tool_call
      Administrate::MCP.config.on_tool_call = ->(arguments:, **) { audited << arguments }

      call_tool(attributes: attributes.merge('passcode' => 'secret'))

      expect(audited.sole[:attributes]).to include('passcode' => '[FILTERED]', 'title' => 'Launch notes')
    ensure
      Administrate::MCP.config.on_tool_call = original
    end

    it 'refuses the GlobalID of a record of a class the polymorphic field does not take' do
      response = call_tool(attributes: attributes.merge('subject' => admin.to_global_id.to_s))

      expect(text_of(response)).to eq(format(Administrate::MCP::Writes::FormSubmission::POLYMORPHIC_CLASS_ERROR,
                                             name: 'subject', classes: 'Widget, Gadget'))
    end

    it 'keeps the token spent when the admin renders after saving' do
      token = token_for(attributes:)
      allow_any_instance_of(Console::ArticlesController).to receive(:redirect_to) do |controller| # rubocop:disable RSpec/AnyInstance
        controller.head(:ok)
      end

      call_tool(attributes:, preview_token: token)

      expect(text_of(call_tool(attributes:, preview_token: token)))
        .to eq(Administrate::MCP::Writes::PreviewToken::USED_ERROR)
    end

    it 'shows a time in every configured zone' do
      Administrate::MCP.config.writes.time_zones = { 'utc' => 'UTC', 'paris' => 'Europe/Paris' }

      read_back = data_of(call_tool(attributes: attributes.merge('published_at' => '2026-07-01T10:00:00Z')))[:read_back]

      expect(read_back['published_at']).to eq('utc' => '2026-07-01T10:00:00Z', 'paris' => '2026-07-01T12:00:00+02:00')
    end

    it 'posts a GlobalID for a polymorphic field' do
      widget = create(:widget)
      arguments = { attributes: attributes.merge('subject' => widget.to_global_id.to_s) }

      call_tool(**arguments, preview_token: token_for(**arguments))

      expect(Article.sole.subject).to eq(widget)
    end

    it 'leaves nothing behind when the preview fails after writing' do
      allow_any_instance_of(Article).to receive(:valid?).and_wrap_original do |original| # rubocop:disable RSpec/AnyInstance
        Gadget.create!(widget: create(:widget), label: 'written during the preview')
        original.call
      end

      call_tool(attributes:)

      expect(Gadget.count).to eq(0)
    end

    it 'lets the token write again when the admin saved nothing' do
      token = token_for(attributes:)
      allow_any_instance_of(Article).to receive(:save).and_return(false) # rubocop:disable RSpec/AnyInstance

      call_tool(attributes:, preview_token: token)
      allow_any_instance_of(Article).to receive(:save).and_call_original # rubocop:disable RSpec/AnyInstance

      expect(data_of(call_tool(attributes:, preview_token: token))).to include(status: 'created')
    end
  end

  describe 'an update' do
    let(:article) { create(:article, title: 'Draft notes') }

    it 'answers an alert on the show page with nothing changed as a failure, with the alert' do
      allow_any_instance_of(Console::ArticlesController).to( # rubocop:disable RSpec/AnyInstance
        receive(:update) do |controller|
          alert = 'The service refused it.'
          controller.redirect_to("/console/articles/#{controller.params[:id]}", alert:)
        end
      )
      arguments = { id: article.id, attributes: { 'title' => 'Renamed' } }

      response = call_tool(**arguments, preview_token: token_for(**arguments))

      expect(response).to be_error
      expect(text_of(response)).to start_with('The service refused it.')
      expect(data_of(response)).to include(status: 'invalid', errors: include('The service refused it.'))
      expect(article.reload.title).to eq('Draft notes')
    end

    it 'keeps an alert on the show page of a record that changed as a warning' do
      allow_any_instance_of(Console::ArticlesController).to( # rubocop:disable RSpec/AnyInstance
        receive(:update) do |controller|
          Article.find(controller.params[:id]).update!(title: 'Renamed')
          alert = 'Saved, but not indexed.'
          controller.redirect_to("/console/articles/#{controller.params[:id]}", alert:)
        end
      )
      arguments = { id: article.id, attributes: { 'title' => 'Renamed' } }

      response = call_tool(**arguments, preview_token: token_for(**arguments))

      expect(data_of(response)).to include(status: 'updated', warnings: ['Saved, but not indexed.'])
    end

    it 'shows the records an association gains or loses as their ids' do
      kept, dropped, added = create_list(:widget, 3)
      article.widgets = [kept, dropped]
      arguments = { id: article.id, attributes: { 'widget_ids' => [kept.id, added.id] } }

      changes = data_of(call_tool(**arguments))[:changes]
      written = data_of(call_tool(**arguments, preview_token: token_for(**arguments)))[:changes]

      expected = { 'widget_ids' => { before: [kept.id, dropped.id].sort, after: [kept.id, added.id].sort } }
      expect([changes, written]).to all(eq(expected))
    end

    it 'previews the records an association gains without assigning them' do
      widget = create(:widget)
      expect_any_instance_of(Article).not_to receive(:widget_ids=) # rubocop:disable RSpec/AnyInstance

      response = call_tool(id: article.id, attributes: { 'widget_ids' => [widget.id] })

      expect(data_of(response)[:changes]).to eq('widget_ids' => { before: [], after: [widget.id] })
    end

    it 'refuses a preview that writes to the database, and writes nothing' do
      article
      allow_any_instance_of(Article).to receive(:valid?) do # rubocop:disable RSpec/AnyInstance
        Widget.create!(name: 'Side effect')
        true
      end

      response = call_tool(id: article.id, attributes: { 'title' => 'Renamed' })

      expect(text_of(response)).to include(format(Administrate::MCP::Writes::FormSubmission::PREVIEW_WRITE_ERROR,
                                                  action: 'update'))
      expect(Widget.where(name: 'Side effect')).to be_empty
    end

    it 'refuses a preview that writes through another connection class' do
      stub_const('SecondaryRecord', Class.new(ApplicationRecord) { self.abstract_class = true })
      SecondaryRecord.connects_to(database: { writing: :primary })
      article
      allow_any_instance_of(Article).to receive(:valid?) do # rubocop:disable RSpec/AnyInstance
        SecondaryRecord.connection.execute('CREATE TEMPORARY TABLE preview_probe (id integer)')
        true
      end

      response = call_tool(id: article.id, attributes: { 'title' => 'Renamed' })

      expect(text_of(response)).to include(format(Administrate::MCP::Writes::FormSubmission::PREVIEW_WRITE_ERROR,
                                                  action: 'update'))
    ensure
      ActiveRecord::Base.connection_handler.remove_connection_pool('SecondaryRecord')
    end

    it 'finds the record through the base scope of its dashboard' do
      entry = Administrate::MCP::DashboardRegistry.find('article').dup
      entry.base_scope = -> { Article.where.not(id: article.id) }
      allow(Administrate::MCP::DashboardRegistry).to receive(:find).and_call_original
      allow(Administrate::MCP::DashboardRegistry).to receive(:find).with('article').and_return(entry)

      response = call_tool(id: article.id, attributes: { 'title' => 'Renamed' })

      expect(text_of(response)).to include("No article has the id #{article.id}")
      expect(article.reload.title).to eq('Draft notes')
    end

    it 'previews the changes without making them' do
      response = call_tool(id: article.id, attributes: { 'title' => 'Renamed' })

      expect(data_of(response)).to include(
        status: 'preview',
        instruction: start_with(Administrate::MCP::Writes::Invocation::UPDATE_INSTRUCTION),
        changes: { 'title' => { before: 'Draft notes', after: 'Renamed' } }
      )
      expect(article.reload.title).to eq('Draft notes')
    end

    it 'names the environment and the record in the preview and the result' do
      Administrate::MCP.config.actions.environment = 'staging'
      arguments = { id: article.id, attributes: { 'title' => 'Renamed' } }

      preview = data_of(call_tool(**arguments))
      written = data_of(call_tool(**arguments, preview_token: preview[:preview_token]))

      expect(preview).to include(environment: 'staging', record: { id: article.id, name: "Article ##{article.id}" },
                                 instruction: include(Administrate::MCP::Writes::Invocation::DATA_INSTRUCTION))
      expect(written).to include(environment: 'staging', record: { id: article.id, name: "Article ##{article.id}" })
    end

    it 'previews a change the call did not ask for apart, and asks to point it out' do
      allow_any_instance_of(Console::ArticlesController).to( # rubocop:disable RSpec/AnyInstance
        receive(:resource_params) do |controller|
          controller.params.require(:article).permit(:title).merge(body: '')
        end
      )
      article.update!(body: 'Long text')
      arguments = { id: article.id, attributes: { 'title' => 'Renamed' } }

      data = data_of(call_tool(**arguments))

      expect(data).to include(
        changes: { 'title' => { before: 'Draft notes', after: 'Renamed' } },
        unrequested_changes: { 'body' => { before: 'Long text', after: '' } },
        instruction: include(Administrate::MCP::Writes::Invocation::UNREQUESTED_CHANGES_INSTRUCTION)
      )
      expect(data_of(call_tool(**arguments, preview_token: data[:preview_token]))).to include(
        status: 'updated', unrequested_changes: { 'body' => { before: 'Long text', after: '' } }
      )
    end

    it 'counts the columns of a polymorphic attribute it was given as requested changes' do
      widget = create(:widget)

      data = data_of(call_tool(id: article.id, attributes: { 'subject' => widget.to_global_id.to_s }))

      expect(data[:changes].keys).to contain_exactly('subject_id', 'subject_type')
      expect(data).not_to have_key(:unrequested_changes)
    end

    it 'counts an association it was given by ids as a requested change' do
      widget = create(:widget)

      data = data_of(call_tool(id: article.id, attributes: { 'widget_ids' => [widget.id] }))

      expect(data[:changes].keys).to eq(['widget_ids'])
      expect(data).not_to have_key(:unrequested_changes)
    end

    it 'updates the record through the admin controller with the token of the preview' do
      arguments = { id: article.id, attributes: { 'title' => 'Renamed' } }

      response = call_tool(**arguments, preview_token: token_for(**arguments))

      expect(data_of(response)).to include(status: 'updated', id: article.id,
                                           changes: include('title' => { before: 'Draft notes', after: 'Renamed' }))
      expect(article.reload.title).to eq('Renamed')
    end

    it 'asks to say that an update makes the record live' do
      response = call_tool(id: article.id, attributes: { 'status' => 'published' })

      expect(data_of(response)[:instruction])
        .to end_with(Administrate::MCP::Writes::Invocation::GOES_LIVE_INSTRUCTION)
    end

    it 'refuses the token once the record changed' do
      arguments = { id: article.id, attributes: { 'title' => 'Renamed' } }
      token = token_for(**arguments)
      article.update!(body: 'Edited in the admin')

      expect(text_of(call_tool(**arguments, preview_token: token)))
        .to eq(Administrate::MCP::Writes::PreviewToken::STALE_ERROR)
      expect(article.reload.title).to eq('Draft notes')
    end

    it 'refuses attributes that change nothing' do
      response = call_tool(id: article.id, attributes: { 'title' => 'Draft notes' })

      expect(data_of(response)[:errors]).to eq([Administrate::MCP::Writes::Invocation::NO_CHANGE_ERROR])
    end

    it 'refuses an id no record has' do
      response = call_tool(id: SecureRandom.uuid, attributes: { 'title' => 'Renamed' })

      expect(text_of(response)).to start_with('No article has the id')
    end

    it 'shows a hidden attribute it changes as filtered' do
      response = call_tool(id: article.id, attributes: { 'internal_note' => 'secret plan' })

      expect(data_of(response)[:changes]).to eq('internal_note' => { before: '[FILTERED]', after: '[FILTERED]' })
    end
  end

  describe 'authorization' do
    it 'answers the refusal of the controller as a tool error' do
      response = call_tool(admin: create(:admin, role: 'viewer'), attributes:)

      expect(response).to be_error
      expect(text_of(response)).to eq('Your admin roles do not let you create this article')
      expect(Article.count).to eq(0)
    end

    it 'answers the alert of a controller that refuses by redirecting' do
      response = call_tool(admin: create(:admin, role: 'restricted'), attributes:)

      expect(data_of(response)[:errors]).to eq([Console::ArticlesController::REFUSED_ALERT])
      expect(Article.count).to eq(0)
    end

    it 'refuses what the authorization adapter refuses' do
      Administrate::MCP.config.authorization = Class.new(Administrate::MCP::Authorization::Base) do
        def authorized?(_admin, _target, action) = action != :create?
      end.new

      expect(text_of(call_tool(attributes:))).to eq('Your admin roles do not let you create this article')
    end

    it 'applies the default required roles' do
      Administrate::MCP.config.authorization = Administrate::MCP::Authorization::Base.new
      Administrate::MCP.config.default_required_roles = [:full_access]

      expect(text_of(call_tool(admin: create(:admin, role: 'editor'), attributes:)))
        .to include('Required roles: full_access')
    end

    it 'needs the write scope' do
      expect(text_of(call_tool(scopes: [], attributes:))).to include('Missing required scope(s): write')
    end

    it 'never writes the admin class' do
      response = call_tool(resource: 'admin', attributes: { 'role' => 'full_access' })

      expect(text_of(response))
        .to eq(format(Administrate::MCP::Writes::Resource::REJECTED_ERROR, name: 'admin'))
    end

    it 'never writes a model the host rejects' do
      Administrate::MCP.config.writes.rejected_models = ['Article']

      expect(text_of(call_tool(attributes:))).to include('which the MCP never writes')
    end

    context 'with a record of a rejected subclass' do
      around do |example|
        Article.inheritance_column = 'edit_token'
        example.run
      ensure
        Article.inheritance_column = 'type'
      end

      before do
        stub_const('RestrictedArticle', Class.new(Article))
        Administrate::MCP.config.writes.rejected_models = ['RestrictedArticle']
      end

      it 'never writes it through the dashboard of its parent class' do
        article = RestrictedArticle.create!(title: 'Restricted')

        response = call_tool(id: article.id, attributes: { 'title' => 'Renamed' })

        expect(response).to be_error
        expect(text_of(response))
          .to eq(format(Administrate::MCP::Writes::Resource::REJECTED_ERROR, name: 'restricted_article'))
      end

      it 'still writes a record of the parent class' do
        article = create(:article, edit_token: 'Article')
        arguments = { id: article.id, attributes: { 'title' => 'Renamed' } }

        call_tool(**arguments, preview_token: token_for(**arguments))

        expect(article.reload.title).to eq('Renamed')
      end

      context 'when the form of the parent class sets the type' do
        let(:refusal) { format(Administrate::MCP::Writes::Resource::REJECTED_ERROR, name: 'restricted_article') }
        let(:article) { create(:article, edit_token: 'Article') }
        let(:creation) { { attributes: { 'title' => 'New', 'edit_token' => 'RestrictedArticle' } } }
        let(:conversion) { { id: article.id, attributes: { 'edit_token' => 'RestrictedArticle' } } }

        before do
          stub_const('FeaturedArticle', Class.new(Article))
          stub_const('ArticleDashboard::ATTRIBUTE_TYPES',
                     ArticleDashboard::ATTRIBUTE_TYPES.merge(edit_token: Administrate::Field::String))
          stub_const('ArticleDashboard::FORM_ATTRIBUTES', [*ArticleDashboard::FORM_ATTRIBUTES, :edit_token])
        end

        def token_from_before_the_rejection(arguments)
          Administrate::MCP.config.writes.rejected_models = []
          token_for(**arguments).tap { Administrate::MCP.config.writes.rejected_models = ['RestrictedArticle'] }
        end

        def post_the_type_as_the_title
          stub_const('Console::ArticlesController', Class.new(Console::ArticlesController) do
            private

            def resource_params
              super.tap { |params| params[:edit_token] = params[:title] }
            end
          end)
        end

        it 'refuses to create one at the preview' do
          expect(text_of(call_tool(**creation))).to eq(refusal)
        end

        it 'refuses to turn a record into one at the preview' do
          expect(text_of(call_tool(**conversion))).to eq(refusal)
        end

        it 'refuses to create one at the write, and saves nothing' do
          response = call_tool(**creation, preview_token: token_from_before_the_rejection(creation))

          expect(text_of(response)).to eq(refusal)
          expect(Article.count).to eq(0)
        end

        it 'refuses to turn a record into one at the write, and saves nothing' do
          response = call_tool(**conversion, preview_token: token_from_before_the_rejection(conversion))

          expect(text_of(response)).to eq(refusal)
          expect(Article.find(article.id)).to be_an_instance_of(Article)
        end

        it 'refuses one whose type the controller takes from another attribute' do
          post_the_type_as_the_title
          arguments = { id: article.id, attributes: { 'title' => 'RestrictedArticle' } }

          expect(text_of(call_tool(**arguments))).to eq(refusal)
          expect(text_of(call_tool(**arguments, preview_token: token_from_before_the_rejection(arguments))))
            .to eq(refusal)
          expect(Article.find(article.id)).to be_an_instance_of(Article)
        end

        it 'refuses a new record that the controller builds as one' do
          stub_const('Console::ArticlesController', Class.new(Console::ArticlesController) do
            private

            def new_resource(params = {}) = RestrictedArticle.new(params)
          end)
          arguments = { attributes: { 'title' => 'New' } }

          expect(text_of(call_tool(**arguments, preview_token: token_from_before_the_rejection(arguments))))
            .to eq(refusal)
          expect(Article.count).to eq(0)
        end

        it 'still turns a record into one of a subclass that is not rejected' do
          arguments = { id: article.id, attributes: { 'edit_token' => 'FeaturedArticle' } }

          call_tool(**arguments, preview_token: token_for(**arguments))

          expect(Article.find(article.id)).to be_an_instance_of(FeaturedArticle)
        end

        it 'still previews the creation of a record of a subclass that is not rejected' do
          response = call_tool(attributes: { 'title' => 'New', 'edit_token' => 'FeaturedArticle' })

          expect(data_of(response)).to include(status: 'preview', read_back: include('edit_token' => 'FeaturedArticle'))
        end

        it 'reads the column as any other when the model does not use it for inheritance' do
          Article.inheritance_column = nil

          call_tool(**conversion, preview_token: token_for(**conversion))

          expect(article.reload.edit_token).to eq('RestrictedArticle')
        end

        it 'does not read an attribute named as the inheritance column when the table has no such column' do
          Article.inheritance_column = 'import_url'
          stub_const('ArticleDashboard::FORM_ATTRIBUTES', [*ArticleDashboard::FORM_ATTRIBUTES, :import_url])
          stub_const('ArticleDashboard::ATTRIBUTE_TYPES',
                     ArticleDashboard::ATTRIBUTE_TYPES.merge(import_url: Administrate::Field::String))
          arguments = { id: article.id, attributes: { 'title' => 'Renamed', 'import_url' => 'RestrictedArticle' } }

          call_tool(**arguments, preview_token: token_for(**arguments))

          expect(article.reload.title).to eq('Renamed')
        end
      end
    end

    it 'refuses a resource whose dashboard excludes the environment' do
      stub_const('ArticleDashboard::MCP_WRITE_EXCLUDED_ENVS', %w[test])

      expect(text_of(call_tool(attributes:)))
        .to eq(format(Administrate::MCP::Writes::Resource::EXCLUDED_ENV_ERROR, name: 'article', environment: 'test'))
    end

    it 'refuses an action the admin does not route' do
      response = call_tool(resource: 'gadget', attributes: { 'label' => 'New' })

      expect(text_of(response)).to eq(format(Administrate::MCP::Writes::Resource::NOT_ROUTED_ERROR,
                                             action: 'create', name: 'gadget'))
    end

    it 'does not find a record outside the scope the authorization adapter gives the admin' do
      article = create(:article)
      Administrate::MCP.config.authorization = Class.new(Administrate::MCP::Authorization::Base) do
        def scope(_admin, relation) = relation.none
      end.new

      response = call_tool(id: article.id, attributes: { 'title' => 'Renamed' })

      expect(text_of(response)).to eq(format(Administrate::MCP::Writes::Resource::NOT_FOUND_ERROR,
                                             resource: 'article', id: article.id))
    end

    it 'refuses a name that is no admin resource' do
      expect(text_of(call_tool(resource: 'nothing_at_all', attributes:))).to include('is not an admin resource')
    end
  end

  describe 'publication' do
    def tool_names(scopes)
      Administrate::MCP::ServerBuilder.built_in_tools(admin:, scopes:).map(&:name_value)
    end

    it 'is published to a caller with the write scope when writes are enabled' do
      expect(tool_names(['write'])).to include('admin_resource_write')
      expect(tool_names([])).not_to include('admin_resource_write')
    end

    it 'is not published when writes are disabled' do
      Administrate::MCP.config.writes.enabled = false

      expect(tool_names(['write'])).not_to include('admin_resource_write')
    end
  end
end
