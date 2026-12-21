# frozen_string_literal: true

RSpec.describe Administrate::MCP::Tools::AdminResourceWrite do
  include_context 'with presignable storage'

  let(:admin) { create(:admin, :full_access) }
  let(:cover_summary) { { 'filename' => 'cover.png', 'size' => png.bytesize, 'mime_type' => 'image/png' } }

  before { Administrate::MCP.config.actions.token_store = ActiveSupport::Cache::MemoryStore.new }

  def call_tool(admin: self.admin, resource: 'article', **arguments)
    described_class.call(server_context: { admin:, scopes: ['write'] }, resource:, **arguments)
  end

  def data_of(response)
    response.structured_content.then { |content| content[:data] || content }
  end

  def text_of(response)
    response.content.first[:text]
  end

  def token_for(**arguments)
    response = call_tool(**arguments)
    data_of(response)[:preview_token] || raise("No preview: #{text_of(response)}")
  end

  def prepare_cover(write: 'create', files: { 'cover.png' => png.bytesize }, as: admin)
    Administrate::MCP::Uploads.prepare(admin: as, resource: 'article', write:, attribute: 'cover', files:)
  end

  def upload_cover(write: 'create', body: png, as: admin)
    upload_id = prepare_cover(write:, as:)['cover.png'][:upload_id]
    put_object("#{upload_id}.png", body)
    upload_id
  end

  describe 'a create with an upload' do
    let(:upload_id) { upload_cover }
    let(:attributes) { { 'title' => 'Launch notes', 'cover_upload_id' => upload_id } }

    it 'previews the file by its name, size and type, and creates nothing' do
      response = call_tool(attributes:)

      expect(response).not_to be_error
      expect(data_of(response)[:read_back]).to include('title' => 'Launch notes', 'cover' => cover_summary)
      expect(Article.count).to eq(0)
    end

    it 'sets the checked copy of the file on the record, as the form posts it' do
      response = call_tool(attributes:, preview_token: token_for(attributes:))

      expect(data_of(response)).to include(status: 'created', read_back: include('cover' => cover_summary))
      cover = Article.sole.cover
      expect(cover.metadata).to eq(cover_summary)
      expect(cover.id).not_to eq("#{upload_id}.png")
    end

    it 'checks the upload once, and gives the write the copy the preview checked' do
      token = token_for(attributes:)
      copies = stored_objects.keys

      call_tool(attributes:, preview_token: token)

      expect(Article.sole.cover_data['metadata']).to eq(cover_summary)
      expect(stored_objects.keys - copies).to be_empty
    end

    it 'refuses the token of the preview once the upload id changes' do
      token = token_for(attributes:)

      response = call_tool(attributes: attributes.merge('cover_upload_id' => upload_cover), preview_token: token)

      expect(text_of(response)).to eq(Administrate::MCP::Writes::PreviewToken::INVALID_ERROR)
      expect(Article.count).to eq(0)
    end

    it "answers another admin's upload as not found" do
      other_upload = upload_cover(as: create(:admin, :full_access))

      response = call_tool(attributes: attributes.merge('cover_upload_id' => other_upload))

      expect(response).to be_error
      expect(text_of(response)).to eq("Upload #{other_upload} not found")
    end

    it 'refuses an expired upload' do
      upload_id
      Administrate::MCP::UploadBatch.sole.update!(expires_at: 1.minute.ago)

      expect(text_of(call_tool(attributes:))).to start_with("Upload #{upload_id} expired at")
    end

    it 'refuses a file above the maximum size' do
      upload_id
      Administrate::MCP.config.uploads.max_size = png.bytesize - 1

      expect(text_of(call_tool(attributes:)))
        .to eq("Upload #{upload_id} is #{png.bytesize} bytes, the maximum is #{png.bytesize - 1}")
    end

    it 'refuses content whose real type is not allowed' do
      pdf_upload = upload_cover(body: '%PDF-1.4 not an image')

      expect(text_of(call_tool(attributes: attributes.merge('cover_upload_id' => pdf_upload))))
        .to start_with("Upload #{pdf_upload} is application/pdf")
    end

    it 'refuses an upload prepared for an update' do
      update_upload = upload_cover(write: 'update')

      expect(text_of(call_tool(attributes: attributes.merge('cover_upload_id' => update_upload))))
        .to eq("Upload #{update_upload} was prepared for article#write:update cover")
    end

    it 'refuses an upload id for an attribute that is not an attachment' do
      response = call_tool(attributes: { 'title' => 'Launch notes', 'title_upload_id' => upload_id })

      expect(data_of(response)[:errors]).to eq(
        [format(Administrate::MCP::Writes::Attachments::NOT_AN_ATTACHMENT_ERROR, name: 'title_upload_id',
                                                                                 attributes: 'cover')]
      )
    end

    it 'refuses a value given to the attachment attribute itself' do
      response = call_tool(attributes: { 'title' => 'Launch notes',
                                         'cover' => { id: "#{upload_id}.png", storage: 'cache' }.to_json })

      expect(data_of(response)[:errors]).to eq(
        [format(Administrate::MCP::Writes::Attachments::RAW_VALUE_ERROR, attribute: 'cover',
                                                                         param: 'cover_upload_id')]
      )
    end

    it 'refuses a value given to the attachment attribute while uploads are disabled, and its upload param' do
      Administrate::MCP.config.uploads.enabled = false
      raw = call_tool(attributes: { 'title' => 'Launch notes', 'cover' => { id: 'cover.png' }.to_json })
      param = call_tool(attributes: { 'title' => 'Launch notes', 'cover_upload_id' => 'any' })

      expect(data_of(raw)[:errors]).to eq(
        [format(Administrate::MCP::Writes::Attachments::UPLOADS_DISABLED_ERROR, attribute: 'cover')]
      )
      expect(data_of(param)[:errors]).to eq(
        [format(Administrate::MCP::Writes::Attachments::NOT_AN_ATTACHMENT_ERROR, name: 'cover_upload_id',
                                                                                 attributes: 'none')]
      )
      expect(data_of(raw)[:attributes_schema][:properties].keys).not_to include('cover', 'cover_upload_id')
    end

    it 'names the upload param of an attachment in the attributes and their schema' do
      response = call_tool(attributes: {})

      expect(data_of(response)[:attributes_schema][:properties]).to include(
        'cover_upload_id' => { type: 'string', description: start_with('An upload_id from uploads_prepare') }
      )
      expect(data_of(response)[:attributes_schema][:properties]).not_to have_key('cover')
      expect(data_of(call_tool(attributes: { 'body' => 'No title' }))[:attributes]).to include('cover_upload_id')
    end

    it 'refuses a model the host rejects' do
      upload_id
      Administrate::MCP.config.writes.rejected_models = ['Article']

      expect(text_of(call_tool(attributes:))).to include('which the MCP never writes')
    end
  end

  describe 'an update replacing the file' do
    let(:article) do
      create(:article, cover_data: { id: 'old.png', storage: 'store',
                                     metadata: { filename: 'old.png', size: 3, mime_type: 'image/png' } })
    end
    let(:upload_id) { upload_cover(write: 'update') }
    let(:arguments) { { id: article.id, attributes: { 'cover_upload_id' => upload_id } } }

    it 'previews the file before and after by name, size and type' do
      response = call_tool(**arguments)

      expect(data_of(response)).to include(status: 'preview')
      expect(data_of(response)[:changes]).to eq(
        'cover' => { before: { 'filename' => 'old.png', 'size' => 3, 'mime_type' => 'image/png' },
                     after: cover_summary }
      )
      expect(data_of(response)).not_to have_key(:unrequested_changes)
      expect(article.reload.cover.id).to eq('old.png')
    end

    it 'replaces the file' do
      response = call_tool(**arguments, preview_token: token_for(**arguments))

      expect(data_of(response)).to include(status: 'updated')
      expect(data_of(response)[:changes]).to include('cover' => include(after: cover_summary))
      expect(article.reload.cover.metadata).to eq(cover_summary)
    end

    it 'refuses an upload prepared for a create' do
      create_upload = upload_cover

      response = call_tool(id: article.id, attributes: { 'cover_upload_id' => create_upload })

      expect(text_of(response)).to eq("Upload #{create_upload} was prepared for article#write:create cover")
    end
  end
end
