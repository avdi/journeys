# frozen_string_literal: true

require "spec_helper"

# rubocop:disable RSpec/DescribeClass
RSpec.describe "a journey's standing bound" do
  def journey_class(&body)
    Class.new do
      include Journeys::Journey
      class_eval(&body) if body
    end
  end

  describe "the standing bound" do
    let(:linear) do
      journey_class do
        stage def one = nil
        stage def two = nil
      end
    end

    it "is nil for a fresh journey" do
      expect(linear.new.journey_bound).to be_nil
    end

    it "round-trips a Bound" do
      journey = linear.new
      bound = Journeys::Journey::Bound.to(:two)
      journey.journey_bound = bound
      expect(journey.journey_bound).to be(bound)
    end

    it "clears with nil" do
      journey = linear.new
      journey.journey_bound = Journeys::Journey::Bound.to(:two)
      journey.journey_bound = nil
      expect(journey.journey_bound).to be_nil
    end

    it "raises ArgumentError for a bare Symbol" do
      expect { linear.new.journey_bound = :two }
        .to raise_error(ArgumentError, /Symbol/)
    end

    it "raises StageError for an unknown stage" do
      expect { linear.new.journey_bound = Journeys::Journey::Bound.to(:typo) }
        .to raise_error(Journeys::Journey::StageError, /unknown stage :typo/)
    end

    it "accepts a diversion name" do
      klass = journey_class {
        stage def one = nil
        diversion def recover = nil
      }
      journey = klass.new
      bound = Journeys::Journey::Bound.to(:recover)
      journey.journey_bound = bound
      expect(journey.journey_bound).to be(bound)
    end

    it "does not descend into an excursed child" do
      child_class = journey_class {
        stage def one = nil
      }
      parent = journey_class.new
      parent.journey_bound = Journeys::Journey::Bound.to(:arrive)

      child = child_class.new
      parent.excurse(child)

      expect(child.journey_bound).to be_nil
      expect(child).to be_finished
    end

    it "does not survive a snapshot/restore round trip" do
      journey = linear.new
      journey.journey_bound = Journeys::Journey::Bound.to(:two)
      journey.traverse(to: :one)

      resumed = rehydrated(journey)

      expect(resumed.journey_bound).to be_nil
    end
  end

  describe "a standing bound and a drive's own target together" do
    let(:long) do
      journey_class do
        stage def one   = nil
        stage def two   = nil
        stage def three = nil
        stage def four  = nil
      end
    end

    it "a bare traverse stops at the standing bound alone" do
      journey = long.new
      journey.journey_bound = Journeys::Journey::Bound.to(:two)
      journey.traverse
      expect(journey.stage).to eq(:two)
      expect(journey).not_to be_finished
    end

    it "the nearer bound wins when the standing bound is closer" do
      journey = long.new
      journey.journey_bound = Journeys::Journey::Bound.to(:two)
      journey.traverse(to: :four)
      expect(journey.stage).to eq(:two)
    end

    it "the nearer bound wins when the call site's own target is closer" do
      journey = long.new
      journey.journey_bound = Journeys::Journey::Bound.to(:four)
      journey.traverse(to: :two)
      expect(journey.stage).to eq(:two)
    end

    it "both bounds holding at the same step is not a conflict" do
      journey = long.new
      journey.journey_bound = Journeys::Journey::Bound.to(:two)
      journey.traverse(through: :one)
      expect(journey.stage).to eq(:two)
    end

    it "a through: standing bound stops the call site's own bare traverse" do
      journey = long.new
      journey.journey_bound = Journeys::Journey::Bound.through(:one)
      journey.traverse
      expect(journey.stage).to eq(:two)
    end

    it "a bound already satisfied at the call performs zero stages" do
      journey = long.new
      journey.journey_bound = Journeys::Journey::Bound.to(:embark)
      journey.traverse
      expect(journey.log).to eq([])
    end

    it "still rejects to: and through: together with a bound set" do
      journey = long.new
      journey.journey_bound = Journeys::Journey::Bound.to(:four)
      expect { journey.traverse(to: :one, through: :two) }.to raise_error(ArgumentError)
    end

    it "still raises StageError eagerly for an unknown call-site target with a bound set" do
      journey = long.new
      journey.journey_bound = Journeys::Journey::Bound.to(:four)
      expect { journey.traverse(to: :typo) }
        .to raise_error(Journeys::Journey::StageError, /typo/)
      expect(journey).not_to be_started
    end

    it "continue ignores the standing bound" do
      journey = long.new
      journey.traverse(to: :two)
      journey.journey_bound = Journeys::Journey::Bound.to(:two)
      journey.continue
      expect(journey.stage).to eq(:three)
    end

    it "InlineConveyance's block and enumerator forms commit the identical stage sequence" do
      conveyance = Journeys::Journey::InlineConveyance.new

      via_block = []
      conveyance.call(long.new) {|stage| via_block << stage }
      via_enum = conveyance.call(long.new).to_a

      expect(via_block).to eq(via_enum)
    end
  end
end
# rubocop:enable RSpec/DescribeClass
