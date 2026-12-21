# frozen_string_literal: true

RSpec.describe Administrate::MCP::Writes::JsonSchemaVariants do
  describe '.narrow' do
    let(:schema) do
      {
        definitions: {
          slug: {
            type: 'string'
          }
        },
        type: 'object',
        properties: {
          config: {
            type: 'object',
            oneOf: [
              { title: 'pack', properties: { template: { enum: [:pack] }, slug: { '$ref': '#/definitions/slug' } } },
              { title: 'lineup', properties: { template: { enum: [:lineup] }, score: { type: 'integer' } } }
            ]
          }
        }
      }
    end

    it 'keeps the variant the value picks' do
      narrowed = described_class.narrow(schema, { 'config' => { 'template' => 'lineup' } })

      expect(narrowed.dig('properties', 'config', 'oneOf')).to contain_exactly(include('title' => 'lineup'))
    end

    it 'keeps the definitions a picked variant refers to' do
      narrowed = described_class.narrow(schema, { config: { template: 'pack' } }.to_json)

      expect(narrowed.dig('properties', 'config', 'oneOf')).to contain_exactly(include('title' => 'pack'))
      expect(narrowed).to include('definitions')
    end

    it 'names the variants when the value picks none' do
      narrowed = described_class.narrow(schema, nil)

      expect(narrowed.dig('properties', 'config')).not_to include('oneOf')
      expect(narrowed.dig('properties', 'config', 'properties', 'template', 'enum')).to eq(%w[pack lineup])
      expect(narrowed.dig('properties', 'config', 'description')).to include('One of 2 variants, picked by template')
      expect(narrowed).not_to include('definitions')
    end

    it 'keeps the shared properties of a node when the value picks no variant' do
      shared = schema.deep_merge(properties: { config: { properties: { target: { type: 'integer' } } } })

      properties = described_class.narrow(shared, nil).dig('properties', 'config', 'properties')

      expect(properties).to include(
        'target' => {
          'type' => 'integer'
        },
        'template' => include('enum' => %w[pack lineup])
      )
    end

    it 'keeps a single variant whatever the value' do
      single = schema.deep_merge(properties: { config: { oneOf: schema.dig(:properties, :config, :oneOf).first(1) } })

      expect(described_class.narrow(single, nil).dig('properties', 'config', 'oneOf').size).to eq(1)
    end

    it 'leaves a oneOf without a property that picks a variant' do
      untagged = { oneOf: [{ type: 'string' }, { type: 'integer' }] }

      expect(described_class.narrow(untagged, nil)).to eq('oneOf' => [{ 'type' => 'string' }, { 'type' => 'integer' }])
    end
  end
end
