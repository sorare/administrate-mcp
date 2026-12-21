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
end
