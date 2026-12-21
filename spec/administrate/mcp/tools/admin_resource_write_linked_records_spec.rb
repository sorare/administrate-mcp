# frozen_string_literal: true

RSpec.describe Administrate::MCP::Tools::AdminResourceWrite do
  let(:admin) { create(:admin, :full_access) }
  let(:author) { create(:admin, email: 'author@example.com') }
  let(:attributes) { { 'title' => 'Launch notes' } }

  before { Administrate::MCP.config.actions.token_store = ActiveSupport::Cache::MemoryStore.new }

  def call_tool(admin: self.admin, resource: 'article', **arguments)
    described_class.call(server_context: { admin:, scopes: ['write'] }, resource:, **arguments)
  end

  def data_of(response)
    response.structured_content.then { |content| content[:data] || content }
  end

  def text_of(response)
    response.content.first[:text]
  end

  def token_for(**arguments)
    response = call_tool(**arguments)
    data_of(response)[:preview_token] || raise("No preview: #{text_of(response)}")
  end

  def refuse_listing(model_class)
    Administrate::MCP.config.authorization = Class.new(Administrate::MCP::Authorization::Base) do
      define_method(:authorized?) { |_admin, target, action| !(target == model_class && action == :index?) }
    end.new
  end

  describe 'a create' do
    it 'names the record a belongs_to points to in the preview and the result' do
      arguments = { attributes: attributes.merge('author_id' => author.id) }

      preview = data_of(call_tool(**arguments))
      written = data_of(call_tool(**arguments, preview_token: preview[:preview_token]))

      expect([preview, written].map { |data| data[:read_back]['author_id'] })
        .to all(eq(id: author.id, name: 'author@example.com'))
    end

    it 'names the record of a polymorphic belongs_to with its type' do
      widget = create(:widget, name: 'Blue widget')

      read_back = data_of(call_tool(attributes: attributes.merge('subject' => widget.to_global_id.to_s)))[:read_back]

      expect(read_back).to include('subject_id' => { type: 'Widget', id: widget.id, name: 'Blue widget' },
                                   'subject_type' => 'Widget')
    end

    it 'shows the bare id of a record that does not exist' do
      id = SecureRandom.uuid

      read_back = data_of(call_tool(attributes: attributes.merge('author_id' => id)))[:read_back]

      expect(read_back['author_id']).to eq(id)
    end

    it 'shows the bare id of a record the admin cannot list' do
      refuse_listing(Admin)

      read_back = data_of(call_tool(attributes: attributes.merge('author_id' => author.id)))[:read_back]

      expect(read_back['author_id']).to eq(author.id)
    end

    it 'shows the bare id of a record the admin cannot show' do
      hidden = author
      Administrate::MCP.config.authorization = Class.new(Administrate::MCP::Authorization::Base) do
        define_method(:authorized?) { |_admin, target, action| !(target == hidden && action == :show?) }
      end.new

      read_back = data_of(call_tool(attributes: attributes.merge('author_id' => author.id)))[:read_back]

      expect(read_back['author_id']).to eq(author.id)
    end

    it 'shows the bare id of a record outside the authorization scope of the admin' do
      Administrate::MCP.config.authorization = Class.new(Administrate::MCP::Authorization::Base) do
        define_method(:scope) { |_admin, relation| relation.klass == Admin ? relation.none : relation }
      end.new

      read_back = data_of(call_tool(attributes: attributes.merge('author_id' => author.id)))[:read_back]

      expect(read_back['author_id']).to eq(author.id)
    end

    it 'finds the record by the key the association declares' do
      widget = create(:widget, name: 'Blue widget', slug: 'blue')
      types = ArticleDashboard::ATTRIBUTE_TYPES.merge(featured_widget: Administrate::Field::BelongsTo)
      stub_const('ArticleDashboard::ATTRIBUTE_TYPES', types)
      stub_const('ArticleDashboard::FORM_ATTRIBUTES', %i[title featured_widget])

      read_back = data_of(call_tool(attributes: attributes.merge('featured_widget_slug' => widget.slug)))[:read_back]

      expect(read_back['featured_widget_slug']).to eq(id: 'blue', name: 'Blue widget')
    end

    it 'filters the key of an association the MCP never reads' do
      stub_const('ArticleDashboard::MCP_SKIPPED_ATTRIBUTES', %i[author subject widgets])
      article_attributes = attributes.merge('author_id' => author.id, 'widget_ids' => [create(:widget).id],
                                            'subject' => create(:widget).to_global_id.to_s)

      read_back = data_of(call_tool(attributes: article_attributes))[:read_back]

      expect(read_back).to include('author_id' => '[FILTERED]', 'subject_id' => '[FILTERED]',
                                   'widget_ids' => '[FILTERED]')
    end

    it 'shows the bare id when the dashboard cannot name the record' do
      allow_any_instance_of(AdminDashboard).to receive(:display_resource).and_raise(NoMethodError) # rubocop:disable RSpec/AnyInstance

      read_back = data_of(call_tool(attributes: attributes.merge('author_id' => author.id)))[:read_back]

      expect(read_back['author_id']).to eq(author.id)
    end

    it 'shows the bare id of a record outside the base scope of its dashboard' do
      widget = create(:widget)
      article_attributes = attributes.merge('subject' => widget.to_global_id.to_s)
      entry = Administrate::MCP::DashboardRegistry.registry['widget'].dup
      entry.base_scope = -> { Widget.none }
      allow(Administrate::MCP::DashboardRegistry).to receive(:registry).and_wrap_original do |original|
        original.call.merge('widget' => entry)
      end

      read_back = data_of(call_tool(attributes: article_attributes))[:read_back]

      expect(read_back['subject_id']).to eq(widget.id)
    end
  end

  describe 'an update' do
    let(:article) { create(:article, title: 'Draft notes', author:) }

    it 'names the records before and after a belongs_to changes' do
      editor = create(:admin, email: 'editor@example.com')
      arguments = { id: article.id, attributes: { 'author_id' => editor.id } }

      preview = data_of(call_tool(**arguments))
      written = data_of(call_tool(**arguments, preview_token: preview[:preview_token]))

      expected = { before: { id: author.id, name: 'author@example.com' },
                   after: { id: editor.id, name: 'editor@example.com' } }
      expect([preview, written].map { |data| data[:changes]['author_id'] }).to all(eq(expected))
    end

    it 'shows nil for a belongs_to that was not set' do
      article.update!(author: nil)

      changes = data_of(call_tool(id: article.id, attributes: { 'author_id' => author.id }))[:changes]

      expect(changes['author_id']).to eq(before: nil, after: { id: author.id, name: 'author@example.com' })
    end

    it 'shows the bare id of a record the admin cannot list' do
      refuse_listing(Admin)
      editor = create(:admin)

      changes = data_of(call_tool(id: article.id, attributes: { 'author_id' => editor.id }))[:changes]

      expect(changes['author_id']).to eq(before: author.id, after: editor.id)
    end

    it 'shows the bare id of a record that no longer exists' do
      id = SecureRandom.uuid
      article.update_columns(author_id: id) # rubocop:disable Rails/SkipsModelValidations

      changes = data_of(call_tool(id: article.id, attributes: { 'author_id' => author.id }))[:changes]

      expect(changes['author_id']).to eq(before: id, after: { id: author.id, name: 'author@example.com' })
    end

    it 'names each side of a polymorphic belongs_to with its own type, and a model without a dashboard by id' do
      unlisted = ArticleWidget.create!(article:, widget: create(:widget))
      article.update!(subject: unlisted)
      gadget = create(:gadget, label: 'Red gadget')

      changes = data_of(call_tool(id: article.id, attributes: { 'subject' => gadget.to_global_id.to_s }))[:changes]

      expect(changes).to eq(
        'subject_id' => { before: unlisted.id, after: { type: 'Gadget', id: gadget.id, name: 'Red gadget' } },
        'subject_type' => { before: 'ArticleWidget', after: 'Gadget' }
      )
    end

    it 'names the new record of a polymorphic belongs_to when only its type changes' do
      widget = create(:widget, name: 'Blue widget')
      gadget = create(:gadget, id: widget.id, label: 'Red gadget')
      article.update!(subject: widget)
      arguments = { id: article.id, attributes: { 'subject' => gadget.to_global_id.to_s } }

      preview = data_of(call_tool(**arguments))
      written = data_of(call_tool(**arguments, preview_token: preview[:preview_token]))

      expect([preview, written].pluck(:changes)).to all(
        include('subject_id' => { before: { type: 'Widget', id: widget.id, name: 'Blue widget' },
                                  after: { type: 'Gadget', id: gadget.id, name: 'Red gadget' } })
      )
    end
  end
end
