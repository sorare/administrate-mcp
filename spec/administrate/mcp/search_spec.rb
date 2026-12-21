# frozen_string_literal: true

RSpec.describe Administrate::MCP::Search do
  def search(query)
    described_class.new(Widget.all, WidgetDashboard.new, query).run
  end

  it 'compares the text of a column without padding it' do
    expect(search('idget').to_sql).not_to include('CHAR(')
  end

  it 'finds a term within the first 256 characters of a column, and none after' do
    within = create(:widget, name: "#{'a' * 250}needle")
    create(:widget, name: "#{'a' * 251}needle")

    expect(search('NEEDLE')).to eq([within])
  end

  it 'ignores the spaces a value ends with' do
    create(:widget, name: 'needle ')

    expect(search('needle_')).to be_empty
  end
end
