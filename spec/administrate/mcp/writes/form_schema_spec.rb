# frozen_string_literal: true

RSpec.describe Administrate::MCP::Writes::FormSchema do
  describe '.for' do
    it 'leaves out an attribute whose schema raises for this record, and keeps the others' do
      Administrate::MCP.config.writes.register_field('MetadataField', schema: ->(field) { field.resource.author.name })

      schema = described_class.for(ArticleDashboard.new, Article.new)

      expect(schema[:properties].keys).to include('title', 'body')
      expect(schema[:properties]).not_to have_key('metadata')
    end

    it 'reports the exception of an attribute it leaves out to on_error' do
      reported = []
      Administrate::MCP.config.on_error = ->(exception) { reported << exception }
      Administrate::MCP.config.writes.register_field('MetadataField', schema: ->(field) { field.resource.author.name })

      described_class.for(ArticleDashboard.new, Article.new)

      expect(reported).to contain_exactly(be_a(NoMethodError))
    end
  end

  describe '.for, on the size of the schema' do
    let(:shared_schema) do
      {
        'type' => 'object',
        'properties' => { 'tag' => { '$ref' => '#/definitions/tag' } },
        'definitions' => { 'tag' => { 'type' => 'string', 'description' => 'A tag.' } }
      }
    end

    it 'writes the definitions two attributes share once, at the root' do
      %w[MetadataField TranslationsField].each do |field|
        Administrate::MCP.config.writes.register_field(field, schema: ->(_field) { shared_schema })
      end

      schema = described_class.for(ArticleDashboard.new, Article.new)

      expect(schema['definitions']).to eq('tag' => { 'type' => 'string', 'description' => 'A tag.' })
      expect(schema[:properties].values_at('metadata', 'subtitle'))
        .to all(eq('type' => 'object', 'properties' => { 'tag' => { '$ref' => '#/definitions/tag' } }))
    end

    it 'leaves the definitions of one attribute inside it' do
      Administrate::MCP.config.writes.register_field('MetadataField', schema: ->(_field) { shared_schema })

      schema = described_class.for(ArticleDashboard.new, Article.new)

      expect(schema).not_to have_key('definitions')
      expect(schema[:properties]['metadata']).to include('$id' => 'metadata.schema.json', 'definitions' => be_present)
    end

    it 'keeps a select whatever its size by default' do
      expect(described_class.for(ArticleDashboard.new, Article.new)[:properties]['status'])
        .to eq(type: 'string', enum: %w[draft published])
    end

    it 'replaces an enum longer than max_enum_values by a string with the configured note' do
      Administrate::MCP.config.writes.max_enum_values = 1
      Administrate::MCP.config.writes.enum_note = 'One of %<count>d statuses: look them up with admin_resource_list.'

      expect(described_class.for(ArticleDashboard.new, Article.new)[:properties]['status'])
        .to eq(type: 'string', description: 'One of 2 statuses: look them up with admin_resource_list.')
    end

    it 'caps the enums inside a registered schema, keeping their description' do
      Administrate::MCP.config.writes.max_enum_values = 2
      Administrate::MCP.config.writes.register_field('MetadataField', schema: lambda do |_field|
        { 'type' => 'object',
          'properties' => { 'tag' => { 'description' => 'The tag.', 'enum' => %w[a b c] } } }
      end)

      tag = described_class.for(ArticleDashboard.new, Article.new)[:properties]['metadata']['properties']['tag']

      expect(tag).to eq('type' => 'string', 'description' => "The tag. #{format(
        Administrate::MCP::WritesConfiguration::ENUM_NOTE, count: 3
      )}")
    end

    it 'turns the enum_titles of a kept enum into oneOf consts with titles' do
      Administrate::MCP.config.writes.register_field('MetadataField', schema: lambda do |_field|
        { 'type' => 'string', 'enum' => %w[a b], 'options' => { 'enum_titles' => %w[Alpha Beta] } }
      end)

      expect(described_class.for(ArticleDashboard.new, Article.new)[:properties]['metadata']).to eq(
        'type' => 'string', 'oneOf' => [{ 'const' => 'a', 'title' => 'Alpha' }, { 'const' => 'b', 'title' => 'Beta' }]
      )
    end
  end
end
