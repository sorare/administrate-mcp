# frozen_string_literal: true

RSpec.describe Administrate::MCP::DeleteAdminCredentials do
  let(:admin) { create(:admin) }
  let(:credential_factories) do
    %i[administrate_mcp_api_key administrate_mcp_oauth_access_grant administrate_mcp_oauth_access_token]
  end

  def credentials_of(owner)
    credential_factories.map { |factory| create(factory, admin: owner) }
  end

  def kept(credentials)
    credentials.select { |credential| credential.class.exists?(credential.id) }
  end

  it 'deletes the keys, codes and tokens of an admin who is destroyed, and no one else\'s' do
    credentials = credentials_of(admin)
    others = credentials_of(create(:admin))

    admin.destroy!

    expect(kept(credentials)).to be_empty
    expect(kept(others)).to eq(others)
  end

  it 'keeps the stored feedback and clears its link to the key' do
    api_key = create(:administrate_mcp_api_key, admin:)
    feedback = create(:administrate_mcp_feedback, admin:, api_key:)

    admin.destroy!

    expect(feedback.reload.api_key_id).to be_nil
  end

  it 'keeps the credentials when the destruction is rolled back' do
    credentials = credentials_of(admin)

    Admin.transaction(requires_new: true) do
      admin.destroy!
      raise ActiveRecord::Rollback
    end

    expect(kept(credentials)).to eq(credentials)
  end

  it 'runs for the admin class only' do
    allow(described_class).to receive(:call)

    create(:widget).destroy!
    expect(described_class).not_to have_received(:call)

    admin.destroy!
    expect(described_class).to have_received(:call).with(admin).once
  end
end
