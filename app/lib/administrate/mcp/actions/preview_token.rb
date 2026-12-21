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
        USED_ERROR = 'This preview_token has already run. Look up whether the action ran before anything else, as a ' \
                     'call that timed out may have run it: preview the action again and ask for a new yes only if ' \
                     'it did not'
        PROCESS_STORE_ERROR = 'config.actions.token_store is %<store>s, which each process keeps for itself, so a ' \
                              'preview_token could run once per process. Outside development and test, use a store ' \
                              'shared by every process serving the MCP endpoint, such as a Redis or database cache'
        PROCESS_STORES = [ActiveSupport::Cache::MemoryStore, ActiveSupport::Cache::FileStore].freeze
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

            USED_ERROR unless claim(claim_key(token))
          end

          def ttl
            Administrate::MCP.config.actions.preview_ttl.to_i
          end

          def claim(key)
            claimed = store.write(key, true, unless_exist: true, expires_in: ttl)
            raise ConfigurationError, FORGETFUL_STORE_ERROR if claimed && !store.exist?(key)

            claimed
          end

          def release(key)
            store.delete(key)
          end

          private

          def store
            store = Administrate::MCP.config.actions.store
            raise ConfigurationError, format(PROCESS_STORE_ERROR, store: store.class.name) if per_process?(store)

            store
          end

          def per_process?(store)
            !Rails.env.local? && PROCESS_STORES.any? { |store_class| store.is_a?(store_class) }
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
