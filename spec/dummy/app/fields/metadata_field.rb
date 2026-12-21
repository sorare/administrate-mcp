# frozen_string_literal: true

require 'administrate/field/base'

# Stands in for a host's JSON field: its form posts JSON text, and it describes its value with a
# JSON schema, both registered with `config.writes.register_field`.
class MetadataField < Administrate::Field::Base
  SCHEMA = {
    'type' => 'object',
    'properties' => { 'tags' => { 'type' => 'array', 'items' => { 'type' => 'string' } } },
    'additionalProperties' => false
  }.freeze

  def schema
    SCHEMA
  end
end
