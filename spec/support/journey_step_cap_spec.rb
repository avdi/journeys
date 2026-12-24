# frozen_string_literal: true

require "spec_helper"

# The step cap (ADR-0019): the loop's own confession, rather than a stuck CI job.
RSpec.describe "type: :journey step cap", type: :journey do # rubocop:disable RSpec/DescribeClass
  # :reek:UtilityFunction — spec-local fixture builder holds no state.
  def looping_journey
    Class.new do
      include Journeys::Journey
      def self.name = "StepCapProbe"

      stage def round_and_round = stage(:round_and_round)
    end.new
  end

  it "stops an infinite stage loop instead of hanging" do
    step_cap 10

    expect { looping_journey.traverse }
      .to raise_error(Journeys::Journey::StepCapExceeded, /exceeded 10 stage attempts/)
  end

  it "carries the tail of the log, which is what says where it was going round" do
    step_cap 10
    looping_journey.traverse
  rescue Journeys::Journey::StepCapExceeded => caught
    expect(caught.tail.last(3)).to all(eq("round_and_round"))
  end

  it "is in the StageError family, so no snag path swallows it" do
    expect(Journeys::Journey::StepCapExceeded.ancestors)
      .to include(Journeys::Journey::StageError)
  end

  it "counts across the tree, so a loop inside a child is caught too" do
    step_cap 10
    child = looping_journey
    owner = Class.new do
      include Journeys::Journey
      def self.name = "StepCapOwnerProbe"

      define_method(:worker) { child }
      stage def delegate = excurse(worker)
    end.new

    expect { owner.traverse }.to raise_error(Journeys::Journey::StepCapExceeded)
  end

  it "leaves an ordinary walk alone" do
    journey = Class.new do
      include Journeys::Journey
      def self.name = "StepCapShortProbe"

      stage def once = :done
    end.new

    expect { journey.traverse }.not_to raise_error
  end
end
