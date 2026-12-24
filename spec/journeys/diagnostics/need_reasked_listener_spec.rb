# frozen_string_literal: true

require "spec_helper"

RSpec.describe Journeys::Journey::Diagnostics::NeedReaskedListener do
  let(:complaint) { Journeys::Journey::Diagnostics::Complaint }
  let(:complaints) { [] }

  around do |example|
    Journeys::Journey::Diagnostics.reporting_to(complaints.method(:<<)) { example.run }
  end

  def watched_by(listener, journey)
    ambient_listener(listener)
    journey.traverse
  end

  def recorded_ask_counts
    counts = []
    ambient_listener(->(event, _journey, **payload) {
      counts << payload[:attempt_ask_count] if event == :need_resolved
    })
    counts
  end

  def looping_journey
    Class.new do
      include Journeys::Journey
      def self.name = "LoopProbe"

      stage def stamp = @summaries = %w[a b].map { need(:summary) { :same } }
    end.new
  end

  def string_instanced_journey
    Class.new do
      include Journeys::Journey
      def self.name = "StringInstanceProbe"

      stage def stamp = 2.times { need(:summary, "msg-abc") { "private-answer-text" } }
    end.new
  end

  def declared_instanced_journey
    Class.new do
      include Journeys::Journey
      def self.name = "DeclaredInstanceProbe"

      stage def stamp = 2.times { need(:summary, "msg-abc") }

      need(:summary) { :same }
    end.new
  end

  def integer_instanced_journey
    Class.new do
      include Journeys::Journey
      def self.name = "IntegerInstanceProbe"

      stage def stamp = 2.times { need(:summary, 4711) { :same } }
    end.new
  end

  def spellings_journey
    Class.new do
      include Journeys::Journey
      def self.name = "SpellingsProbe"

      stage def stamp
        need("summary[3]") { :same }
        need(:summary, 3) { :same }
      end
    end.new
  end

  def named_loop_journey
    Class.new do
      include Journeys::Journey
      def self.name = "NamedLoopProbe"

      stage def stamp = @summaries = [1, 2].map { need(:summary, _1) { :each } }
    end.new
  end

  def thrice_journey
    Class.new do
      include Journeys::Journey
      def self.name = "ThriceProbe"

      stage def stamp = 3.times { need(:summary) { :same } }
    end.new
  end

  def flaky_journey
    Class.new do
      include Journeys::Journey
      def self.name = "RetryProbe"

      attr_reader :tries

      stage def read_allowance
        @allowance = need(:allowance) { 3 }
        @tries = tries.to_i + 1
        raise "flaky" if tries == 1
      end
    end.new
  end

  # :reek:DuplicateMethodCall — asking one address on both sides of the snag is
  # the whole of what this probe is for.
  def snag_then_ask_twice_journey
    Class.new do
      include Journeys::Journey
      def self.name = "SnagThenTwiceProbe"

      attr_reader :tries

      stage def read
        @tries = tries.to_i + 1
        need(:allowance) { 3 }
        raise "flaky" if tries == 1

        need(:allowance) { 3 }
      end
    end.new
  end

  def twice_read_macro_journey
    Class.new do
      include Journeys::Journey
      def self.name = "TwiceReadMacroProbe"

      stage def use = @read = [cutoff, cutoff]

      need(:cutoff) { 7 }
    end.new
  end

  def fresh_journey
    Class.new do
      include Journeys::Journey
      def self.name = "FreshProbe"

      stage def roll = @rolls = Array.new(2) { need_fresh(:roll) { :rolled } }
    end.new
  end

  def child_class
    Class.new do
      include Journeys::Journey
      def self.name = "ChildProbe"

      stage def ask = need(:summary) { :child }
    end
  end

  # :reek:DuplicateMethodCall — asking one address before and after the child
  # is the whole of what this probe is for.
  def parent_journey(child, again:)
    Class.new do
      include Journeys::Journey
      def self.name = "ParentProbe"

      define_method(:child_class) { child }
      define_method(:asks_again?) { again }

      stage def ask
        need(:summary) { :parent }
        excurse(child_class.new)
        need(:summary) { :parent } if asks_again?
      end
    end.new
  end

  # :reek:DuplicateMethodCall — one address asked from two stages is the whole
  # of what this probe is for.
  def two_stage_journey
    Class.new do
      include Journeys::Journey
      def self.name = "TwoStageProbe"

      stage def first = need(:summary) { 1 }
      stage def second = need(:summary) { 2 }
    end.new
  end

  describe "with a raising posture" do
    let(:listener) { described_class.new(mode: :raise) }

    it "a macro need's reader read twice in one attempt is the second ask" do
      expect { watched_by(listener, twice_read_macro_journey) }
        .to raise_error(complaint, /\ATwiceReadMacroProbe asked :cutoff twice/)
    end

    it "stops a stage asking one address twice in one attempt, naming the class, address and stage" do
      expect { watched_by(listener, looping_journey) }
        .to raise_error(complaint, /\ALoopProbe asked :summary twice in one attempt at :stamp — /)
    end

    it "raises in the StageError family, so the run is not snagged" do
      journey = looping_journey
      expect { watched_by(listener, journey) }.to raise_error(Journeys::Journey::StageError)
      expect(journey).not_to be_snagged
    end

    it "describes a String instance by its length and never prints it or the answer" do
      expect { watched_by(listener, string_instanced_journey) }
        .to raise_error(complaint) {|raised|
          expect(raised.message).to include("summary[<a String of 7 characters>]")
          expect(raised.message).not_to include("msg-abc")
          expect(raised.message).not_to include("private-answer-text")
        }
    end

    it "prints an Integer instance as written" do
      expect { watched_by(listener, integer_instanced_journey) }
        .to raise_error(complaint, /asked summary\[4711\] twice/)
    end

    it "treats a written address and its two-argument spelling as one address" do
      expect { watched_by(listener, spellings_journey) }
        .to raise_error(complaint, /asked summary\[3\] twice/)
    end

    it "counts a provisioner's answer as an ask" do
      journey = looping_journey
      journey.provisioner = { summary: :provided }
      expect { watched_by(listener, journey) }.to raise_error(complaint, /:summary/)
    end

    it "lets a loop that names each ask through" do
      expect { watched_by(listener, named_loop_journey) }.not_to raise_error
    end

    it "names the parent when it asks again after its child returns" do
      expect { watched_by(listener, parent_journey(child_class, again: true)) }
        .to raise_error(complaint, /\AParentProbe asked :summary twice/)
    end
  end

  describe "with a warning posture" do
    let(:listener) { described_class.new(mode: :warn) }

    it "says so once per address per attempt and lets the run finish" do
      journey = thrice_journey
      watched_by(listener, journey)
      expect(journey).to be_succeeded
      expect(complaints.sole.message).to match(/\AThriceProbe asked :summary twice/)
    end

    it "counts a retry's asks afresh, then still catches a re-ask inside the retry" do
      counts = recorded_ask_counts
      journey = snag_then_ask_twice_journey
      watched_by(listener, journey)
      journey.traverse
      expect(counts).to eq([1, 1, 2])
      expect(complaints.sole.message).to match(/\ASnagThenTwiceProbe asked :allowance twice/)
    end

    it "describes a String instance by its length and keeps it and the answer out of the warning" do
      watched_by(listener, string_instanced_journey)
      warning = complaints.sole.message
      expect(warning).to include("summary[<a String of 7 characters>]")
      expect(warning).not_to include("msg-abc")
      expect(warning).not_to include("private-answer-text")
    end

    it "fingerprints a declared need's re-ask by its name, never its instance" do
      watched_by(listener, declared_instanced_journey)

      expect(complaints.sole.key.to_h)
        .to eq(diagnostic: :need_reasked, journey: "DeclaredInstanceProbe", stage: "stamp", subject: :summary)
    end

    it "fingerprints an undeclared need's re-ask as undeclared, keeping its name in the message only" do
      watched_by(listener, string_instanced_journey)

      expect(complaints.sole.key.subject).to eq(:undeclared)
      expect(complaints.sole.message).to include("summary[")
    end

    it "prints an Integer instance as written in the warning" do
      watched_by(listener, integer_instanced_journey)
      expect(complaints.sole.message).to match(/asked summary\[4711\] twice/)
    end
  end

  describe "what is not a re-ask" do
    let(:listener) { described_class.new(mode: :raise) }

    it "a retry after a snag asks the same address again" do
      journey = flaky_journey
      watched_by(listener, journey)
      journey.traverse
      expect(journey).to be_succeeded
    end

    it "a run restored from its snapshot asks again in each later attempt" do
      journey = flaky_journey
      watched_by(listener, journey)
      restored = journey.class.from_journey_snapshot(journey.to_journey_snapshot)
      restored.traverse
      restored.traverse
      expect(restored).to be_succeeded
    end

    it "a fresh need asked twice mints two addresses" do
      expect { watched_by(listener, fresh_journey) }.not_to raise_error
    end

    it "an excursion child asking its parent's address is the child's own ask" do
      expect { watched_by(listener, parent_journey(child_class, again: false)) }.not_to raise_error
    end

    it "one ask in each of two stages is two attempts" do
      expect { watched_by(listener, two_stage_journey) }.not_to raise_error
    end

    it "an ask outside any attempt is untracked" do
      journey = two_stage_journey
      ambient_listener(listener)
      expect { 2.times { journey.send(:need, :summary) { 0 } } }.not_to raise_error
    end
  end
end
