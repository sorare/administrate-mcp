# frozen_string_literal: true

class CreateAdministrateModelContextProtocolFeedbacks < ActiveRecord::Migration[8.1]
  def change
    admin_foreign_key = Administrate::MCP.config.admin_foreign_key
    admin_foreign_key_type = Administrate::MCP.config.admin_foreign_key_type

    create_table :administrate_mcp_feedbacks, id: :uuid, if_not_exists: true do |t|
      t.column admin_foreign_key, admin_foreign_key_type
      t.uuid :api_key_id
      t.integer :category, null: false
      t.string :resource_name
      t.text :suggestion, null: false
      t.integer :status, null: false, default: 0

      t.timestamps
    end

    add_index :administrate_mcp_feedbacks, admin_foreign_key, if_not_exists: true
    add_index :administrate_mcp_feedbacks, :api_key_id, if_not_exists: true
  end
end
