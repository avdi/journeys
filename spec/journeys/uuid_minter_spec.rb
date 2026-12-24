# frozen_string_literal: true

require "spec_helper"

# ADR-0038: the production minter names each fresh ask with a random UUID.
RSpec.describe Journeys::Journey::UuidMinter do
  subject(:minter) { described_class.new }

  let(:need_address) { Journeys::Journey::Need }
  let(:mints) { Array.new(10_000) { minter.mint(:roll) } }

  it "mints a String that Need accepts as an instance and that round-trips through its written form" do
    need = need_address.new(name: :roll, instance: minter.mint(:roll))

    expect(need.instance).to be_a(String)
    expect(need_address.coerce(need.to_s)).to eq(need)
  end

  it "never mints an all-digit String, brackets, or whitespace" do
    refused = mints.select {|instance|
      Journeys::Journey::Address::STRING_RULES.any? {|pattern, _| instance.match?(pattern) }
    }

    expect(refused).to be_empty
  end

  it "never mints the same instance twice in 10_000 mints" do
    expect(mints.uniq.size).to eq(mints.size)
  end

  it "derives nothing from the name it is given" do
    name = instance_double(Symbol)
    first = minter.mint(name)
    other = minter.mint(:other)

    expect(first).not_to eq(other)
    expect([first, other]).to all(match(/\A\h{8}-\h{4}-4\h{3}-[89ab]\h{3}-\h{12}\z/))
  end
end
