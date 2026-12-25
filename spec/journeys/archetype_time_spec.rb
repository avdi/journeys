# frozen_string_literal: true

require "spec_helper"
require "json"

RSpec.describe "A Time snapshot member" do
  let(:archetype) { Journeys::Archetype.for(Time) }
  let(:moment) { Time.utc(2026, 3, 1, 12, 30, 15, 123_456.789r) }

  it "comes back a Time, to the nanosecond, after crossing a JSON column" do
    stored = JSON.parse(JSON.generate(at: archetype.to_data(moment))).fetch("at")

    expect(archetype.from_data(stored)).to eq(moment).and be_a(Time)
  end

  it "leaves nil alone, both ways" do
    expect([archetype.to_data(nil), archetype.from_data(nil)]).to eq([nil, nil])
  end

  it "is what a member declared as Time is captured and restored by" do
    journey = Class.new {
      include Journeys::Journey
      snapshot requested_at: Time
      attr_accessor :requested_at
    }
    run = journey.new.tap { it.requested_at = moment }
    members = JSON.parse(JSON.generate(Journeys::Journey::Snapshotter.new(journey: run).captured_members))

    expect(Journeys::Journey::Snapshotter.new(journey: run).restore_member(:requested_at, members.fetch("requested_at")))
      .to eq(moment)
  end
end
