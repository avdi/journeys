# frozen_string_literal: true

require "spec_helper"

# The test harness's own enactor: every handover is written to the manifest,
# and a passed-through name additionally runs its action (ADR-0006).
RSpec.describe Journeys::Journey::PassthroughEnactor do
  subject(:enactor) { described_class.new }

  describe "#call" do
    it "records every handover without running the action" do
      ran = false
      enactor.call(:confirm_items, [], { items: %i[a b] }, -> { ran = true })

      expect(enactor.manifest.first).to have_attributes(name: :confirm_items, kwargs: { items: %i[a b] })
      expect(ran).to be(false)
    end

    it "runs the action, and only the action, for a passed-through name" do
      enactor = described_class.new(passthrough: [:confirm_items])
      ran = false
      enactor.call(:confirm_items, [], {}, -> { ran = true })

      expect(ran).to be(true)
      expect(enactor.delivered).to eq([:confirm_items])
    end
  end

  describe "#for_effect" do
    let(:effect) { Journeys::Journey::Effect }

    it "files an Effect's instance on the manifest entry" do
      enactor.for_effect(effect[:store_canonical_item, 4711], [], { item_id: 4711 }, -> { })

      expect(enactor.manifest.first)
        .to have_attributes(name: :store_canonical_item, instance: 4711, kwargs: { item_id: 4711 })
    end

    it "runs the action for a passed-through name, and records the name delivered" do
      enactor = described_class.new(passthrough: [:store_canonical_item])
      ran = false
      enactor.for_effect(effect[:store_canonical_item, 4711], [], {}, -> { ran = true })

      expect(ran).to be(true)
      expect(enactor.delivered).to eq([:store_canonical_item])
    end

    it "files a bare entry for call(name, ...)" do
      enactor.call(:confirm_items, [], {}, -> { })

      expect(enactor.manifest.first).to have_attributes(name: :confirm_items, instance: nil)
    end
  end

  describe "an Enactment" do
    it "is a name, an instance, and the filed payload, the instance nil unless given" do
      entry = Journeys::Journey::Enactment.new(name: :confirm_items, args: [], kwargs: {})

      expect(entry.to_h).to eq(name: :confirm_items, instance: nil, args: [], kwargs: {})
    end
  end

  # A journey files as itself; everything else is copied, one dup deep past
  # a Hash, Array or Set, so a manifest entry stays what it was at the
  # moment of handover regardless of what the stage goes on to do with it.
  describe "filing a handover" do
    it "files a Hash value as it stood at the moment of handover, not as the caller goes on to mutate it" do
      item = { title: "Concert" }
      enactor.call(:store_item, [], { item: }, -> { })
      item[:title] = "Concert, rescheduled"

      expect(enactor.manifest.first.kwargs[:item][:title]).to eq("Concert")
    end

    it "files an Array value the same way, positionally" do
      names = ["first"]
      enactor.call(:mark, [names], {}, -> { })
      names << "second"

      expect(enactor.manifest.first.args).to eq([["first"]])
    end

    it "files a journey as itself, by reference, rather than copying it" do
      journey = Class.new { include Journeys::Journey }.new
      enactor.call(:charge, [], { source: journey }, -> { })

      expect(enactor.manifest.first.kwargs[:source]).to be(journey)
    end
  end

  describe "#for_transact" do
    let(:effect) { Journeys::Journey::Effect[:relaunch_chunk, 3] }
    let(:answers) { Journeys::Journey::TestBench::Provisions.new.tap {|table| table.provide(relaunch_chunk: 4711) } }

    it "files the handover and runs the action for a passed-through name" do
      enactor = described_class.new(passthrough: [:relaunch_chunk], answers:)
      answer = enactor.for_transact(effect, [], { chunk: 3 }, ->(chunk:) { chunk * 10 })

      expect(answer).to eq(30)
      expect(enactor.manifest.sole).to have_attributes(name: :relaunch_chunk, instance: 3,
                                                       kwargs: { chunk: 3 })
      expect(enactor.delivered).to eq([:relaunch_chunk])
    end

    it "answers from answers: without running the action" do
      enactor = described_class.new(answers:)
      ran = false
      answer = enactor.for_transact(effect, [], { chunk: 3 }, ->(**) { ran = true })

      expect([answer, ran, enactor.manifest.size]).to eq([4711, false, 1])
    end

    it "refuses a transact nothing answers, rather than inventing an answer" do
      expect { enactor.for_transact(effect, [], { chunk: 3 }, ->(**) { 1 }) }
        .to raise_error(Journeys::Journey::UnmetNeed, /unprovided transact relaunch_chunk\[3\]/)
    end
  end
end
