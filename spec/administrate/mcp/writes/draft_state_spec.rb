# frozen_string_literal: true

RSpec.describe Administrate::MCP::Writes::DraftState do
  describe '.live_attributes' do
    it 'names a state enum out of its draft value' do
      expect(described_class.live_attributes(Article.new(status: :published, live: false))).to eq('status' => 'draft')
    end

    it 'names nothing for a record in its draft value' do
      expect(described_class.live_attributes(Article.new(status: :draft, live: false))).to be_empty
    end

    it 'names nothing for a model without a draft state' do
      expect(described_class.live_attributes(Gadget.new)).to be_empty
    end

    it 'names a configured live flag that is on' do
      Administrate::MCP.config.writes.live_flags = %w[featured]

      expect(described_class.live_attributes(Widget.new(featured: true))).to include('featured' => false)
    end

    it 'follows the configured draft states' do
      Administrate::MCP.config.writes.draft_states = %w[archived]

      expect(described_class.live_attributes(Widget.new(status: :draft))).to eq('status' => 'archived')
    end
  end

  describe '.sets_live_date?' do
    it 'tells a configured date that is set, and not one that is cleared' do
      expect(described_class.sets_live_date?('published_at' => [nil, Time.current])).to be(true)
      expect(described_class.sets_live_date?('published_at' => [Time.current, nil])).to be(false)
      expect(described_class.sets_live_date?('title' => %w[Before After])).to be(false)
    end
  end

  describe '.goes_live?' do
    it 'tells a state that leaves its draft value' do
      expect(described_class.goes_live?(Article, 'status' => %w[draft published])).to be(true)
    end

    it 'tells a live flag turned on' do
      Administrate::MCP.config.writes.live_flags = %w[featured]

      expect(described_class.goes_live?(Widget, 'featured' => [false, true])).to be(true)
    end

    it 'tells other changes apart' do
      expect(described_class.goes_live?(Article, 'title' => %w[Before After])).to be(false)
    end
  end
end
