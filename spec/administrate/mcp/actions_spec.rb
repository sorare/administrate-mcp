# frozen_string_literal: true

RSpec.describe Administrate::MCP::Actions do
  let(:admin) { create(:admin, :full_access) }

  before { Administrate::MCP.config.actions.token_store = ActiveSupport::Cache::MemoryStore.new }

  def declaration(name = :fix, **options, &)
    described_class::Declaration.new(name, reversible: true, **options, &)
  end

  describe 'mcp_action' do
    it 'reads the description, params and run block of the block form' do
      runner = proc { true }
      action = declaration(:batch_duplicate) do
        description <<~TEXT
          Duplicate each selected record.
        TEXT
        param :ids, :array, items: :string, description: 'The ids to duplicate.'
        param :variation, :string, optional: true, enum: %i[small large]
        run(&runner)
      end

      expect(action).to have_attributes(name: 'batch_duplicate', description: 'Duplicate each selected record.',
                                        routed?: false, runner:, on: :member, predicate: :batch_duplicate?)
      expect(action.params).to eq(
        'ids' => { type: 'array', description: 'The ids to duplicate.', required: true, items: { type: 'string' } },
        'variation' => { type: 'string', required: false, enum: %w[small large] }
      )
    end

    it 'takes the description as an option too' do
      expect(declaration(description: 'Fix it.').description).to eq('Fix it.')
    end

    it 'routes an action without run through its controller' do
      expect(declaration(description: 'Fix it.')).to be_routed
    end

    it 'accepts the pundit: alias for the predicate' do
      expect(declaration(description: 'Fix it.', pundit: :repair?).predicate).to eq(:repair?)
    end

    it 'reads nullable: on a param' do
      action = declaration(description: 'Fix it.') do
        param :note, :string, nullable: true
        param :tag, :string, nullable: false
      end

      expect(action.params).to eq('note' => { type: 'string', required: true, nullable: true },
                                  'tag' => { type: 'string', required: true })
    end

    it 'reads items given as a hash' do
      action = declaration(description: 'Fix it.') { param :sizes, :array, items: { type: :string, enum: %w[s m] } }

      expect(action.params['sizes'][:items]).to eq(type: 'string', enum: %w[s m])
    end

    {
      'a missing description' => [{}, nil, /a description is required/],
      'a reversible: that is not a boolean' => [{ description: 'x', reversible: nil }, nil, /reversible: must be/],
      'an unknown target' => [{ description: 'x', on: :everything }, proc { run { true } }, /on: must be/],
      'on: on a routed action' => [{ description: 'x', on: :collection }, nil, /on: is read from the routes/],
      'uploads: on a routed action' => [{ description: 'x', uploads: [:picture] }, nil, /uploads: needs a run block/],
      'an unknown param type' => [{ description: 'x' }, proc { param :at, :date }, /param at has unknown type date/],
      'an unknown items type' => [{ description: 'x' }, proc { param :at, :array, items: :date }, /at items has/],
      'a nullable file param' => [{ description: 'x' }, proc { param :f, :file, nullable: true }, /cannot be null/],
      'a nullable: that is not a boolean' => [{ description: 'x' }, proc { param :a, :string, nullable: 'yes' },
                                              /nullable: of param a must be true or false/],
      'a param declared twice' => [{ description: 'x' }, proc {
        param :a, :string
        param :a, :string
      }, /param a is declared twice/],
      'run declared twice' => [{ description: 'x' }, proc {
        run { true }
        run { true }
      }, /run is declared twice/]
    }.each do |label, (options, body, message)|
      it "refuses #{label}" do
        expect { described_class::Declaration.new(:fix, reversible: true, **options, &body) }
          .to raise_error(ArgumentError, message)
      end
    end

    %w[admin id].each do |reserved|
      it "refuses a param named #{reserved}" do
        expect { declaration(description: 'x') { param reserved, :string } }
          .to raise_error(ArgumentError, /reserved param name #{reserved}/)
      end
    end

    it 'refuses an action declared twice on a dashboard' do
      dashboard = Class.new(Administrate::BaseDashboard)
      dashboard.mcp_action(:fix, reversible: true, description: 'Fix it.')

      expect { dashboard.mcp_action(:fix, reversible: true, description: 'Fix it.') }
        .to raise_error(ArgumentError, /mcp_action fix is declared twice/)
    end

    it 'keeps the actions of a dashboard to that dashboard, not its subclasses' do
      parent = Class.new(Administrate::BaseDashboard)
      parent.mcp_action(:fix, reversible: true, description: 'Fix it.')
      parent.mcp_excluded_action(:wipe, reason: 'Admin only.')
      child = Class.new(parent)

      expect(parent.mcp_actions.keys).to eq(%w[fix])
      expect(child.mcp_actions).to be_empty
      expect(child.mcp_excluded_actions).to be_empty
    end

    it 'needs a reason to exclude an action' do
      expect { Class.new(Administrate::BaseDashboard).mcp_excluded_action(:wipe, reason: ' ') }
        .to raise_error(ArgumentError, /needs a reason/)
    end
  end

  describe 'an action declared with uploads' do
    include_context 'with presignable storage'

    def declare_member_action(uploads:, dashboard: WidgetDashboard, &block)
      declare_action(dashboard, :repaint, block, uploads:)
    end

    def create_draft(**params)
      run_action(resource: 'widget', action: 'create_draft', params:)
    end

    def create_draft_params
      call_action(resource: 'widget').structured_content[:actions].find { |a| a[:name] == 'create_draft' }[:params]
    end

    it 'publishes an optional upload_id param for each attachment attribute' do
      expect(create_draft_params[:properties]).to include('picture_upload_id' => hash_including(type: 'string'))
      expect(create_draft_params[:required]).to eq(%w[name])
    end

    it 'sets the attribute from the uploaded file' do
      response = create_draft(name: 'Fresh', picture_upload_id: upload_png)

      expect(response.error?).to be(false)
      picture = Widget.find_by!(name: 'Fresh').picture
      expect(picture).to have_attributes(mime_type: 'image/png', size: png.bytesize, original_filename: 'logo.png')
      expect(picture.read).to eq(png)
    end

    it 'leaves the attribute out when no upload_id is given' do
      create_draft(name: 'Fresh')

      expect(Widget.find_by!(name: 'Fresh').picture).to be_nil
    end

    it 'accepts the same upload_id again after the action failed' do
      upload_id = upload_png
      allow(Widget).to receive(:create!).and_wrap_original do |original, **attributes|
        raise ActiveRecord::RecordInvalid if attributes[:name] == 'Taken'

        original.call(**attributes)
      end

      failed = create_draft(name: 'Taken', picture_upload_id: upload_id)
      retried = create_draft(name: 'Fresh', picture_upload_id: upload_id)

      expect(failed.error?).to be(true)
      expect(retried.error?).to be(false)
      expect(Widget.find_by!(name: 'Fresh').picture.read).to eq(png)
    end

    it "refuses another admin's upload before running the block" do
      response = create_draft(name: 'Fresh', picture_upload_id: upload_png(admin: create(:admin)))

      expect(text_of(response)).to match(/Upload .* not found/)
      expect(Widget.where(name: 'Fresh')).not_to exist
    end

    it 'hands the resolved value to a member action as params[attribute]' do
      widget = create(:widget)
      declare_member_action(uploads: [:picture]) { |record:, params:, **| record.update!(picture: params[:picture]) }

      run_action(resource: 'widget', action: 'repaint', id: widget.id,
                 params: { picture_upload_id: upload_png(action: 'repaint') })

      expect(widget.reload.picture.read).to eq(png)
    end

    it 'refuses an upload prepared for another action' do
      widget = create(:widget)
      declare_member_action(uploads: [:picture]) { |record:, params:, **| record.update!(picture: params[:picture]) }

      response = run_action(resource: 'widget', action: 'repaint', id: widget.id,
                            params: { picture_upload_id: upload_png })

      expect(text_of(response)).to include('was prepared for widget#create_draft picture')
      expect(widget.reload.picture).to be_nil
    end

    it 'applies per-attribute content types and maximum size' do
      declare_member_action(uploads: { picture: { content_types: { '.gif' => 'image/gif' }, max_size: 100 } }) do |**|
        true
      end

      expect { prepare_upload({ 'logo.png' => 10 }, action: 'repaint') }
        .to raise_error(Administrate::MCP::InvalidArgumentError, /logo\.png is not an allowed file type \(\.gif\)/)
      expect { prepare_upload({ 'logo.gif' => 101 }, action: 'repaint') }
        .to raise_error(Administrate::MCP::InvalidArgumentError, /between 1 and 100 bytes/)
      expect(prepare_upload({ 'logo.gif' => 100 }, action: 'repaint')['logo.gif'][:fields])
        .to include('Content-Type' => 'image/gif')
    end

    it 'refuses to prepare uploads for an action the authorization adapter refuses' do
      declare_member_action(uploads: [:picture]) { |**| true }
      Administrate::MCP.config.authorization = Class.new(Administrate::MCP::Authorization::Base) do
        def authorized?(_admin, _target, action) = action != :repaint?
      end.new

      expect { prepare_upload(action: 'repaint') }
        .to raise_error(Administrate::MCP::InvalidArgumentError, /No action repaint of widget .* available to you/)
    end

    {
      'a list of content types' => { content_types: %w[image/png] },
      'an extension without its dot' => { content_types: { 'png' => 'image/png' } },
      'an unknown rule' => { max_bytes: 1024 },
      'a non-positive max_size' => { max_size: 0 }
    }.each do |label, rules|
      it "refuses #{label} when the dashboard loads" do
        expect { declaration(description: 'Repaint', uploads: { picture: rules }) { run { true } } }
          .to raise_error(ArgumentError, /fix: uploads: picture/)
      end
    end

    it 'refuses an uploads: entry that is not an attachment attribute' do
      declare_member_action(uploads: [:name]) { |**| true }

      expect(text_of(call_action(resource: 'widget')))
        .to include('uploads: names name, which are not attachment attributes')
    end

    it 'refuses uploads: true on a dashboard without an attachment attribute' do
      declare_member_action(uploads: true, dashboard: GadgetDashboard) { |**| true }

      expect(text_of(call_action(resource: 'gadget'))).to include('uploads: true, but the dashboard has no attachment')
    end

    it 'publishes no upload param while uploads are disabled' do
      Administrate::MCP.config.uploads.enabled = false

      expect(create_draft_params[:properties].keys).to eq(%w[name])
    end
  end
end
