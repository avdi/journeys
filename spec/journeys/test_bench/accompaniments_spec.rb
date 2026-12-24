# frozen_string_literal: true

require "spec_helper"

# The example-scope `accompany` answers a bare traversal reads, through the
# outfit's plain `companions[name]` protocol.
RSpec.describe Journeys::Journey::TestBench::Accompaniments do
  subject(:accompaniments) { described_class.new }

  it "answers a value accompanied by pair" do
    accompaniments.accompany(courier: :fake_courier)

    expect(accompaniments[:courier]).to eq(:fake_courier)
  end

  it "calls a factory once, handing every read the same answer" do
    calls = []
    accompaniments.accompany(:courier) { calls.push(:built) && Object.new }

    first = accompaniments[:courier]

    expect(accompaniments[:courier]).to be(first)
    expect(calls).to eq([:built])
  end

  it "returns a Method value uncalled" do
    maker = Object.new.method(:object_id)
    accompaniments.accompany(courier: maker)

    expect(accompaniments[:courier]).to be(maker)
  end

  it "raises for a name nothing accompanied, naming the one fix a bare traversal has" do
    expect { accompaniments[:courier] }.to raise_error(
      Journeys::Journey::UnmetCompanion,
      "companion :courier: this example accompanied nothing by that name; a bare traversal " \
      "reads only the example's own accompany(:courier) { … }, and a retrace reads the " \
      "group's and the standing ones too"
    )
  end

  it "refuses name: value pairs given with a block" do
    expect { accompaniments.accompany(other: :value) { :courier } }
      .to raise_error(ArgumentError, "accompany takes a block or name: value pairs, not both")
  end

  it "refuses a block for more than one name" do
    expect { accompaniments.accompany(:courier, :other) { :courier } }
      .to raise_error(ArgumentError, "accompany(…) { … } accompanies one name; give each its own")
  end

  it "refuses a block that wants an argument" do
    expect { accompaniments.accompany(:courier) {|_journey| :courier } }
      .to raise_error(ArgumentError, /an accompany block takes no arguments/)
  end

  it "refuses accompanying nil" do
    expect { accompaniments.accompany(courier: nil) }
      .to raise_error(ArgumentError, /an optional companion cannot be made absent here; nil means unanswered/)
  end

  it "refuses a factory that answers nil" do
    accompaniments.accompany(:courier) { nil }

    expect { accompaniments[:courier] }
      .to raise_error(Journeys::Journey::UnmetCompanion, /companion :courier answered nil/)
  end
end
