# frozen_string_literal: true

require "pp"
require "spec_helper"

RSpec.describe Journeys::Journey do
  let(:journey_class) do
    Class.new do
      include Journeys::Journey
      def self.name = "InspectProbe"

      def initialize(secret:) = @secret = secret

      stage def keep = nil
    end
  end

  it "inspects as its class and where it stands, and never its members" do
    journey = journey_class.new(secret: "private body text")

    expect(journey.inspect).to eq("#<InspectProbe stage: :embark>")
    expect(journey.pretty_inspect).to eq("#<InspectProbe stage: :embark>\n")
  end
end
