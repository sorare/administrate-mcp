# frozen_string_literal: true

RSpec.describe Administrate::MCP::Writes::JsonSchemaRefs do
  let(:picker) do
    {
      'type' => 'object',
      'title' => 'Item picker',
      'properties' => {
        'category' => {
          'type' => 'string',
          'enum' => Array.new(200) { |index| "category-#{index}" }
        }
      }
    }
  end
  let(:schema) do
    {
      'type' => 'object',
      'properties' => {
        'cards' => {
          'type' => 'array',
          'items' => picker
        },
        'by_appearance' => {
          'type' => 'object',
          'properties' => {
            'cards' => {
              'type' => 'array',
              'items' => picker
            }
          }
        },
        'title' => {
          'type' => 'string'
        }
      }
    }
  end

  it 'writes a repeated part once and points each copy to it' do
    deduped = described_class.dedupe(schema)

    expect(deduped.dig('properties', 'cards')).to eq('$ref' => '#/$defs/shared_1')
    expect(deduped.dig('properties', 'by_appearance', 'properties', 'cards')).to eq('$ref' => '#/$defs/shared_1')
    expect(deduped['$defs']['shared_1']).to eq('type' => 'array', 'items' => picker)
    expect(deduped.to_json.bytesize).to be < schema.to_json.bytesize / 1.5
  end

  def inline(node, defs)
    case node
    when Hash then inline_hash(node, defs)
    when Array then node.map { |child| inline(child, defs) }
    else node
    end
  end

  def inline_hash(node, defs)
    ref = node['$ref']&.delete_prefix('#/$defs/')
    return inline(defs[ref], defs) if ref && defs.key?(ref)

    node.except('$defs').transform_values { |child| inline(child, defs) }
  end

  it 'gives back the schema when every reference is inlined' do
    nested = schema.merge('definitions' => { 'again' => { 'type' => 'array', 'items' => picker } })
    deduped = described_class.dedupe(nested)

    expect(inline(deduped, deduped['$defs'])).to eq(nested)
    expect(deduped.to_json.bytesize).to be < nested.to_json.bytesize
  end

  it 'keeps a schema without a large repeated part as it is' do
    small = { 'properties' => { 'a' => { 'type' => 'string' }, 'b' => { 'type' => 'string' } } }

    expect(described_class.dedupe(small)).to eq(small)
  end

  it 'points to a repeated part only where a schema goes' do
    deduped = described_class.dedupe(schema)

    expect(deduped['properties'].keys).to eq(%w[cards by_appearance title])
    expect(deduped['$defs']['shared_1']['items']['properties'].keys).to eq(%w[category])
  end

  it 'writes a part repeated inside a repeated part once too' do
    nested = { 'type' => 'object', 'properties' => { 'a' => picker, 'b' => picker } }
    deduped = described_class.dedupe({ 'properties' => { 'x' => nested, 'y' => nested } })

    expect(deduped['$defs'].values.flat_map { |node| node.to_json.scan('"$ref"') }.size).to eq(2)
    expect(deduped['$defs'].size).to eq(2)
  end
end
