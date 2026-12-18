# frozen_string_literal: true

module Administrate
  module MCP
    module Tools
      # Lets MCP users report improvements (misleading descriptions, missing filters, etc.).
      # Open to every authenticated admin: reporting a bad description is not a privileged action.
      class ReportImprovement < BaseTool
        tool_name 'report_mcp_improvement'
        requires_roles
        description 'Report an improvement for the MCP server (misleading description, missing filter, ' \
                    'bad serialization, missing resource, etc.). Use missing_view when the person needed to ' \
                    'browse, compare or act on a result and plain text was a poor fit for it. Use ' \
                    'write_rejected when a write tool refused a change the person needed, and write_mismatch ' \
                    'when what it previewed or saved differed from what was asked. Use missing_action, without ' \
                    'waiting to be asked, whenever the person asks for an admin action no tool offers, such as ' \
                    'a button in the admin UI, a CSV upload or a batch action: name the resource in resource_name ' \
                    'and the action and what it was for in suggestion.'

        input_schema(
          properties: {
            category: {
              type: 'string',
              enum: FeedbackCategories::CATEGORIES.keys,
              description: 'The type of improvement being reported.'
            },
            resource_name: {
              type: 'string',
              description: 'The resource this feedback relates to (optional).'
            },
            suggestion: {
              type: 'string',
              description: 'A detailed description of the improvement.'
            }
          },
          required: %w[category suggestion]
        )

        def self.execute(admin:, category:, suggestion:, resource_name: nil)
          result = Administrate::MCP::ReportImprovement.call(admin:, category:, suggestion:, resource_name:)

          return error_response(result.errors.join(', ')) unless result.success?

          payload = { status: 'created' }
          payload[:feedback_id] = result.report.record.id if result.report.record

          json_response(payload)
        end
      end
    end
  end
end
