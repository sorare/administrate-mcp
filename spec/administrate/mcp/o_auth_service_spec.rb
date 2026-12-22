# frozen_string_literal: true

RSpec.describe Administrate::MCP::OAuthService do
  subject(:service) { described_class.new }

  describe '#valid_redirect_uri?' do
    let(:application) do
      build(:administrate_mcp_oauth_application, redirect_uris:)
    end
    let(:redirect_uris) { ['https://client.example.com/callback'] }

    it 'accepts an exact match of a registered redirect_uri' do
      expect(service.valid_redirect_uri?(application, 'https://client.example.com/callback')).to be(true)
    end

    it 'rejects an unregistered https redirect_uri' do
      expect(service.valid_redirect_uri?(application, 'https://evil.com/callback')).to be(false)
    end

    it 'rejects a blank redirect_uri' do
      expect(service.valid_redirect_uri?(application, '')).to be(false)
    end

    it 'rejects a loopback redirect_uri when the client registered none' do
      expect(service.valid_redirect_uri?(application, 'http://localhost:54321/callback')).to be(false)
    end

    context 'with loopback redirect_uris' do
      let(:redirect_uris) { ['https://client.example.com/other', 'http://localhost:3000/callback'] }

      it 'accepts http localhost on any port' do
        expect(service.valid_redirect_uri?(application, 'http://localhost:54321/callback')).to be(true)
      end

      it 'accepts http 127.0.0.1 on any port' do
        expect(service.valid_redirect_uri?(application, 'http://127.0.0.1:8080/callback')).to be(true)
      end

      it 'accepts the IPv6 loopback' do
        expect(service.valid_redirect_uri?(application, 'http://[::1]:8080/callback')).to be(true)
      end

      it 'accepts a .localhost subdomain' do
        expect(service.valid_redirect_uri?(application, 'http://scenic-cedar.localhost:5003/callback')).to be(true)
      end

      it 'rejects a host that merely starts with localhost' do
        expect(service.valid_redirect_uri?(application, 'http://localhost.attacker.com/callback')).to be(false)
      end

      it 'rejects a host that merely starts with 127.0.0.1' do
        expect(service.valid_redirect_uri?(application, 'http://127.0.0.1.attacker.com/callback')).to be(false)
      end

      it 'rejects localhost placed in the userinfo of an attacker host' do
        expect(service.valid_redirect_uri?(application, 'http://localhost@attacker.com/callback')).to be(false)
      end

      it 'rejects https for a loopback host that is not registered' do
        expect(service.valid_redirect_uri?(application, 'https://localhost:3000/callback')).to be(false)
      end

      it 'rejects a path or a query the client registered for no loopback host' do
        ['http://localhost:3000/other', 'http://localhost:3000/callback?next=1', 'http://localhost:3000'].each do |uri|
          expect(service.valid_redirect_uri?(application, uri)).to be(false), uri
        end
      end

      it 'reads a missing path as the root' do
        application.redirect_uris = ['http://localhost']

        expect(service.valid_redirect_uri?(application, 'http://localhost:4000/')).to be(true)
      end

      it 'rejects a malformed uri' do
        expect(service.valid_redirect_uri?(application, 'http://local host/callback')).to be(false)
      end

      context 'when localhost redirects are disabled' do
        before { Administrate::MCP.config.allow_localhost_redirects = false }

        it 'rejects http localhost' do
          expect(service.valid_redirect_uri?(application, 'http://localhost:54321/callback')).to be(false)
        end
      end
    end
  end

  describe 'exchanging a credential' do
    let(:token_class) { Administrate::MCP::OAuthAccessToken }

    def overlap(finder, credential, &)
      copies_read_before_either_exchange = Array.new(2) { credential.class.find(credential.id) }
      allow(credential.class).to receive(finder).and_return(*copies_read_before_either_exchange)

      Array.new(2, &)
    end

    def exchange_code(grant)
      service.exchange_authorization_code(code: grant.plaintext_token, code_verifier: 'test_verifier',
                                          redirect_uri: grant.redirect_uri, client_id: grant.application.client_id)
    end

    def refresh(token, client_id: token.application.client_id)
      service.exchange_refresh_token(refresh_token: token.plaintext_refresh_token, client_id:)
    end

    it 'refuses the credentials of an admin the host reports as no longer active, and leaves them unspent' do
      Administrate::MCP.config.admin_active = ->(_admin) { false }
      grant = create(:administrate_mcp_oauth_access_grant)
      token = create(:administrate_mcp_oauth_access_token)

      expect([exchange_code(grant), refresh(token)].map(&:error)).to eq(%w[invalid_grant invalid_grant])
      expect([grant, token].map { |credential| credential.reload.revoked? }).to eq([false, false])
    end

    it 'refuses the credentials of an admin whose row is gone' do
      grant = create(:administrate_mcp_oauth_access_grant)
      token = create(:administrate_mcp_oauth_access_token)
      [grant, token].each { |credential| credential.admin.delete }

      expect([exchange_code(grant), refresh(token)].map(&:error)).to eq(%w[invalid_grant invalid_grant])
    end

    it 'exchanges an authorization code once when two exchanges overlap' do
      grant = create(:administrate_mcp_oauth_access_grant)

      results = overlap(:find_by_token, grant) { exchange_code(grant) }

      expect(results.map(&:success?)).to eq([true, false])
      expect(results.last.error).to eq('invalid_grant')
      expect(token_class.count).to eq(1)
    end

    it 'exchanges a refresh token once when two exchanges overlap' do
      token = create(:administrate_mcp_oauth_access_token)

      results = overlap(:find_by_refresh_token, token) { refresh(token) }

      expect(results.map(&:success?)).to eq([true, false])
      expect(results.last.error).to eq('invalid_grant')
      expect(token_class.active.count).to eq(1)
    end

    context 'when the new token cannot be saved' do
      before { allow(token_class).to receive(:issue).and_raise(ActiveRecord::RecordNotSaved) }

      it 'leaves the authorization code usable' do
        grant = create(:administrate_mcp_oauth_access_grant)

        expect { exchange_code(grant) }.to raise_error(ActiveRecord::RecordNotSaved)
        expect(grant.reload).not_to be_revoked
      end

      it 'leaves the refresh token usable' do
        token = create(:administrate_mcp_oauth_access_token)

        expect { refresh(token) }.to raise_error(ActiveRecord::RecordNotSaved)
        expect(token.reload).not_to be_revoked
      end
    end
  end

  describe '#validate_authorize_params' do
    let(:application) { create(:administrate_mcp_oauth_application) }
    let(:challenge) { Base64.urlsafe_encode64(Digest::SHA256.digest('verifier'), padding: false) }

    def validate(overrides = {})
      service.validate_authorize_params(
        application:,
        redirect_uri: application.redirect_uris.first,
        code_challenge_method: 'S256',
        code_challenge: challenge, **overrides
      )
    end

    it 'accepts a well-formed request' do
      expect(validate).to be_nil
    end

    it 'rejects an unknown client' do
      expect(validate(application: nil)).to eq('Unknown client_id')
    end

    it 'rejects a non-S256 challenge method' do
      expect(validate(code_challenge_method: 'plain')).to eq('Unsupported code_challenge_method, must be S256')
    end

    it 'rejects a missing challenge' do
      expect([nil, ''].map { |code_challenge| validate(code_challenge:) }).to all(eq('code_challenge is required'))
    end

    it 'rejects a malformed challenge' do
      expect(validate(code_challenge: 'tooshort')).to eq('Invalid code_challenge format')
    end
  end
end
