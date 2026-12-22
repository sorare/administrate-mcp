# frozen_string_literal: true

module Administrate
  module MCP
    # Deletes the API keys, authorization codes and OAuth tokens of an admin, when the admin is destroyed.
    # Stored feedback is kept, without its link to the key. A table the host never created is skipped.
    class DeleteAdminCredentials
      def self.call(admin)
        if ApiKey.table_exists? && Feedback.table_exists?
          Feedback.where(api_key: ApiKey.where(admin:)).update_all(api_key_id: nil) # rubocop:disable Rails/SkipsModelValidations
        end

        [ApiKey, OAuthAccessGrant, OAuthAccessToken].select(&:table_exists?).each do |credential_class|
          credential_class.where(admin:).delete_all
        end
      end
    end
  end
end
