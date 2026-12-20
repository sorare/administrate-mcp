# frozen_string_literal: true

require 'administrate/field/base'

# Stands in for a host field whose form posts one input per locale, a nested hash its registered
# schema describes.
class TranslationsField < Administrate::Field::Base
  LOCALES = %w[en fr].freeze
  SCHEMA = {
    'type' => 'object',
    'properties' => LOCALES.index_with { { 'type' => 'string' } },
    'additionalProperties' => false
  }.freeze

  def self.permitted_attribute(attribute, _options = nil)
    { attribute => LOCALES }
  end
end
