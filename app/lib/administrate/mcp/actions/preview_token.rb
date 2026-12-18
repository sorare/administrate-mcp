# frozen_string_literal: true

module Administrate
  module MCP
    module Actions
      # Signs what a preview of an action showed: the exact arguments, for one admin and one action,
      # valid for `config.actions.preview_ttl` seconds. The run that follows goes through only with
      # those same arguments, and only once. Only the order of the top-level arguments may differ: a
      # nested order can mean something to the action. `claim_error` marks the token used in
      # `config.actions.token_store`, or answers why it cannot run.
      module PreviewToken
        INVALID_ERROR = 'This preview_token was not issued for these arguments, or it expired: preview the action ' \
                        'again and ask for a new yes'
        USED_ERROR = 'This preview_token has already run: preview the action again and ask for a new yes'
        FORGETFUL_STORE_ERROR = 'config.actions.token_store did not keep the claim on a preview_token, so the ' \
                                'token could run again. Use a store that keeps its entries and is shared by every ' \
                                'process serving the MCP endpoint, not ActiveSupport::Cache::NullStore'

        class << self
          def generate(action:, admin:, arguments:)
            verifier.generate({ 'arguments' => digest(arguments) }, purpose: purpose(action, admin), expires_in: ttl)
          end

          def claim_error(token, action:, admin:, arguments:)
            payload = token.is_a?(String) ? verifier.verified(token, purpose: purpose(action, admin)) : nil
            return INVALID_ERROR unless payload.is_a?(Hash) && payload['arguments'] == digest(arguments)

            USED_ERROR unless claim(token)
          end

          def release(token)
            store.delete(claim_key(token))
          end

          def ttl
            Administrate::MCP.config.actions.preview_ttl.to_i
          end

          private

          def claim(token)
            claimed = store.write(claim_key(token), true, unless_exist: true, expires_in: ttl)
            raise ConfigurationError, FORGETFUL_STORE_ERROR if claimed && !store.exist?(claim_key(token))

            claimed
          end

          def store
            Administrate::MCP.config.actions.store
          end

          def claim_key(token)
            "administrate_mcp:action_preview:#{Digest::SHA256.hexdigest(token)}"
          end

          def digest(arguments)
            Digest::SHA256.hexdigest(arguments.to_h.transform_keys(&:to_s).sort.to_h.to_json)
          end

          def purpose(action, admin)
            "administrate_mcp:action_preview:#{action.key}:#{admin&.id}"
          end

          def verifier
            Rails.application.message_verifier('administrate_mcp_action_preview')
          end
        end
      end
    end
  end
end
