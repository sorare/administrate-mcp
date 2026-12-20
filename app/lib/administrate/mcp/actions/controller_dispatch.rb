# frozen_string_literal: true

module Administrate
  module MCP
    module Actions
      # Runs an action without `run` through its own admin controller action, in the process, as the
      # admin's button would: an in-memory request to the action's route, on `config.actions.host`,
      # with the params as a form posts them, the admin signed in by `config.actions.sign_in`, and
      # `request.env['administrate_mcp.action']` set so the controller can tell the MCP from a browser.
      # The controller reads the params, authorizes with its own policy and runs its own logic, with
      # every before_action of an admin request. The outcome is read from the response: the flash
      # (notice and success, alert and error), the status, the file the action sends, or the text of
      # the page it renders.
      class ControllerDispatch
        Outcome = Struct.new(:status, :notices, :alerts, :location, :file, :page, keyword_init: true)

        TEXT_LIMIT = 20_000

        CONSTRAINTS_ERROR = 'The route of %<action>s does not accept the request the engine built: one of its ' \
                            'constraints refuses it, so nothing ran. Check config.actions.host and ' \
                            'config.actions.sign_in'

        # Prepended to the controller of one dispatch only: the request carries no CSRF token.
        module Overrides
          private

          def verified_request?
            true
          end
        end

        def initialize(action:, admin:, params:, record: nil)
          @action = action
          @admin = admin
          @record = record
          @values = FormValues.new(action, params)
        end

        def submit
          controller = dispatch
          raise ResourceForbiddenError, "Your admin roles do not let you #{@action.name} on #{@action.resource_name}" if
            controller.response.status == 401

          outcome(controller.response, controller.flash)
        ensure
          @values.close
        end

        private

        def dispatch
          route = @action.route!
          request = ActionDispatch::Request.new(request_env(route))
          raise InvalidArgumentError, format(CONSTRAINTS_ERROR, action: @action.name) unless route.accepts?(request)

          controller = route.controller_class.new
          controller.singleton_class.prepend(Overrides)
          controller.dispatch(route.action, request, controller.class.make_response!(request))
          controller
        end

        def request_env(route)
          AdminRequest.env(admin: @admin, path: route.path(@record&.id), method: route.verb,
                           path_parameters: path_parameters(route), form: @values.form)
        end

        def path_parameters(route)
          { controller: route.controller_path, action: route.action, id: @record&.id&.to_s }.compact
        end

        def outcome(response, flash)
          attachment = attachment?(response)
          Outcome.new(
            status: response.status,
            notices: messages(flash, :notice, :success),
            alerts: messages(flash, :alert, :error),
            location: (response.location if response.redirect?),
            file: (file(response) if attachment),
            page: (page_text(response) if !response.redirect? && !attachment && html?(response))
          )
        end

        def messages(flash, *keys)
          keys.flat_map { |key| Array(flash[key]) }.map(&:to_s).compact_blank
        end

        def attachment?(response)
          response.headers['Content-Disposition'].to_s.start_with?('attachment') ||
            (response.successful? && !html?(response) && response.media_type.present?)
        end

        def html?(response)
          response.media_type.to_s.include?('html')
        end

        def file(response)
          body = response.body.to_s
          text = response.media_type.to_s.match?(%r{\Atext/|json|csv|xml}) && body.bytesize <= TEXT_LIMIT
          {
            filename: response.headers['Content-Disposition'].to_s[/filename="?([^";]+)/, 1],
            content_type: response.media_type,
            size: body.bytesize,
            content: (body.dup.force_encoding(Encoding::UTF_8).scrub if text)
          }.compact
        end

        def page_text(response)
          document = Nokogiri::HTML(response.body.to_s)
          document.css('script, style').each(&:remove)
          root = document.at('main') || document.at('body')
          return '' unless root

          root.xpath('.//text()').map(&:text).join(' ').squish.truncate(TEXT_LIMIT)
        end
      end
    end
  end
end
