# frozen_string_literal: true

require "spec_helper"

# The bench's minter: each fresh ask of a name is numbered 1, 2, 3, … so a
# spec can name the nth ask.
RSpec.describe Journeys::Journey::TestBench::SequentialMinter do
  subject(:minter) { described_class.new }

  it "mints 1, 2, 3 for one name" do
    expect(Array.new(3) { minter.mint(:roll) }).to eq([1, 2, 3])
  end

  it "counts each name separately" do
    minter.mint(:roll)
    minter.mint(:roll)

    expect(minter.mint(:token)).to eq(1)
    expect(minter.mint(:roll)).to eq(3)
  end
end
