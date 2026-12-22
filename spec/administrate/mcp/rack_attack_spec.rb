# frozen_string_literal: true

RSpec.describe Administrate::MCP::RackAttack do
  let(:throttles) { {} }
  let(:env) { { method: 'POST', 'REMOTE_ADDR' => '10.0.0.1' } }

  before do
    registered = throttles
    rack_attack = Class.new
    rack_attack.define_singleton_method(:throttle) { |name, **options, &block| registered[name] = [options, block] }
    stub_const('Rack::Attack', rack_attack)
    described_class.throttles(host: 'admin-mcp')
  end

  def request(url, request_class: Rack::Request, **overrides)
    request_class.new(Rack::MockRequest.env_for(url, env.merge(overrides)))
  end

  def key(name, request)
    throttles.fetch(name).last.call(request)
  end

  it 'registers the documented limits' do
    expect(throttles.transform_values(&:first)).to eq(
      'mcp_oauth/register/ip' => { limit: 5, period: 60 },
      'mcp_oauth/register/ip-day' => { limit: 50, period: 86_400 },
      'mcp_oauth/token/ip' => { limit: 10, period: 60 },
      'mcp_oauth/authorize/ip' => { limit: 20, period: 60 }
    )
  end

  it 'counts by the ip of the request, whose class defines no remote_ip' do
    expect(key('mcp_oauth/token/ip', request('https://admin-mcp.example.com/oauth/token'))).to eq('10.0.0.1')
    expect(key('mcp_oauth/authorize/ip', request('https://admin.example.com/mcp/oauth/authorize', method: 'GET')))
      .to eq('10.0.0.1')
  end

  it 'prefers the ip Rails resolved' do
    resolved = request('https://admin-mcp.example.com/oauth/token', 'action_dispatch.remote_ip' => '203.0.113.7')

    expect(key('mcp_oauth/token/ip', resolved)).to eq('203.0.113.7')
  end

  it 'keeps the remote_ip a host defined' do
    host_class = Class.new(Rack::Request) { def remote_ip = '198.51.100.4' }

    expect(key('mcp_oauth/token/ip', request('https://admin-mcp.example.com/oauth/token', request_class: host_class)))
      .to eq('198.51.100.4')
  end

  it 'leaves other requests alone' do
    expect(key('mcp_oauth/token/ip', request('https://other.example.com/oauth/token'))).to be_falsey
    expect(key('mcp_oauth/token/ip', request('https://admin-mcp.example.com/'))).to be_falsey
  end
end
