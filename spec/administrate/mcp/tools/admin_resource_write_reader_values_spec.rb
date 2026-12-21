# frozen_string_literal: true

RSpec.describe Administrate::MCP::Tools::AdminResourceWrite do
  let(:admin) { create(:admin, :full_access) }
  let(:string) { Administrate::Field::String }
  let(:writes) { Administrate::MCP::Writes::Invocation }

  before { Administrate::MCP.config.actions.token_store = ActiveSupport::Cache::MemoryStore.new }

  def call_tool(**arguments)
    described_class.call(server_context: { admin:, scopes: ['write'] }, resource: 'article', **arguments)
  end

  def data_of(response)
    response.structured_content.then { |content| content[:data] || content }
  end

  def preview_and_write(**arguments)
    preview = data_of(call_tool(**arguments))
    [preview, data_of(call_tool(**arguments, preview_token: preview[:preview_token]))]
  end

  def add_to_form(*names)
    types = ArticleDashboard::ATTRIBUTE_TYPES.merge(names.index_with(string))
    stub_const('ArticleDashboard::ATTRIBUTE_TYPES', types)
    stub_const('ArticleDashboard::FORM_ATTRIBUTES', ArticleDashboard::FORM_ATTRIBUTES + names)
  end

  def rename_in_controller(from, to)
    allow_any_instance_of(Console::ArticlesController).to( # rubocop:disable RSpec/AnyInstance
      receive(:resource_params).and_wrap_original do |original|
        original.call.tap { |params| params[to] = params.delete(from) if params.key?(from) }
      end
    )
  end

  describe 'an attribute that is not a column of the record' do
    before { add_to_form(:audience) }

    it 'is shown by a create' do
      answers = preview_and_write(attributes: { 'title' => 'Notes', 'audience' => 'press' })

      expect(answers.pluck(:read_back)).to all(include('title' => 'Notes', 'audience' => 'press'))
      expect(answers.last[:status]).to eq('created')
    end

    it 'is shown by an update that sets nothing else' do
      article = create(:article, audience: 'staff')

      answers = preview_and_write(id: article.id, attributes: { 'audience' => 'press' })

      expect(answers.pluck(:changes)).to all(eq('audience' => { before: 'staff', after: 'press' }))
      expect(article.reload.audience).to eq('press')
    end

    it 'is shown by an update along with the columns it sets' do
      article = create(:article, title: 'Draft notes')

      answers = preview_and_write(id: article.id, attributes: { 'title' => 'Notes', 'audience' => 'press' })

      expect(answers.pluck(:changes)).to all(eq('title' => { before: 'Draft notes', after: 'Notes' },
                                                'audience' => { before: nil, after: 'press' }))
    end

    it 'is refused when it changes nothing' do
      article = create(:article, audience: 'press')

      response = call_tool(id: article.id, attributes: { 'audience' => 'press' })

      expect(data_of(response)[:errors]).to eq([writes::NO_CHANGE_ERROR])
    end

    it 'is filtered when the MCP never reads it' do
      stub_const('ArticleDashboard::MCP_SKIPPED_ATTRIBUTES', %i[audience])

      changes = data_of(call_tool(id: create(:article).id, attributes: { 'audience' => 'press' }))[:changes]

      expect(changes).to eq('audience' => { before: '[FILTERED]', after: '[FILTERED]' })
    end
  end

  it 'shows a rich text by its HTML' do
    rich_text = Class.new(ActiveRecord::Base) do # rubocop:disable Rails/ApplicationRecord
      self.table_name = 'articles'
      def body = Struct.new(:to_html).new("<p>#{title}</p>")
    end
    stub_const('ActionText::RichText', rich_text)
    add_to_form(:audience)
    allow_any_instance_of(Article).to receive(:audience) do |article| # rubocop:disable RSpec/AnyInstance
      rich_text.new(title: article.settings.to_h['audience'])
    end

    read_back = data_of(call_tool(attributes: { 'title' => 'Notes', 'audience' => 'press' }))[:read_back]

    expect(read_back['audience']).to eq('<p>press</p>')
  end

  describe 'an attribute the record does not show' do
    before { add_to_form(:import_url) }

    it 'is answered as given, apart' do
      arguments = { id: create(:article).id, attributes: { 'import_url' => 'https://example.com/a' } }

      answers = preview_and_write(**arguments)

      expect(answers).to all(include(changes: {}, not_read_back: { 'import_url' => 'https://example.com/a' },
                                     instruction: include(writes::NOT_READ_BACK_INSTRUCTION)))
    end

    it 'is filtered when the MCP never reads it' do
      stub_const('ArticleDashboard::MCP_SKIPPED_ATTRIBUTES', %i[import_url])

      data = data_of(call_tool(attributes: { 'title' => 'Notes', 'import_url' => 'https://example.com/a' }))

      expect(data[:not_read_back]).to eq('import_url' => '[FILTERED]')
    end

    it 'is answered as given when its reader answers records' do
      add_to_form(:reviewer)
      article = create(:article, author: admin)

      data = data_of(call_tool(id: article.id, attributes: { 'reviewer' => 'x' }))

      expect(data).to include(changes: {}, not_read_back: { 'reviewer' => 'x' })
    end
  end

  it 'does not show an object that is not plain data' do
    add_to_form(:audience)
    allow_any_instance_of(Article).to receive(:audience) do |article| # rubocop:disable RSpec/AnyInstance
      Struct.new(:record).new(article)
    end
    article = create(:article, internal_note: 'secret')

    response = call_tool(id: article.id, attributes: { 'audience' => 'press' })

    expect(data_of(response)).to include(changes: {}, not_read_back: { 'audience' => 'press' })
    expect(response.content.to_json).not_to include('secret')
  end

  it 'never writes through a reader during a preview' do
    add_to_form(:audience)
    allow_any_instance_of(Article).to receive(:audience) { create(:widget).name } # rubocop:disable RSpec/AnyInstance

    data = data_of(call_tool(attributes: { 'title' => 'Notes', 'audience' => 'press' }))

    expect(data[:not_read_back]).to eq('audience' => 'press')
    expect(Widget.count).to eq(0)
  end

  describe 'an attribute its controller posts under another name' do
    before do
      add_to_form(:headline)
      rename_in_controller(:headline, :title)
    end

    it 'is accepted by a create, and shown' do
      answers = preview_and_write(attributes: { 'headline' => 'Launch' })

      expect(answers.pluck(:read_back)).to all(include('headline' => 'Launch', 'title' => 'Launch'))
      expect(Article.sole.title).to eq('Launch')
    end

    it 'is accepted by an update, and shown' do
      article = create(:article, title: 'Draft notes')

      answers = preview_and_write(id: article.id, attributes: { 'headline' => 'Launch' })

      expect(answers.pluck(:changes)).to all(include('headline' => { before: 'Draft notes', after: 'Launch' }))
    end
  end

  it 'accepts a hash the controller posts under another name when the record completes it' do
    add_to_form(:headline)
    rename_in_controller(:headline, :title)
    allow_any_instance_of(Article).to receive(:headline).and_return({ eur: 5, version: 2 }) # rubocop:disable RSpec/AnyInstance
    allow_any_instance_of(Console::ArticlesController).to( # rubocop:disable RSpec/AnyInstance
      receive(:resource_params).and_return(ActionController::Parameters.new(title: 'Launch').permit!)
    )

    read_back = data_of(call_tool(attributes: { 'headline' => { 'eur' => 5 } }))[:read_back]

    expect(read_back['headline']).to eq('eur' => 5, 'version' => 2)
  end

  it 'refuses to create the record live through an attribute posted under another name' do
    add_to_form(:headline)
    stub_const('ArticleDashboard::FORM_ATTRIBUTES', %i[title headline])
    rename_in_controller(:headline, :status)
    allow_any_instance_of(Article).to receive(:headline, &:status) # rubocop:disable RSpec/AnyInstance

    response = call_tool(attributes: { 'title' => 'Notes', 'headline' => 'published' })

    expect(data_of(response)[:errors])
      .to eq([format(writes::DRAFT_STATE_ERROR, resource: 'article', attributes: 'status to "draft"')])
  end

  it 'refuses a dropped attribute that the record sets to another value' do
    add_to_form(:headline)
    allow_any_instance_of(Console::ArticlesController).to( # rubocop:disable RSpec/AnyInstance
      receive(:resource_params).and_wrap_original { |original| original.call.except(:headline) }
    )

    response = call_tool(attributes: { 'title' => 'Notes', 'headline' => 'Launch' })

    expect(data_of(response)[:errors]).to eq([format(writes::OUTSIDE_ADMIN_FORM_ERROR, names: 'headline')])
  end

  it 'refuses an attribute of the form its controller drops' do
    allow_any_instance_of(Console::ArticlesController).to( # rubocop:disable RSpec/AnyInstance
      receive(:resource_params).and_wrap_original { |original| original.call.except(:body) }
    )

    response = call_tool(id: create(:article).id, attributes: { 'title' => 'Notes', 'body' => 'Text' })

    expect(data_of(response)[:errors]).to eq([format(writes::OUTSIDE_ADMIN_FORM_ERROR, names: 'body')])
  end

  it 'refuses to create the record live when only the new form sets its state' do
    stub_const('ArticleDashboard::FORM_ATTRIBUTES', %i[title])
    stub_const('ArticleDashboard::FORM_ATTRIBUTES_NEW', %i[title status])

    response = call_tool(attributes: { 'title' => 'Notes', 'status' => 'published' })

    expect(data_of(response)[:errors])
      .to eq([format(writes::DRAFT_STATE_ERROR, resource: 'article', attributes: 'status to "draft"')])
  end

  it 'asks to say that a create or an update sets the date the record goes live' do
    attributes = { 'title' => 'Notes', 'published_at' => '2027-01-01T10:00:00Z' }

    answers = [call_tool(attributes:), call_tool(id: create(:article).id, attributes:)]

    expect(answers.map { |answer| data_of(answer)[:instruction] }).to all(include(writes::LIVE_DATE_INSTRUCTION))
  end
end
