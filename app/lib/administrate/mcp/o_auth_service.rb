# frozen_string_literal: true

module Administrate
  module MCP
    # OAuth 2.1 service for MCP authentication: parameter validation and token exchange.
    # Implements RFC 9126 (PAR), RFC 7636 (PKCE), and RFC 6749 (OAuth 2.0) token exchange.
    # An authorization code or a refresh token is exchanged once, even by requests that overlap.
    # See https://datatracker.ietf.org/doc/html/draft-ietf-oauth-v2-1-12
    class OAuthService
      BASE64URL_CHALLENGE_PATTERN = /\A[A-Za-z0-9_-]{43,128}\z/

      Result = Struct.new(:success?, :data, :error, :error_description, keyword_init: true)

      def validate_authorize_params(application:, redirect_uri:, code_challenge_method:, code_challenge:)
        client_error = validate_client(application:, redirect_uri:)
        return client_error if client_error

        unless supported_challenge_method?(code_challenge_method)
          return 'Unsupported code_challenge_method, must be S256'
        end
        return 'code_challenge is required' if code_challenge.blank?

        'Invalid code_challenge format' unless BASE64URL_CHALLENGE_PATTERN.match?(code_challenge)
      end

      def validate_client(application:, redirect_uri:)
        return 'Unknown client_id' unless application

        'Invalid redirect_uri' unless valid_redirect_uri?(application, redirect_uri)
      end

      def valid_redirect_uri?(application, uri)
        return false if uri.blank?
        return true if application.redirect_uris.include?(uri)

        target = loopback_target(uri)
        target.present? && application.redirect_uris.any? { |registered| loopback_target(registered) == target }
      end

      def exchange_authorization_code(client_id:, code:, code_verifier:, redirect_uri:)
        return missing_parameter('client_id') if client_id.blank?
        return missing_parameter('code') if code.blank?

        grant = find_valid_grant(code)
        return error_result('invalid_grant') unless grant && exchangeable?(grant, client_id)
        return error_result('invalid_grant', 'redirect_uri mismatch') if redirect_uri_mismatch?(grant, redirect_uri)
        unless grant.verify_code_challenge(code_verifier.to_s)
          return error_result('invalid_grant', 'PKCE verification failed')
        end

        exchange(grant)
      end

      def exchange_refresh_token(client_id:, refresh_token:)
        return missing_parameter('client_id') if client_id.blank?
        return missing_parameter('refresh_token') if refresh_token.blank?

        old_token = OAuthAccessToken.active.find_by_refresh_token(refresh_token.to_s)
        unless old_token && !old_token.expired? && exchangeable?(old_token, client_id)
          return error_result('invalid_grant')
        end

        exchange(old_token)
      end

      private

      # Loopback redirects (RFC 8252) are allowed on any port, but the host must be a real loopback
      # host — matched on the parsed hostname, so `http://localhost.attacker.com` cannot intercept an
      # authorization code.
      def loopback_target(uri)
        return unless Administrate::MCP.config.allow_localhost_redirects

        parsed = URI.parse(uri)
        return unless parsed.scheme == 'http' && LoopbackUri.localhost?(parsed.hostname)

        [parsed.path.presence || '/', parsed.query, parsed.fragment]
      rescue URI::InvalidURIError
        nil
      end

      def exchangeable?(credential, client_id)
        credential.application&.client_id == client_id && Authentication.active_admin?(credential.admin)
      end

      def missing_parameter(name)
        error_result('invalid_request', "#{name} is required")
      end

      def supported_challenge_method?(method)
        method.blank? || method == 'S256'
      end

      def find_valid_grant(code)
        grant = OAuthAccessGrant.find_by_token(code.to_s)
        grant if grant && !grant.revoked? && !grant.expired?
      end

      def redirect_uri_mismatch?(grant, redirect_uri)
        redirect_uri.present? && grant.redirect_uri != redirect_uri
      end

      def exchange(credential)
        unspent = credential.class.where(id: credential.id, revoked_at: nil)

        credential.class.transaction do
          spent_count = unspent.update_all(revoked_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
          next error_result('invalid_grant') unless spent_count == 1

          success_result(issue_access_token(credential.admin, credential.application, credential.scopes))
        end
      end

      def issue_access_token(admin, application, scopes)
        OAuthAccessToken.issue(admin:, application:, scopes:, expires_in: OAuthAccessToken::DEFAULT_EXPIRES_IN)
      end

      def success_result(access_token)
        Result.new(
          success?: true,
          data: {
            access_token: access_token.plaintext_token,
            token_type: 'bearer',
            expires_in: access_token.expires_in,
            refresh_token: access_token.plaintext_refresh_token
          }
        )
      end

      def error_result(error, description = nil)
        Result.new(success?: false, error:, error_description: description)
      end
    end
  end
end
