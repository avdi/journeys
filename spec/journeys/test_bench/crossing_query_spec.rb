# frozen_string_literal: true

require "spec_helper"

# Which journal crossings a reader asked for: by kind, and by a key that is
# an address or a plain name.
RSpec.describe Journeys::Journey::TestBench::CrossingQuery do
  let(:need) { Journeys::Journey::Need }
  let(:journal) { Journeys::Journey::TestBench::Journal.new }

  let!(:crossings) do
    [crossing(:need, :x), crossing(:need, need[:x, 3]), crossing(:need, need[:x, 4]),
     crossing(:need, :y), crossing(:companion, :x)]
  end
  let(:bare_x) { crossings[0] }
  let(:third_x) { crossings[1] }
  let(:fourth_x) { crossings[2] }

  def crossing(kind, key) = journal.record(kind:, key:)

  def matching(key, kind: :need, exact: false, among: crossings)
    query = described_class.new(kind:, key:, exact:)
    among.select {|candidate| query.admits?(candidate) }
  end

  it "matches every crossing of the kind for a nil key" do
    expect(matching(nil)).to eq(crossings.first(4))
  end

  it "matches every crossing for a nil key and a nil kind" do
    expect(matching(nil, kind: nil)).to eq(crossings)
  end

  it "matches every instance of a name for a bare address" do
    expect(matching(need[:x])).to eq([bare_x, third_x, fourth_x])
  end

  it "matches one instance for an instanced address" do
    expect(matching(need[:x, 3])).to eq([third_x])
  end

  it "matches a bare address only to bare crossings when exact" do
    expect(matching(need[:x], exact: true)).to eq([bare_x])
    expect(matching(need[:x, 3], exact: true)).to eq([third_x])
  end

  it "compares a String key as a plain name, without parsing it" do
    emitted = crossing(:emit, "tally.reported")

    expect(matching("tally.reported", kind: :emit, among: [emitted])).to eq([emitted])
  end

  it "matches every instance of a plain Symbol name, unchecked against the grammar" do
    odd = crossing(:excursion, :"Odd Name")

    expect(matching(:x)).to eq([bare_x, third_x, fourth_x])
    expect(matching(:"Odd Name", kind: :excursion, among: [odd])).to eq([odd])
  end

  it "matches a plain name only to bare crossings when exact" do
    expect(matching(:x, exact: true)).to eq([bare_x])
  end
end
