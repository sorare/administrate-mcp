# frozen_string_literal: true

RSpec.describe Administrate::MCP::Actions::Coverage do
  it 'lists the custom routes of Administrate controllers, leaving out reads, forms and other controllers' do
    expect(described_class.new.custom_routes.keys).to contain_exactly(
      'console/gadgets#polish', 'console/gadgets#scrap', 'console/gadgets#lock', 'console/gadgets#seal',
      'console/widgets#import', 'console/widgets#export', 'console/widgets#purge_all',
      'console/widgets#reindex', 'console/widgets#audit'
    )
  end

  it 'answers the routes neither declared nor excluded' do
    expect(described_class.new.undecided).to eq(['console/widgets#reindex'])
  end

  it 'leaves out the routes of the baseline' do
    expect(described_class.new(baseline: ['console/widgets#reindex']).undecided).to be_empty
  end

  it 'answers the baseline entries that are decided or gone' do
    coverage = described_class.new(baseline: %w[console/widgets#reindex console/widgets#import console/widgets#gone])

    expect(coverage.stale_baseline).to eq(%w[console/widgets#import console/widgets#gone])
  end

  it 'answers the declared actions without run that no route serves' do
    declare_action(GadgetDashboard, :sharpen)

    expect(described_class.new.unrouted_declarations).to eq(['gadget#sharpen'])
  end

  it 'answers the exclusions that no route serves' do
    allow(GadgetDashboard).to receive(:mcp_excluded_actions).and_return('wipe' => 'Admin only.')

    expect(described_class.new.unrouted_exclusions).to eq(['gadget#wipe'])
  end

  it 'counts an action excluded from this environment as declared' do
    declare_action(WidgetDashboard, :reindex, excluded_envs: %w[test])

    expect(described_class.new.undecided).to be_empty
  end
end
