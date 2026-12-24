# frozen_string_literal: true

# rubocop:disable RSpec/MultipleDescribes -- the matcher on its own, then the
# same matcher inside a `type: :journey` group, whose trips and retraces need
# a journey class as its described class.
require "spec_helper"

module JourneyLogMatchersSpecFixtures
  class Errand
    include Journeys::Journey
    def self.name = "JourneyLogMatchersSpecFixtures::Errand"

    stage def gather = nil
    stage def wrap = nil
    stage def label = nil
    stage def ship = nil
  end
end

RSpec.describe JourneyLogMatchers::HaveWalkedInOrder, type: :model do
  subject(:errand) { JourneyLogMatchersSpecFixtures::Errand.new.traverse }

  def failing_with(message) = raise_error(RSpec::Expectations::ExpectationNotMetError, message)

  it "passes for the whole itinerary in order" do
    expect(errand).to have_walked_in_order(:embark, :gather, :wrap, :label, :ship, :arrive)
  end

  it "passes with other stages walked between the named ones" do
    expect(errand).to have_walked_in_order(:gather, :ship)
  end

  it "reads stage names given as strings" do
    expect(errand).to have_walked_in_order("wrap", "label")
  end

  it "fails when a stage was walked before the one it should follow, naming it" do
    expect { expect(errand).to have_walked_in_order(:wrap, :gather, :ship) }
      .to failing_with(/wrap >>gather<< ship\ngather was walked, but not after wrap/)
  end

  it "fails when a stage was never walked, printing the log" do
    errand = JourneyLogMatchersSpecFixtures::Errand.new.traverse(to: :label)

    expect { expect(errand).to have_walked_in_order(:gather, :ship) }
      .to failing_with(/gather >>ship<<\nship was never walked\nits log:\n  embark gather wrap\z/)
  end

  it "marks the first stage when it is the one never walked" do
    errand = JourneyLogMatchersSpecFixtures::Errand.new.traverse(to: :label)

    expect { expect(errand).to have_walked_in_order(:ship, :gather) }
      .to failing_with(/>>ship<< gather\nship was never walked/)
  end

  it "treats a repeated name as a claim that the stage walked twice" do
    expect { expect(errand).to have_walked_in_order(:gather, :gather) }
      .to failing_with(/gather >>gather<<\ngather was walked, but not after gather/)
  end

  it "negates" do
    expect(errand).not_to have_walked_in_order(:ship, :gather)
  end

  it "fails a negation by printing the order it claimed and the log" do
    expect { expect(errand).not_to have_walked_in_order(:gather, :ship) }
      .to failing_with("expected the journey not to have walked, in order:\n  gather ship\n" \
                       "its log:\n  embark gather wrap label ship arrive")
  end

  it "refuses an empty list of stages" do
    expect { expect(errand).to have_walked_in_order }
      .to raise_error(ArgumentError, "name at least one stage")
  end

  it "refuses a stage that isn't on the itinerary" do
    expect { expect(errand).to have_walked_in_order(:gather, :shipp) }
      .to raise_error(ArgumentError, /not on JourneyLogMatchersSpecFixtures::Errand's itinerary: shipp/)
  end
end

RSpec.describe JourneyLogMatchersSpecFixtures::Errand, type: :journey do
  travelog :default do
    traverse
  end

  trip :default do |errand|
    expect(errand).to have_walked_in_order(:gather, :label)
  end

  it "reads a retraced journey's log" do
    errand = retrace(to: :label)
    expect(errand).to have_walked_in_order(:gather, :wrap)
  end
end
# rubocop:enable RSpec/MultipleDescribes
