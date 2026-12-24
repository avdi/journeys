# frozen_string_literal: true

require "spec_helper"

# rubocop:disable RSpec/MultipleDescribes -- one described class per fixture

module NeedReaskedFixtures
  class Stamper
    include Journeys::Journey
    def self.name = "NeedReaskedFixtures::Stamper"

    def initialize(records:) = @records = records

    stage def stamp = @stamped = @records.map { need(:summary) }

    need(:summary) { "summary" }
  end

  class NamedStamper
    include Journeys::Journey
    def self.name = "NeedReaskedFixtures::NamedStamper"

    def initialize(records:) = @records = records

    stage def stamp = @stamped = @records.map { need(:summary, _1) }

    need(:summary) {|id| "summary #{id}" }
  end
end

RSpec.describe NeedReaskedFixtures::Stamper, type: :journey do
  subject(:run) { described_class.new(records: [1, 2]) }

  it "fails strict on the loop's second ask, and the run is not snagged" do
    provide(:summary) { "summary" }
    expect { walk(:stamp) }
      .to raise_error(Journeys::Journey::Diagnostics::Complaint,
                      /\ANeedReaskedFixtures::Stamper asked :summary twice in one attempt at :stamp — /)
    expect(run).not_to be_snagged
  end
end

RSpec.describe NeedReaskedFixtures::NamedStamper, type: :journey do
  subject(:run) { described_class.new(records: [1, 2]) }

  it "asks each address once per attempt, and again on the retry" do
    provide(:summary, 1) { "summary 1" }
    provide(:summary, 2) { "summary 2" }
    retrace(to: :stamp)
    fail_at(:summary, 2, with: Timeout::Error, once: true)
    continue
    expect(run).to be_snagged
    continue
    expect(run).to be_past(:stamp)
    expect(run).to have_needed(:summary, 1).exactly(2).times
    expect(run).to have_needed(:summary, 2).once
  end
end
# rubocop:enable RSpec/MultipleDescribes
