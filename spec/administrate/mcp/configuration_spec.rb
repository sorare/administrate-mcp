# frozen_string_literal: true

RSpec.describe Administrate::MCP::Configuration do
  subject(:config) { described_class.new }

  describe '#api_key_token_prefix=' do
    it 'accepts a prefix' do
      config.api_key_token_prefix = 'smcp_'

      expect(config.api_key_token_prefix).to eq('smcp_')
    end

    it 'refuses a blank prefix, which would swallow every OAuth token' do
      expect { config.api_key_token_prefix = '' }.to raise_error(ArgumentError, /cannot be blank/)
      expect { config.api_key_token_prefix = nil }.to raise_error(ArgumentError, /cannot be blank/)
      expect(config.api_key_token_prefix).to eq('amcp_')
    end
  end

  describe '#admin_foreign_key' do
    it 'defaults to :admin_id' do
      expect(config.admin_foreign_key).to eq(:admin_id)
    end
  end

  describe '#persist_feedback' do
    it 'defaults to false' do
      expect(config.persist_feedback).to be(false)
    end
  end

  describe '#feedback_tool' do
    it 'defaults to true' do
      expect(config.feedback_tool).to be(true)
    end
  end

  describe '#issuer_for' do
    it 'returns a plain string unchanged' do
      config.issuer = 'https://admin-mcp.example.com'

      expect(config.issuer_for).to eq('https://admin-mcp.example.com')
    end

    it 'calls a proc with the request' do
      config.issuer = ->(request) { "https://#{request}.example.com" }

      expect(config.issuer_for('mcp')).to eq('https://mcp.example.com')
    end
  end

  describe '#actions' do
    it 'defaults to no sign-in, the cache store, the Rails environment and 30-minute previews' do
      expect(config.actions).to have_attributes(sign_in: nil, store: Rails.cache, environment_name: 'test',
                                                preview_ttl: 1800)
    end

    it 'reads a host and an environment given as procs' do
      config.actions.host = -> { 'admin.example.org' }
      config.actions.environment = -> { :staging }

      expect(config.actions).to have_attributes(host_name: 'admin.example.org', environment_name: 'staging')
    end
  end
end
