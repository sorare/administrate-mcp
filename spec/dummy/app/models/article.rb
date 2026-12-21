# frozen_string_literal: true

class Article < ApplicationRecord
  include PictureUploader::Attachment(:cover)

  belongs_to :author, class_name: 'Admin', optional: true
  belongs_to :subject, polymorphic: true, optional: true
  belongs_to :featured_widget, class_name: 'Widget', primary_key: :slug, foreign_key: :featured_widget_slug,
                               inverse_of: false, optional: true
  has_many :article_widgets, dependent: :delete_all
  has_many :widgets, through: :article_widgets

  store_accessor :settings, :audience
  attr_writer :import_url, :reviewer

  before_create { self.edit_token ||= SecureRandom.hex(8) }

  enum :status, { draft: 0, published: 1 }

  validates :title, presence: true

  def reviewer
    author
  end

  def headline
    title
  end
end
