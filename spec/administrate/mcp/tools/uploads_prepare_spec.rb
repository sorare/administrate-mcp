# frozen_string_literal: true

RSpec.describe Administrate::MCP::Tools::UploadsPrepare do
  let(:admin) { create(:admin, :full_access) }
  let(:arguments) { { resource: 'widget', action: 'create_draft', attribute: 'picture', files: { 'logo.png': 1024 } } }

  def tool_names(scopes: ['write'])
    Administrate::MCP::ServerBuilder.discover_tools({ admin:, scopes: }).map(&:name_value)
  end

  it 'is not published until uploads are enabled' do
    expect(tool_names).not_to include('uploads_prepare')
  end

  context 'with uploads enabled' do
    include_context 'with presignable storage'

    it 'is published to a caller with an action that accepts uploads' do
      expect(tool_names).to include('uploads_prepare')
    end

    it 'is not published to a caller without such an action or write' do
      Administrate::MCP.config.authorization = Class.new(Administrate::MCP::Authorization::Base) do
        def authorized?(_admin, _record_or_class, action) = %i[create? update?].exclude?(action)
      end.new

      expect(tool_names).not_to include('uploads_prepare')
    end

    it 'returns an upload per file' do
      result = described_class.call(**arguments, server_context: { admin:, scopes: ['write'] })

      body = JSON.parse(result.content.first[:text])
      expect(body['logo.png']).to include('upload_id', 'url', 'method' => 'POST')
      expect(body['logo.png']['fields']).to include('Content-Type' => 'image/png')
    end

    it 'requires the write scope' do
      result = described_class.call(**arguments, server_context: { admin:, scopes: [] })

      expect(result.content.first[:text]).to eq('Missing required scope(s): write')
      expect(Administrate::MCP::UploadBatch.count).to eq(0)
    end

    it 'reports a rejected file as a tool error' do
      result = described_class.call(**arguments, files: { 'notes.pdf': 10 },
                                                 server_context: { admin:, scopes: ['write'] })

      expect(result.error?).to be(true)
      expect(result.content.first[:text]).to include('notes.pdf is not an allowed file type')
    end

    describe 'for a write' do
      let(:write_arguments) do
        { resource: 'article', write: 'create', attribute: 'cover', files: { 'cover.png': 1024 } }
      end

      def prepare(**arguments)
        described_class.call(**write_arguments, **arguments, server_context: { admin:, scopes: ['write'] })
      end

      it 'returns an upload per file, for that write and attribute' do
        body = JSON.parse(prepare.content.first[:text])

        upload_id = body['cover.png']['upload_id']
        expect(Administrate::MCP::UploadBatch.with_upload(upload_id).sole.file(upload_id))
          .to include('action' => 'article#write:create', 'attribute' => 'cover')
      end

      it 'is published to a caller who can write a resource with an attachment, without any upload action' do
        Administrate::MCP.config.authorization = Class.new(Administrate::MCP::Authorization::Base) do
          def authorized?(_admin, _record_or_class, action) = action != :create?
        end.new

        expect(tool_names).to include('uploads_prepare')
        expect(prepare(write: 'update')).not_to be_error
        expect(prepare.content.first[:text]).to eq('Your admin roles do not let you create this article')
      end

      describe 'the check of the resources that take an upload' do
        let(:refused) { %i[create?] }

        before do
          refusals = refused
          Administrate::MCP.config.authorization = Class.new(Administrate::MCP::Authorization::Base) do
            define_method(:authorized?) { |_admin, _record_or_class, action| refusals.exclude?(action) }
          end.new
          allow(Administrate::MCP::DashboardRegistry).to receive(:resource_names).and_call_original
        end

        it 'reads the dashboards and the routes once, until they are reloaded' do
          2.times { expect(tool_names).to include('uploads_prepare') }
          expect(Administrate::MCP::DashboardRegistry).to have_received(:resource_names).once

          Administrate::MCP::Actions.reset!
          expect(tool_names).to include('uploads_prepare')
          expect(Administrate::MCP::DashboardRegistry).to have_received(:resource_names).twice
        end

        it 'asks the policy, the roles and the configuration every time' do
          expect(tool_names).to include('uploads_prepare')

          refused << :update?
          expect(tool_names).not_to include('uploads_prepare')

          refused.delete(:update?)
          expect(tool_names).to include('uploads_prepare')

          Administrate::MCP.config.writes.rejected_models = ['Article']
          expect(tool_names).not_to include('uploads_prepare')

          Administrate::MCP.config.writes.rejected_models = []
          allow(Administrate::MCP.config.authorization)
            .to receive(:authorize_roles!).and_raise(Administrate::MCP::UnauthorizedError)
          expect(tool_names).not_to include('uploads_prepare')
        end
      end

      it 'is not published for writes when writes are disabled' do
        Administrate::MCP.config.writes.enabled = false
        Administrate::MCP.config.authorization = Class.new(Administrate::MCP::Authorization::Base) do
          def authorized?(_admin, _record_or_class, action) = action != :create?
        end.new

        expect(tool_names).not_to include('uploads_prepare')
        expect(prepare.content.first[:text]).to eq(Administrate::MCP::Uploads::WriteTargets::DISABLED_ERROR)
      end

      it 'refuses an attribute that is not an attachment the form sets' do
        response = prepare(attribute: 'title')

        expect(response).to be_error
        expect(response.content.first[:text]).to eq(
          format(Administrate::MCP::Uploads::WriteTargets::NOT_AN_ATTACHMENT_ERROR,
                 attribute: 'title', resource: 'article', write: 'create', attributes: 'cover')
        )
      end

      it 'refuses a model the host rejects, and a resource excluded from the environment' do
        Administrate::MCP.config.writes.rejected_models = ['Article']
        expect(prepare.content.first[:text]).to include('which the MCP never writes')

        Administrate::MCP.config.writes.rejected_models = []
        stub_const('ArticleDashboard::MCP_WRITE_EXCLUDED_ENVS', %w[test])
        expect(prepare.content.first[:text])
          .to eq(format(Administrate::MCP::Writes::Resource::EXCLUDED_ENV_ERROR, name: 'article', environment: 'test'))
        expect(Administrate::MCP::UploadBatch.count).to eq(0)
      end

      it 'refuses a write the admin does not route' do
        response = prepare(resource: 'gadget', attribute: 'label')

        expect(response.content.first[:text])
          .to eq(format(Administrate::MCP::Writes::Resource::NOT_ROUTED_ERROR, action: 'create', name: 'gadget'))
      end

      it 'needs exactly one of action and write' do
        expect(prepare(action: 'create_draft').content.first[:text])
          .to eq(Administrate::MCP::Uploads::TARGET_ERROR)
        expect(prepare(write: nil).content.first[:text]).to eq(Administrate::MCP::Uploads::TARGET_ERROR)
      end
    end
  end
end
