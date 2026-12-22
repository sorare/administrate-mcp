# frozen_string_literal: true

RSpec.describe 'the Sidekiq tools' do
  let(:admin) { create(:admin, :full_access) }
  let(:server_context) { { admin: } }

  describe Administrate::MCP::Tools::SidekiqRetries do
    let(:retry_set) { instance_double(Sidekiq::RetrySet, size: 2, first: []) }

    before { allow(Sidekiq::RetrySet).to receive(:new).and_return(retry_set) }

    it 'returns the retry queue size' do
      data = JSON.parse(described_class.call(server_context:).content.first[:text])

      expect(data).to eq('total_size' => 2)
    end

    it 'loads the Sidekiq API, which requiring sidekiq alone does not' do
      allow(described_class).to receive(:require).and_call_original

      described_class.call(server_context:)

      expect(described_class).to have_received(:require).with('sidekiq/api')
    end

    it 'returns the entries when asked' do
      data = JSON.parse(described_class.call(include_entries: true, server_context:).content.first[:text])

      expect(data).to eq('total_size' => 2, 'entries' => [])
    end

    {
      'the milliseconds Sidekiq 8 stores' => 1_767_268_800_000,
      'the fractional seconds earlier versions store' => 1_767_268_800.25
    }.each do |format, timestamp|
      it "names the job behind the Active Job wrapper and reads #{format}" do
        item = { 'class' => 'Sidekiq::ActiveJob::Wrapper', 'wrapped' => 'SyncWidgetJob', 'queue' => 'default',
                 'jid' => 'abc', 'failed_at' => timestamp, 'retried_at' => timestamp }
        entry = Sidekiq::SortedEntry.new(retry_set, 1_767_268_860, item.to_json)
        allow(retry_set).to receive(:first).and_return([entry])

        data = JSON.parse(described_class.call(include_entries: true, server_context:).content.first[:text])

        expect(data['entries'].first).to include(
          'class' => 'SyncWidgetJob', 'failed_at' => '2026-01-01T12:00:00Z', 'retried_at' => '2026-01-01T12:00:00Z'
        )
      end
    end
  end

  describe Administrate::MCP::Tools::SidekiqStats do
    let(:provider) do
      Class.new do
        def self.counts(queue) = queue == 'retries' ? { 'AJob' => 3, 'BJob' => 7 } : { 'CJob' => 1 }

        def self.total_counts(counts) = counts.values.sum

        def self.queues = %w[default mailers]

        def self.stats_cleared_at = Time.utc(2026, 1, 1)
      end
    end

    before { Administrate::MCP.config.sidekiq_stats_provider = provider }

    context 'when the provider is configured indirectly' do
      after { Administrate::MCP.config.sidekiq_stats_provider = provider }

      it 'resolves a class name lazily' do
        stub_const('HostStatsProvider', provider)
        Administrate::MCP.config.sidekiq_stats_provider = 'HostStatsProvider'

        expect(described_class.provider).to eq(provider)
      end

      it 'calls a proc' do
        Administrate::MCP.config.sidekiq_stats_provider = -> { provider }

        expect(described_class.provider).to eq(provider)
      end
    end

    it 'returns the retry breakdown sorted by count' do
      data = JSON.parse(described_class.call(server_context:).content.first[:text])

      expect(data['retries'].keys).to eq(%w[BJob AJob])
      expect(data['total_retries']).to eq(10)
      expect(data).not_to have_key('queues')
    end

    it 'returns the per-queue breakdowns when asked' do
      data = JSON.parse(described_class.call(include_queues: true, server_context:).content.first[:text])

      expect(data['queues'].keys).to eq(%w[default mailers])
    end

    it 'returns a single queue breakdown when named' do
      data = JSON.parse(
        described_class.call(include_queues: true, queue_name: 'default', server_context:).content.first[:text]
      )

      expect(data['queues'].keys).to eq(['default'])
    end
  end
end
