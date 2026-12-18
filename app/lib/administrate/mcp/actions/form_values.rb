# frozen_string_literal: true

module Administrate
  module MCP
    module Actions
      # Turns the params of a call into what an action receives. A file param becomes an
      # `ActionDispatch::Http::UploadedFile`, from the text of the file or from an object with a
      # `filename` and either `content` (text) or `base64` (binary). For an action routed through its
      # controller, every other value is form-encoded, as a browser posts it: scalars become strings,
      # and null the empty string of a cleared field.
      # `close` deletes the temporary files.
      class FormValues
        def initialize(action, params)
          @action = action
          @params = params.to_h.deep_stringify_keys
          @tempfiles = []
        end

        def form
          @params.to_h { |key, value| [key, file_or(key, value) { form_value(value) }] }
        end

        def typed
          @params.to_h { |key, value| [key, file_or(key, value) { value }] }
        end

        def close
          @tempfiles.each(&:close!)
        end

        private

        def file_or(key, value)
          return yield unless @action.file_param?(key)

          value.is_a?(Array) ? value.map { |item| uploaded_file(key, item) } : uploaded_file(key, value)
        end

        def form_value(value)
          case value
          when Hash then value.transform_values { |item| form_value(item) }
          when Array then value.map { |item| form_value(item) }
          when nil then ''
          else value.to_s
          end
        end

        def uploaded_file(key, value)
          value = { 'filename' => @action.default_filename(key), 'content' => value } if value.is_a?(String)
          filename = value.fetch('filename').to_s
          tempfile = Tempfile.new(['administrate_mcp', File.extname(filename)], binmode: true)
          @tempfiles << tempfile
          tempfile.write(value['base64'] ? value['base64'].unpack1('m0') : value['content'].to_s)
          tempfile.rewind
          ActionDispatch::Http::UploadedFile.new(
            tempfile:,
            filename:,
            type: Rack::Mime.mime_type(File.extname(filename), 'application/octet-stream')
          )
        rescue ArgumentError, KeyError, NoMethodError
          raise InvalidArgumentError, "#{key}: give the text of the file, or an object with filename and either " \
                                      'content or base64'
        end
      end
    end
  end
end
