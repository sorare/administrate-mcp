# frozen_string_literal: true

RSpec.describe 'Data returned by an mcp_action' do
  let(:admin) { create(:admin, :full_access) }
  let(:gadget) { create(:gadget) }

  before { Administrate::MCP.config.actions.token_store = ActiveSupport::Cache::MemoryStore.new }

  def run_member(&block)
    declare_action(GadgetDashboard, :fix, block)
    run_action(resource: 'gadget', action: 'fix', id: gadget.id)
  end

  def run_collection(&block)
    declare_action(WidgetDashboard, :fix, block, on: :collection)
    run_action(resource: 'widget', action: 'fix')
  end

  def answer(result)
    JSON.parse(result.content.first[:text])
  end

  def failure_text(message)
    "The action reported a failure: #{message}. It may have done part of its work, so this preview_token is " \
      'spent: look the record up before previewing it again'
  end

  def success(...) = Administrate::MCP::ActionResult.success(...)

  def failure(...) = Administrate::MCP::ActionResult.failure(...)

  def returning(data) = Struct.new(:mcp_data).new(data)

  describe Administrate::MCP::ActionResult do
    it 'is built as a success or a failure' do
      expect(success).to have_attributes(success?: true, record: nil, data: nil)
      expect(success(record: gadget, data: { a: 1 }))
        .to have_attributes(success?: true, record: gadget, mcp_data: { a: 1 })
      expect(failure('Nope', data: { b: 2 })).to have_attributes(success?: false, error: 'Nope', mcp_data: { b: 2 })
      expect(failure).to have_attributes(success?: false, error: nil)
    end

    it 'cannot be built with new, where an error could read as a success' do
      expect { described_class.new(record: nil, data: nil, error: 'Nope', success: true) }.to raise_error(NoMethodError)
    end
  end

  context 'with a member action' do
    it 'adds the data of a Result to the response under data' do
      previous = gadget.label

      result = run_member do |record:, **|
        record.update!(label: 'Renamed')
        success(record:, data: { previous_label: previous })
      end

      expect(answer(result)).to eq(
        'status' => 'done', 'environment' => 'test', 'resource' => 'gadget', 'action' => 'fix',
        'record' => { 'id' => gadget.id, 'name' => 'Renamed' }, 'data' => { 'previous_label' => previous }
      )
      expect(JSON.parse(result.structured_content.to_json)).to eq(answer(result))
    end

    it 'adds the mcp_data of any result object that answers it' do
      report = returning({ created: 2, missing: %w[a b] })

      expect(answer(run_member { |**| report })).to include('data' => { 'created' => 2, 'missing' => %w[a b] })
    end

    it 'keeps a plain Hash out of the response' do
      expect(answer(run_member { |**| { secret: 'not for the client' } })).not_to have_key('data')
    end

    it 'still reports the record of a Result that has errors as an error' do
      result = run_member do |record:, **|
        record.errors.add(:label, :blank)
        success(record:, data: { ignored: true })
      end

      expect(result.error?).to be(true)
      expect(result.content.first[:text]).to eq(failure_text("Label can't be blank"))
    end

    it 'reports a failed Result with its message first, then its data as JSON text and structured content' do
      result = run_member { |**| failure('2 unknown slugs', data: { unknown: %w[x y] }) }

      message = failure_text('2 unknown slugs')
      expect(result.error?).to be(true)
      expect(result.content.first[:text]).to eq(message)
      expect(JSON.parse(result.content.second[:text])).to eq('error' => message, 'data' => { 'unknown' => %w[x y] })
      expect(result.structured_content).to eq(error: message, data: { 'unknown' => %w[x y] })
    end

    it 'reports a failed Result without data as a message alone' do
      result = run_member { |**| failure }

      expect(result.content.pluck(:text)).to eq([failure_text('fix failed')])
      expect(result.structured_content).to be_nil
    end

    it 'transcodes a String in another valid encoding to UTF-8' do
      data = { name: 'café'.encode(Encoding::ISO_8859_1) }

      expect(answer(run_member { |**| returning(data) })['data']).to eq('name' => 'café')
    end

    it 'encodes the checked copy, not the host object, so its own as_json never runs' do
      sneaky = Class.new(Hash) { def as_json(*) = { 'leaked' => 'secret' } }
      data = sneaky.new.merge!('a' => sneaky.new.merge!('b' => 1))

      expect(answer(run_member { |**| returning(data) })['data']).to eq('a' => { 'b' => 1 })
    end
  end

  context 'with a collection action' do
    it 'answers the Result record next to its data' do
      result = run_collection do |admin:, **|
        success(record: Widget.create!(name: 'Fresh', admin:), data: { warnings: [] })
      end

      widget = Widget.find_by!(name: 'Fresh')
      expect(answer(result)).to eq(
        'status' => 'done', 'environment' => 'test', 'resource' => 'widget', 'action' => 'fix',
        'record' => { 'id' => widget.id, 'name' => 'Fresh' }, 'data' => { 'warnings' => [] }
      )
    end

    it 'answers data without a record when the Result has none' do
      result = run_collection { |**| success(data: { url: 'https://example.com/dump.json', size: 3, ok: true, at: nil }) }

      expect(answer(result)).to eq(
        'status' => 'done', 'environment' => 'test', 'resource' => 'widget', 'action' => 'fix',
        'data' => { 'url' => 'https://example.com/dump.json', 'size' => 3, 'ok' => true, 'at' => nil }
      )
    end

    it 'refuses the unsaved record of a Result' do
      result = run_collection { |**| success(record: Widget.new(name: 'Never saved'), data: { a: 1 }) }

      expect(result.content.first[:text]).to eq(failure_text('fix failed'))
    end
  end

  describe 'data that cannot be returned' do
    {
      'a value that is not JSON' => [{ at: Time.utc(2026, 1, 1) }, 'data.at (Time) is not a JSON value'],
      'a nested value that is not JSON' => [{ report: { rows: [1, Object.new] } }, 'data.report.rows[1] (Object)'],
      'an instance of an anonymous class' => [{ row: Struct.new(:a).new(1) }, 'data.row (#<Class:'],
      'a key that is not a String or Symbol' => [{ 1 => 'one' }, 'data has a key (Integer) that is not a String'],
      'the same key as a String and a Symbol' => [{ a: 1, 'a' => 2 }, 'data has the key a twice'],
      'a float that is not finite' => [{ ratio: Float::NAN }, 'data.ratio is not a finite number'],
      'data that is not a Hash' => [%w[a b], 'data (Array) is not a Hash'],
      'a cycle' => [{}.tap { |hash| hash[:self] = hash }, 'is nested deeper than 32 levels'],
      'data nested too deep' => [(1..33).reduce('leaf') { |inner, _| { n: inner } }, 'data.n.n.n'],
      'a String that is not valid UTF-8' => [{ name: "caf\xC3" }, 'data.name is not valid UTF-8'],
      'binary bytes that have no UTF-8 form' => [{ raw: "\xFF".b }, 'data.raw cannot be converted to UTF-8'],
      'a key that is not valid UTF-8' => [{ "k\xC3" => 1 }, 'a key of data is not valid UTF-8']
    }.each do |label, (data, message)|
      it "reports #{label} as an error naming where it is, after the action ran" do
        result = run_member do |record:, **|
          record.update!(label: 'Renamed')
          returning(data)
        end

        expect(result.error?).to be(true)
        expect(result.content.first[:text]).to include('gadget#fix ran, but its data cannot be returned')
        expect(result.content.first[:text]).to include(message)
        expect(gadget.reload.label).to eq('Renamed')
      end
    end

    it 'checks the data of a failure too' do
      text = run_member { |**| failure('Nope', data: { at: Time.utc(2026, 1, 1) }) }.content.first[:text]

      expect(text).to include('data.at (Time) is not a JSON value')
    end
  end

  describe 'the size limit' do
    def run_rows = run_member { |**| success(data: { rows: Array.new(10) { 'x' * 10 } }) }

    it 'defaults to 32 KB' do
      expect(Administrate::MCP.config.action_data_max_bytes).to eq(32_768)
    end

    it 'refuses data whose JSON is larger than config.action_data_max_bytes' do
      Administrate::MCP.config.action_data_max_bytes = 139

      text = run_rows.content.first[:text]

      expect(text).to include('gadget#fix ran, but its data cannot be returned')
      expect(text).to include('is 140 bytes of JSON, over the 139-byte limit (config.action_data_max_bytes)')
    end

    it 'accepts data at the limit' do
      Administrate::MCP.config.action_data_max_bytes = 140

      expect(answer(run_rows)['data']['rows'].size).to eq(10)
    end

    it 'applies no limit when set to nil' do
      Administrate::MCP.config.action_data_max_bytes = nil

      expect(run_rows.error?).to be(false)
    end
  end
end
