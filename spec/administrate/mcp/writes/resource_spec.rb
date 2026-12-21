# frozen_string_literal: true

RSpec.describe Administrate::MCP::Writes::Resource do
  describe '#hidden_attributes' do
    it 'holds every attribute the read tools hide' do
      stub_const('ArticleDashboard::ATTRIBUTE_TYPES', ArticleDashboard::ATTRIBUTE_TYPES.merge(edit_token: nil))

      hidden = Administrate::MCP::DashboardRegistry.hidden_attributes(ArticleDashboard.new).map(&:to_s)

      expect(hidden).to contain_exactly('internal_note', 'passcode', 'edit_token')
      expect(described_class.find!('article').hidden_attributes).to include(*hidden)
    end
  end
end
