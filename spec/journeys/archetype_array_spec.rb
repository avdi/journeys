# frozen_string_literal: true

require "spec_helper"

# A member declared `snapshot runs: [Klass]` that was never assigned is nil,
# and a stage tells "not built yet" from "built, and empty" by that: the
# idiom is `@runs ||= build`. The array archetype keeps the difference across
# a store, as every other archetype does.
RSpec.describe Journeys::Archetype::Array do
  subject(:archetype) { Archetype([Time]) }

  let(:noon) { Time.utc(2026, 7, 26, 12) }

  it "converts each element by the element's archetype" do
    data = archetype.to_data([noon])

    expect(data).to eq(["2026-07-26T12:00:00.000000000Z"])
    expect(archetype.from_data(data)).to eq([noon])
  end

  it "keeps an empty array empty" do
    expect(archetype.from_data(archetype.to_data([]))).to eq([])
  end

  it "keeps nil nil, in both directions" do
    expect(archetype.to_data(nil)).to be_nil
    expect(archetype.from_data(nil)).to be_nil
  end

  it "restores an unassigned array member of a journey as nil" do
    party = Class.new do
      include Journeys::Journey
      def self.name = "ArrayParty"

      snapshot times: [Time]
      attr_reader :times

      stage def fill = @times ||= [Time.utc(2026, 7, 26, 12)]
    end

    restored = party.from_journey_snapshot(party.new.to_journey_snapshot)

    expect(restored.times).to be_nil
    expect(restored.traverse.times).to eq([noon])
  end
end
