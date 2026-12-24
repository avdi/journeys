# frozen_string_literal: true

require "spec_helper"

RSpec.describe Journeys::Journey::TestBench::CompositeRegistry do
  subject(:composite) { described_class.new(group_layer, provisions) }

  let(:group_layer) { Journeys::Journey::TestBench::Registry.new }
  let(:provisions)  { Journeys::Journey::TestBench::Provisions.new }
  let(:scout)        { Data.define(:journey).new(journey: nil) }

  it "answers for a name either side registers" do
    group_layer.register(:only_grouped) { :from_the_group }
    provisions.provide(only_provided: :from_the_example)

    expect(composite).to be_answers(:only_grouped)
    expect(composite).to be_answers(:only_provided)
  end

  it "prefers the example's own provisions over a group layer that also answers" do
    group_layer.register(:contested) { :from_the_group }
    provisions.provide(contested: :from_the_example)

    expect(composite.resolve(:contested, scout)).to eq(:from_the_example)
  end

  it "falls to the group layer for a name the example never provided" do
    group_layer.register(:only_grouped) { :from_the_group }

    expect(composite.resolve(:only_grouped, scout)).to eq(:from_the_group)
  end

  it "an example's name-level provision beats a group's instanced one" do
    group_layer.register(Journeys::Journey::Need[:contested, 3]) { :from_the_group }
    provisions.provide(contested: :from_the_example)

    expect(composite.resolve(Journeys::Journey::Need[:contested, 3], scout)).to eq(:from_the_example)
  end
end
