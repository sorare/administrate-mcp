# frozen_string_literal: true

class Article < ApplicationRecord
  belongs_to :author, class_name: 'Admin', optional: true
  belongs_to :subject, polymorphic: true, optional: true

  enum :status, { draft: 0, published: 1 }

  validates :title, presence: true
end
