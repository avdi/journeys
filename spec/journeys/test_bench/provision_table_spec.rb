# frozen_string_literal: true

require "spec_helper"

# The one rule every bench store answers by: an address's own entry, else
# its name's entry, which serves every instance.
RSpec.describe Journeys::Journey::TestBench::ProvisionTable do
  subject(:table) { described_class.new }

  let(:need) { Journeys::Journey::Need }

  it "matches an instanced entry ahead of the name entry" do
    table.store(need[:answer], :every_answer)
    table.store(need[:answer, 3], :third_answer)

    expect(table.match(need[:answer, 3]).value).to eq(:third_answer)
  end

  it "matches the name entry for any other instance" do
    table.store(need[:answer], :every_answer)
    table.store(need[:answer, 3], :third_answer)

    expect(table.match(need[:answer, 4]).value).to eq(:every_answer)
    expect(table.match(:answer).value).to eq(:every_answer)
  end

  it "names the entry that answered" do
    table.store(need[:answer], :every_answer)
    table.store(need[:answer, 3], :third_answer)

    expect(table.match(need[:answer, 3]).address).to eq(need[:answer, 3])
    expect(table.match(need[:answer, 4]).address).to eq(need[:answer])
  end

  it "answers nil when neither exists" do
    table.store(need[:answer, 3], :third_answer)

    expect(table.match(need[:answer, 4])).to be_nil
    expect(table.match(:answer)).to be_nil
    expect(table.answers?(:answer)).to be(false)
  end

  it "replaces the entry when an address is stored again" do
    table.store(need[:answer, 3], :first)
    table.store(need[:answer, 3], :second)

    expect(table.match(need[:answer, 3]).value).to eq(:second)
  end

  it "answers a stored nil as a match" do
    table.store(:answer, nil)

    expect(table.answers?(:answer)).to be(true)
    expect(table.match(:answer).value).to be_nil
  end
end
