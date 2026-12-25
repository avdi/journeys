# frozen_string_literal: true

require "spec_helper"

# ADR-0003: fail_on — terminality declared once per class rather than remembered at
# every raise site. ADR-0003.
RSpec.describe Journeys::Journey do
  before do
    stub_const("FailOnProbeError", Class.new(StandardError))
    stub_const("FailOnProbeSubError", Class.new(FailOnProbeError))
    stub_const("FailOnUndeclaredError", Class.new(StandardError))
  end

  # :reek:UtilityFunction — spec-local fixture builder; no instance state.
  def journey_class(*matchers, raising:, reason: :probe_gave_up)
    Class.new do
      include Journeys::Journey
      def self.name = "FailOnProbe"

      fail_on(*matchers, reason:)
      define_method(:boom) { raise raising }
      stage :boom
      stage def after = nil
    end
  end

  describe "a declared error" do
    subject(:journey) { journey_class(FailOnProbeError, raising: FailOnProbeError).new.traverse }

    it "refuses a further drive, saying the run failed" do
      expect { journey.traverse }.to raise_error(Journeys::Journey::StageError, /already failed/)
    end

    it "ends the run terminally" do
      expect(journey).to be_failed
      expect(journey).to be_over
    end

    # The declaration says what the run ends as; the raised object only says how
    # it got there. A reader matching on the register matches the first.
    it "records the declared reason rather than the object that carried it there" do
      expect(journey.error).to eq(:probe_gave_up)
    end

    it "holds the cursor on the stage that raised, as any outcome does" do
      expect(journey.stage).to eq(:boom)
      expect(journey.log).not_to include("boom")
    end

    # The strict drive still raises, and the reason rides out in `value` — so a
    # caller keeps everything the declaration named, and nothing it did not.
    it "raises the declared reason out of traverse!, wrapped as any non-exception is" do
      failing = journey_class(FailOnProbeError, raising: FailOnProbeError).new
      expect { failing.traverse! }
        .to raise_error(Journeys::Journey::JourneyError) {|raised|
          expect(raised.value).to eq(:probe_gave_up)
        }
    end
  end

  describe "an undeclared error" do
    subject(:journey) { journey_class(FailOnProbeError, raising: FailOnUndeclaredError).new.traverse }

    it "still snags, so retry stays a concept" do
      expect(journey).to be_snagged
      expect(journey).not_to be_failed
    end
  end

  describe "a reason that cannot end a run" do
    it "is refused when nil or false, which would leave the matched error a snag" do
      [nil, false].each do |reason|
        expect { journey_class(FailOnProbeError, raising: FailOnProbeError, reason:) }
          .to raise_error(Journeys::Journey::StageError,
                          /fail_on FailOnProbeError: reason: #{reason.inspect}/)
      end
    end
  end

  describe "matcher semantics" do
    it "matches a subclass, the way rescue does" do
      journey = journey_class(FailOnProbeError, raising: FailOnProbeSubError).new.traverse
      expect(journey).to be_failed
    end

    it "accepts any ===-responder, not just an exception class" do
      only_permanent = ->(error) { error.message.include?("permanent") }
      klass = Class.new do
        include Journeys::Journey
        def self.name = "FailOnLambdaProbe"

        fail_on only_permanent, reason: :outage_is_permanent
        stage def boom = raise(FailOnUndeclaredError, "permanent outage")
      end
      expect(klass.new.traverse).to be_failed
    end

    it "takes the predicate as a block, since a Proc is a ===-responder like any other" do
      klass = Class.new do
        include Journeys::Journey
        def self.name = "FailOnBlockProbe"

        fail_on(reason: :outage_is_permanent) {|error| error.message.include?("permanent") }
        stage def boom = raise(FailOnUndeclaredError, "permanent outage")
      end
      expect(klass.new.traverse).to be_failed
    end

    it "leaves a run alone when the block predicate says no" do
      klass = Class.new do
        include Journeys::Journey
        def self.name = "FailOnBlockDecliningProbe"

        fail_on(reason: :outage_is_permanent) {|error| error.message.include?("permanent") }
        stage def boom = raise(FailOnUndeclaredError, "transient blip")
      end
      expect(klass.new.traverse).to be_snagged
    end

    it "leaves a run alone when the ===-responder says no" do
      only_permanent = ->(error) { error.message.include?("permanent") }
      klass = Class.new do
        include Journeys::Journey
        def self.name = "FailOnLambdaMissProbe"

        fail_on only_permanent, reason: :outage_is_permanent
        stage def boom = raise(FailOnUndeclaredError, "rate limited")
      end
      expect(klass.new.traverse).to be_snagged
    end

    it "declares idempotently" do
      klass = journey_class(FailOnProbeError, FailOnProbeError, raising: FailOnProbeError)
      expect(klass.journey_terminal_errors.to_a).to eq([FailOnProbeError])
    end
  end

  describe "inheritance" do
    let(:parent) { journey_class(FailOnProbeError, raising: FailOnProbeError) }

    it "inherits the parent's declarations" do
      expect(Class.new(parent).journey_terminal_errors.to_a).to eq([FailOnProbeError])
    end

    it "lets a subclass add its own without reaching back into the parent" do
      child = Class.new(parent) { fail_on FailOnUndeclaredError, reason: :subclass_said_so }
      expect(child.journey_terminal_errors.to_a).to eq([FailOnProbeError, FailOnUndeclaredError])
      expect(parent.journey_terminal_errors.to_a).to eq([FailOnProbeError])
    end
  end

  # The gap ADR-0003 named: a child's `fail!` used to reach the parent as a plain
  # exception and get downgraded to a retryable snag — queueing retries
  # against a run that can never move again.
  describe "across an excursion boundary" do
    def child_class(&body)
      Class.new do
        include Journeys::Journey
        def self.name = "FailOnChildProbe"

        stage(:only)
        define_method(:only, &body)
      end
    end

    def parent_of(child)
      Class.new do
        include Journeys::Journey
        def self.name = "FailOnParentProbe"

        define_method(:run_child) { excurse(child.new) }
        stage :run_child
      end
    end

    it "fails the parent when the child declared failure" do
      parent = parent_of(child_class { fail!(:child_gave_up) }).new.traverse
      expect(parent).to be_failed
    end

    # What the child decided, not the wrapper the strict drive raised it in. The
    # owner used to receive `JourneyError("journey error: :child_gave_up")` and
    # write that into its own column, where nothing could match it.
    it "carries the child's own reason rather than inventing one" do
      parent = parent_of(child_class { fail!(:child_gave_up) }).new.traverse
      expect(parent.error).to eq(:child_gave_up)
    end

    it "leaves a merely snagging child as the parent's snag" do
      parent = parent_of(child_class { raise FailOnUndeclaredError }).new.traverse
      expect(parent).to be_snagged
      expect(parent).not_to be_failed
    end

    it "still fails the parent when the parent declared the child's exception" do
      child  = child_class { raise FailOnProbeError }
      parent = Class.new do
        include Journeys::Journey
        def self.name = "FailOnDeclaringParentProbe"

        fail_on FailOnProbeError, reason: :parent_declared_it
        define_method(:run_child) { excurse(child.new) }
        stage :run_child
      end
      expect(parent.new.traverse).to be_failed
    end
  end
end
