# frozen_string_literal: true

module Administrate
  module MCP
    module Writes
      # Signs what a preview of `admin_resource_write` showed: the exact arguments and, for an update,
      # the state the record was in. The write that follows goes through only with those same
      # arguments, for the same admin and resource, before the token expires
      # (`config.actions.preview_ttl`), while the record is still in that state, and only once: the
      # claim lives in `config.actions.token_store`, the store action tokens use. Only the order of the
      # top-level arguments may differ.
      module PreviewToken
        INVALID_ERROR = 'preview_token does not match these arguments, or it expired. Call the tool again without ' \
                        'preview_token, show the new preview, and write with the new token'
        STALE_ERROR = 'The record changed since the preview. Call the tool again without preview_token, show the ' \
                      'new diff, and write with the new token'
        USED_ERROR = 'preview_token was already used to write a record. Look the record up before anything else: ' \
                     'a token writes once'

        class << self
          def generate(resource:, admin:, arguments:, fingerprint: nil)
            verifier.generate({ 'arguments' => digest(arguments), 'record' => fingerprint },
                              purpose: purpose(resource, admin), expires_in: Actions::PreviewToken.ttl)
          end

          def claim_error(token, resource:, admin:, arguments:, fingerprint:)
            payload = token.is_a?(String) ? verifier.verified(token, purpose: purpose(resource, admin)) : nil
            return INVALID_ERROR unless payload.is_a?(Hash) && payload['arguments'] == digest(arguments)
            return STALE_ERROR unless payload['record'] == fingerprint

            USED_ERROR unless Actions::PreviewToken.claim(claim_key(token))
          end

          def release(token)
            Actions::PreviewToken.release(claim_key(token))
          end

          def fingerprint(record)
            Digest::SHA256.hexdigest(record.attributes_before_type_cast.sort.to_h.to_json)
          end

          private

          def claim_key(token)
            "administrate_mcp:write_preview:#{Digest::SHA256.hexdigest(token)}"
          end

          def digest(arguments)
            Digest::SHA256.hexdigest(arguments.to_h.transform_keys(&:to_s).sort.to_h.to_json)
          end

          def purpose(resource, admin)
            "administrate_mcp:write_preview:#{resource}:#{admin&.id}"
          end

          def verifier
            Rails.application.message_verifier('administrate_mcp_write_preview')
          end
        end
      end
    end
  end
end
