# frozen_string_literal: true

RSpec.describe Administrate::MCP::AdminDashboardTool do
  describe '.authorize_resource!' do
    let(:admin) { create(:admin) }

    before do
      stub_const('HTMLPage', Class.new)
      Administrate::MCP.config.authorization = Class.new(Administrate::MCP::Authorization::Base) do
        def authorized?(*) = false
      end.new
    end

    it 'leaves out the generic denial of an adapter, for a class whose name has an acronym' do
      expect { described_class.authorize_resource!(admin, HTMLPage, :show?) }
        .to raise_error(Administrate::MCP::ResourceForbiddenError,
                        'Resource `html_page` exists but you are not authorized to show it.')
    end
  end

  describe 'the roles of the tools that read' do
    let(:viewer) { create(:admin) }
    let(:full_access) { create(:admin, :full_access) }
    let(:read_tools) do
      {
        Administrate::MCP::Tools::AdminResourceList => { resource: 'widget' },
        Administrate::MCP::Tools::AdminResourceShow => { resource: 'widget', id: create(:widget).id },
        Administrate::MCP::Tools::AdminResourceListResources => {}
      }
    end

    after { read_tools.each_key { |tool| tool.instance_variable_set(:@required_roles, nil) } }

    def errors_by_tool(admin)
      read_tools.map do |tool, args|
        response = tool.call(server_context: { admin: }, **args)
        response.content.first[:text] if response.error?
      end
    end

    it 'are the default required roles' do
      Administrate::MCP.config.default_required_roles = [:full_access]

      expect(errors_by_tool(viewer)).to all(include('Required roles: full_access'))
      expect(errors_by_tool(full_access)).to all(be_nil)
    end

    it 'are the ones a tool requires, over the default ones' do
      Administrate::MCP.config.default_required_roles = [:full_access]
      read_tools.each_key { |tool| tool.requires_roles(:viewer) }

      expect(errors_by_tool(viewer)).to all(be_nil)
      expect(errors_by_tool(full_access)).to all(include('Required roles: viewer'))
    end

    it 'are none for a tool that requires an empty list' do
      Administrate::MCP.config.default_required_roles = [:full_access]
      read_tools.each_key(&:requires_roles)

      expect(errors_by_tool(viewer)).to all(be_nil)
    end
  end
end
