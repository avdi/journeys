# frozen_string_literal: true

require "spec_helper"

# `ticks(from:, every:)` (ADR-0040): the series `provide_fresh` reads by the
# minted instance, one tick per fresh ask.
RSpec.describe Journeys::Journey::TestBench::Ticks do
  let(:from) { Time.utc(2000, 1, 1) }

  it "reads `from` at the first ask and steps by `every` after it" do
    ticks = described_class.new(from:, every: 300)

    expect([1, 2, 3].map {|nth| ticks.at(nth) }).to eq([from, from + 300, from + 600])
  end

  it "is a block taking the minted instance" do
    block = described_class.new(from:, every: 300).to_proc

    expect(Journeys::Journey::DefaultArity.of(block)).to have_attributes(requires_instance?: true)
    expect(block.call(2)).to eq(from + 300)
  end

  it "requires both keywords" do
    expect { described_class.new(from:) }.to raise_error(ArgumentError, /missing keyword: :every/)
  end
end
