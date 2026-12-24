# frozen_string_literal: true

require "spec_helper"

# What an unfired instanced fault's finding adds when its name was handed
# over as an enactment: how the handovers were addressed instead.
RSpec.describe Journeys::Journey::TestBench::HandoverHint do
  let(:journal) { Journeys::Journey::TestBench::Journal.new }

  def effect(*parts) = Journeys::Journey::Effect[*parts]

  def hand_over(*instances)
    instances.each {|instance| journal.record(kind: :enactment, key: effect(:shelve, *instance)) }
  end

  def unfired(*parts)
    address = Journeys::Journey::Address[*parts]
    Journeys::Journey::TestBench::Findings::Finding.new(
      kind: :fault_unfired, address:, stage: nil, payload: {}
    )
  end

  def hint_for(finding) = described_class.new(finding, journal).to_s

  it "says nothing for a bare fault" do
    hand_over(4711)

    expect(hint_for(unfired(:shelve))).to eq("")
  end

  it "says nothing for a name never handed over" do
    expect(hint_for(unfired(:shelve, 4713))).to eq("")
  end

  it "says a name handed over bare carried no instance" do
    hand_over(nil, nil)

    expect(hint_for(unfired(:shelve, 4713))).to eq("; :shelve was handed over by name only, with no instance")
  end

  it "lists each instance once, in the order handed over" do
    hand_over(4712, 4711, 4712)

    expect(hint_for(unfired(:shelve, 4713))).to eq("; :shelve was handed over as shelve[4712], shelve[4711]")
  end

  it "lists at most three instances, then counts the rest" do
    hand_over(4711, 4712, 4714, 4715, 4716)

    expect(hint_for(unfired(:shelve, 4713)))
      .to eq("; :shelve was handed over as shelve[4711], shelve[4712], shelve[4714] and 2 more")
  end

  it "describes a String instance by its length" do
    hand_over("someone@example.com")

    expect(hint_for(unfired(:shelve, "other")))
      .to eq("; :shelve was handed over as shelve[<a String of 19 characters>]")
  end
end
