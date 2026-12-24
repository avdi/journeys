# frozen_string_literal: true

require "spec_helper"

# §D.6: a recording null the provisioner's last rung answers with.
RSpec.describe Journeys::Journey::TestBench::StandIn do
  subject(:stand_in) { described_class.new(Journeys::Journey::Need[:completion], journal:) }

  let(:journal) { Journeys::Journey::TestBench::Journal.new }

  it "is truthy" do
    expect(stand_in).not_to be_nil
    expect(!stand_in).to be(false)
  end

  it "answers any message with another stand-in" do
    expect(stand_in.succeeded?).to be_a(described_class)
    expect(stand_in.anything_at_all(1, two: 2) { 3 }).to be_a(described_class)
  end

  it "claims to respond to anything" do
    # `respond_to?` itself is Kernel's, unavailable on a BasicObject, and
    # `respond_to_missing?` is private by Ruby's own convention (the same as
    # `initialize`) — bind+call is what `Object#respond_to?` does internally
    # to reach it regardless.
    predicate = described_class.instance_method(:respond_to_missing?).bind(stand_in)

    expect(predicate.call(:whatever, false)).to be(true)
  end

  it "journals the first message" do
    stand_in.succeeded?

    expect(journal.stand_ins_asked).to eq([["completion", :succeeded?]])
  end

  it "journals every message after the first, in order" do
    stand_in.usage.total_tokens

    expect(journal.stand_ins_asked).to eq([["completion", :usage], ["completion", :total_tokens]])
  end

  it "is not a finding until it is messaged" do
    expect(journal.findings).to be_empty
  end

  it "becomes a finding once messaged" do
    stand_in.succeeded?

    finding = journal.findings.find {|f| f.kind == :stand_in_asked }
    expect(finding.key).to eq(:completion)
    expect(finding.payload[:message]).to eq(:succeeded?)
  end

  it "inspects with its key and path" do
    child = stand_in.usage

    expect(stand_in.inspect).to eq("#<StandIn completion>")
    expect(child.inspect).to eq("#<StandIn completion.usage>")
  end

  it "inspects as its written address" do
    instanced = described_class.new(Journeys::Journey::Need[:completion, 3], journal:)

    expect(instanced.usage.inspect).to eq("#<StandIn completion[3].usage>")
  end

  it "inspects a String instance by its length" do
    instanced = described_class.new(Journeys::Journey::Need[:completion, "a@b.c"], journal:)

    expect(instanced.inspect).to eq("#<StandIn completion[<a String of 5 characters>]>")
  end

  it "journals a message under its written address" do
    described_class.new(Journeys::Journey::Need[:completion, 3], journal:).succeeded?

    expect(journal.stand_ins_asked).to eq([["completion[3]", :succeeded?]])
  end

  it "renders the same as to_s" do
    expect(stand_in.to_s).to eq(stand_in.inspect)
  end
end
