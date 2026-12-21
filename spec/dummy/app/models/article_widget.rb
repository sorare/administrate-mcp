# frozen_string_literal: true

class ArticleWidget < ApplicationRecord
  belongs_to :article
  belongs_to :widget
end
