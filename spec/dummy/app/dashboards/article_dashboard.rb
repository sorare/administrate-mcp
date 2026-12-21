# frozen_string_literal: true

require 'administrate/base_dashboard'

class ArticleDashboard < Administrate::BaseDashboard
  MCP_DESCRIPTION = 'Articles, the dummy app resource admin_resource_write creates and updates.'
  MCP_SKIPPED_ATTRIBUTES = %i[internal_note].freeze

  ATTRIBUTE_TYPES = {
    id: Field::String,
    title: Field::String,
    body: Field::Text,
    status: Field::Select.with_options(collection: Article.statuses.keys),
    metadata: MetadataField,
    published_at: Field::DateTime,
    author: Field::BelongsTo.with_options(class_name: 'Admin'),
    subject: Field::Polymorphic.with_options(classes: %w[Widget Gadget]),
    internal_note: Field::String,
    passcode: Field::Password,
    widgets: Field::HasMany,
    subtitle: TranslationsField,
    cover: PictureField,
    created_at: Field::DateTime,
    updated_at: Field::DateTime
  }.freeze

  COLLECTION_ATTRIBUTES = %i[id title status].freeze
  SHOW_PAGE_ATTRIBUTES = %i[id title body status metadata published_at author subject].freeze
  FORM_ATTRIBUTES = %i[title body status metadata published_at author subject internal_note passcode
                       widgets subtitle cover].freeze
end
