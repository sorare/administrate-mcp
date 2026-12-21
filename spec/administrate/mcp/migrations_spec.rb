# frozen_string_literal: true

RSpec.describe 'Migrations' do
  let(:connection) { ActiveRecord::Base.connection }
  let(:admin_class) { Class.new(ApplicationRecord) { self.table_name = 'host_admins' } }
  let(:owned_tables) do
    %w[api_keys feedbacks oauth_access_grants oauth_access_tokens upload_batches].map do |name|
      "administrate_mcp_#{name}"
    end
  end

  def in_new_host(id:)
    ActiveRecord::Base.transaction do
      connection.execute('CREATE SCHEMA new_host')
      connection.execute('SET LOCAL search_path TO new_host')
      connection.create_table(:host_admins, id:)
      Dir[File.expand_path('../../../db/migrate/*.rb', __dir__)].each { |file| load file }
      engine_migrations.each { |migration| migration.new.exec_migration(connection, :up) }
      yield
      raise ActiveRecord::Rollback
    end
  end

  def engine_migrations
    ActiveRecord::Migration.descendants.select { |klass| klass.name&.start_with?('CreateAdministrate') }
  end

  def admin_column_types(column = 'admin_id')
    owned_tables.map { |table| connection.columns(table).find { |found| found.name == column }.sql_type }.uniq
  end

  before do
    stub_const('HostAdmin', admin_class)
    Administrate::MCP.config.admin_class_name = 'HostAdmin'
  end

  %w[bigint uuid].each do |type|
    it "gives the admin column the type of a #{type} admin primary key" do
      in_new_host(id: type.to_sym) { expect(admin_column_types).to eq([type]) }
    end
  end

  it 'takes the configured type without loading the admin class' do
    Administrate::MCP.config.admin_class_name = 'MissingAdmin'
    Administrate::MCP.config.admin_foreign_key_type = 'character varying'

    in_new_host(id: :bigint) { expect(admin_column_types).to eq(['character varying']) }
  end
end
