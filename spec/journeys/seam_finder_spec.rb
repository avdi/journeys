# frozen_string_literal: true

require "spec_helper"
require "journeys/seam_finder"

RSpec.describe Journeys::Journey::SeamFinder do
  # A small journey with one chapter worth extracting (`rank..polish`) and,
  # around it, one stage for each blocker the finder reports.
  before do
    stub_const("SeamProbe", Class.new do
      include Journeys::Journey::Durable

      field :account_id
      field :ranked_count

      snapshot :items, :ranked, :draft

      stage def gather = @items = item_source

      stage def rank = @ranked = top(@items)

      stage def write = @draft = need(:@draft) { "draft of #{@ranked.size} for #{account_id}" }

      stage def polish = @draft = "#{@draft}!"

      stage def count = self.ranked_count = @items.size

      stage def reread
        return stage :gather unless @items

        @draft
      end

      stage def hand_off = Recorder.new(self)

      stage def give_up = fail!(:nothing)

      stage def deliver = send_draft(draft: @draft)

      need(:item_source) { [] }

      enact def send_draft!(draft:) = draft

      def top(items) = items.first(3)
    end)
  end

  def seam(first, last) = described_class.seam(SeamProbe, first, last)

  describe ".seam" do
    it "names what a clean chapter takes in, hands back and keeps to itself" do
      chapter = seam(:rank, :polish)

      expect(chapter).to have_attributes(inputs: %i[@items account_id], product: [:@draft],
                                         local: [:@ranked], blockers: [])
    end

    it "reads through the class's own helpers, not just the stage" do
      expect(seam(:rank, :rank).inputs).to eq([:@items])
    end

    it "reads a memo as a read and a write of its ivar" do
      expect(seam(:write, :write)).to have_attributes(inputs: %i[@ranked account_id], product: [:@draft])
    end

    it "reports what the window reaches" do
      expect(seam(:gather, :rank).reached).to eq([:item_source])
      expect(seam(:deliver, :deliver).reached).to eq([:send_draft])
    end

    def blocker(first, last = first) = seam(first, last).blockers.to_h(&:deconstruct)

    it "blocks a write of the parent's own field" do
      expect(blocker(:count)).to eq(field_write: [:ranked_count])
    end

    it "blocks a diversion to a stage outside the window, but not one inside it" do
      expect(blocker(:reread)).to include(diversion_out: [:gather])
      expect(blocker(:gather, :reread)).not_to include(:diversion_out)
    end

    it "blocks handing self to a collaborator, naming the call" do
      expect(blocker(:hand_off)).to eq(self_escape: [:"Recorder.new"])
    end

    it "blocks a window that ends the run" do
      expect(blocker(:give_up)).to eq(ending: [:fail!])
    end

    it "blocks an ivar assigned both inside and outside the window" do
      expect(blocker(:polish)).to include(shared_write: [:@draft])
    end

    it "refuses a stage the journey doesn't have" do
      expect { seam(:rank, :nope) }.to raise_error(ArgumentError, /no stage :nope/)
    end

    it "prints the report the rake task shows" do
      expect(seam(:rank, :polish).to_s).to eq(<<~REPORT.chomp)
        SeamProbe rank..polish
          inputs      @items account_id
          product     @draft
          local       @ranked
          reaches     —
          blockers    none
      REPORT
    end
  end

  describe ".candidates" do
    it "lists only windows with no blocker and at most one product" do
      windows = described_class.candidates(SeamProbe).map { [_1.inside.first, _1.inside.last] }

      expect(windows).to include(%i[rank polish])
      expect(windows).not_to include(%i[polish count], %i[reread hand_off])
    end
  end
end
