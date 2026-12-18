# frozen_string_literal: true

# Calls admin_resource_action as a client does: a preview, then the run with the preview's token.
module ActionCalls
  def call_action(admin: self.admin, scopes: ['write'], **arguments)
    Administrate::MCP::Tools::AdminResourceAction.call(server_context: { admin:, scopes: }, **arguments)
  end

  def preview_token_for(**arguments)
    preview = call_action(**arguments)
    preview.structured_content&.dig(:preview_token) ||
      raise("The preview failed: #{preview.content.first[:text]}")
  end

  def run_action(admin: self.admin, **arguments)
    call_action(admin:, **arguments, preview_token: preview_token_for(admin:, **arguments))
  end

  def text_of(response)
    response.content.first[:text]
  end

  def declare_action(dashboard, name, runner = nil, **options, &body)
    declaration = Administrate::MCP::Actions::Declaration.new(name, reversible: true, description: "#{name} it",
                                                                    **options) do
      instance_eval(&body) if body
      run(&runner) if runner
    end
    allow(dashboard).to(receive(:mcp_actions).and_wrap_original do |original|
      original.call.merge(name.to_s => declaration)
    end)
    declaration
  end
end

RSpec.configure { |config| config.include ActionCalls }
