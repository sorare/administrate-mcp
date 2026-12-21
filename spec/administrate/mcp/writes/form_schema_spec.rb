# frozen_string_literal: true

RSpec.describe Administrate::MCP::Writes::FormSchema do
  describe '.for' do
    it 'leaves out an attribute whose schema raises for this record, and keeps the others' do
      Administrate::MCP.config.writes.register_field('MetadataField', schema: ->(field) { field.resource.author.name })

      schema = described_class.for(ArticleDashboard.new, Article.new)

      expect(schema[:properties].keys).to include('title', 'body')
      expect(schema[:properties]).not_to have_key('metadata')
    end
  end
end
