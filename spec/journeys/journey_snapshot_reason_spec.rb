# frozen_string_literal: true

require "spec_helper"
require "json"

# A journey held as another's member is stored as a plain hash, and a store
# that writes JSON turns a Symbol into a String. A parent matches on a
# child's reason (`in Trouble(reason: :rejected)`), so the reason a child
# ended on is a Symbol again after the store, as a Durable run's is.
RSpec.describe "a member journey's reason across a JSON store" do
  let(:refused) do
    Class.new { include Journeys::Journey; stage def ask = fail!(:rejected) }
  end

  let(:muddled) do
    Class.new { include Journeys::Journey; stage def ask = fail!("no such press") }
  end

  def through_json(journey) = journey.class.from_journey_snapshot(JSON.parse(JSON.generate(journey.to_journey_snapshot)))

  it "restores a Symbol reason as a Symbol" do
    restored = through_json(refused.new.tap { _1.traverse(on_error: :return) })

    expect(restored).to be_failed
    expect(restored.error).to eq(:rejected)
  end

  it "leaves a String reason a String" do
    restored = through_json(muddled.new.tap { _1.traverse(on_error: :return) })

    expect(restored.error).to eq("no such press")
  end
end
