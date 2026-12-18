# frozen_string_literal: true

RSpec.describe Administrate::MCP::Actions::Routes do
  def route(controller)
    instance_double(ActionDispatch::Journey::Route, defaults: { controller:, action: 'polish' }, verb: 'POST',
                                                    required_parts: [:id])
  end

  it 'refuses an action two controllers of the dashboard route, instead of picking one' do
    allow(described_class).to receive_messages(routes: [route('console/gadgets'), route('console/old_gadgets')],
                                               dashboard_for: GadgetDashboard)

    expect { described_class.find(GadgetDashboard, :polish) }.to raise_error(
      Administrate::MCP::ConfigurationError, %r{console/gadgets, console/old_gadgets all route polish}
    )
  end

  it 'takes the route of the controller the action names' do
    allow(described_class).to receive(:routes).and_return([route('console/gadgets'), route('console/old_gadgets')])

    expect(described_class.find(GadgetDashboard, :polish, controller: 'console/old_gadgets').controller_path)
      .to eq('console/old_gadgets')
  end
end
