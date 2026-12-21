# frozen_string_literal: true

ActiveRecord::Schema[8.1].define(version: 0) do
  enable_extension 'pgcrypto'

  create_table :admins, id: :uuid, force: :cascade do |t|
    t.string :email, null: false
    t.string :role, null: false, default: 'viewer'
    t.timestamps
  end

  create_table :widgets, id: :uuid, force: :cascade do |t|
    t.uuid :admin_id
    t.string :name, null: false
    t.string :slug
    t.integer :status, null: false, default: 0
    t.integer :price
    t.boolean :featured, null: false, default: false
    t.string :secret
    t.jsonb :picture_data
    t.timestamps
  end

  create_table :articles, id: :uuid, force: :cascade do |t|
    t.uuid :author_id
    t.string :title, null: false
    t.text :body
    t.integer :status, null: false, default: 0
    t.jsonb :metadata
    t.datetime :published_at
    t.string :internal_note
    t.string :passcode
    t.string :subject_type
    t.uuid :subject_id
    t.string :edit_token
    t.jsonb :subtitle
    t.jsonb :settings
    t.string :featured_widget_slug
    t.boolean :live, null: false, default: true
    t.jsonb :cover_data
    t.timestamps
  end

  create_table :article_widgets, id: :uuid, force: :cascade do |t|
    t.uuid :article_id, null: false
    t.uuid :widget_id, null: false
  end

  create_table :gadgets, id: :uuid, force: :cascade do |t|
    t.uuid :widget_id, null: false
    t.string :label, null: false
    t.timestamps
  end
end
