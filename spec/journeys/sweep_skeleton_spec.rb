# frozen_string_literal: true

require "spec_helper"
require "journeys/sweep"

module SweepSkeletonFixtures
  class Relay
    include Journeys::Journey
    def self.name = "SweepSkeletonFixtures::Relay"

    stage def relay = nil
  end
end

# The sweep's per-stage skeleton, pasted as printed, drives the bench.
# rubocop:disable RSpec/SpecFilePathFormat -- the bench needs the fixture as described_class
RSpec.describe SweepSkeletonFixtures::Relay, type: :journey do
  subject(:relay) { described_class.new }

  def unwalked_report
    Journeys::Journey::Sweep.new(atlas: [described_class],
                                     walked: { trials: [], full_walks: [described_class.name] })
      .tap(&:traverse!).to_s
  end

  it "runs the walk the sweep's per-stage skeleton tells an author to paste" do
    pasted = unwalked_report[/walk\(:relay[^)]*\)/]

    expect(instance_eval(pasted, __FILE__, __LINE__)).to be_past(:relay)
  end
end
# rubocop:enable RSpec/SpecFilePathFormat
