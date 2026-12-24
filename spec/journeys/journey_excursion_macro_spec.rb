# frozen_string_literal: true

require "spec_helper"

# A named (non-anonymous) fixture journey: the class form needs a real class to
# name, construct, and address by.
module JourneyExcursionMacroSpecFixtures
  class Child
    include Journeys::Journey
    attr_reader :args_seen

    def initialize(*args, **kwargs) = @args_seen = [args, kwargs]

    stage def compute; end
  end

  class NeverRun
    include Journeys::Journey

    stage def would_raise = raise("probe: child must never run")
  end
end

# rubocop:disable RSpec/DescribeClass
RSpec.describe "Journey.excursion macro" do
  def journey_class(&body)
    Class.new do
      include Journeys::Journey
      class_eval(&body) if body
    end
  end

  describe "the class form" do
    it "defines the driver under the declared name and hands back the driven child" do
      klass = journey_class {
        result = excursion :interpret, JourneyExcursionMacroSpecFixtures::Child
        const_set(:MACRO_RESULT, result)
      }
      journey = klass.new

      driven = journey.__send__(:interpret)

      expect(klass::MACRO_RESULT).to eq(:interpret)
      expect(driven).to be_a(JourneyExcursionMacroSpecFixtures::Child).and be_succeeded
    end

    it "passes the call's arguments to the child's constructor, in the open" do
      klass = journey_class {
        excursion :interpret, JourneyExcursionMacroSpecFixtures::Child
      }

      driven = klass.new.__send__(:interpret, :one, flag: true)

      expect(driven.args_seen).to eq([[:one], { flag: true }])
    end

    it "reads a declared keyword as a default the call site may override" do
      klass = journey_class {
        excursion :interpret, JourneyExcursionMacroSpecFixtures::Child, purpose: :dedup
      }

      expect(klass.new.__send__(:interpret).args_seen).to eq([[], { purpose: :dedup }])
      expect(klass.new.__send__(:interpret, purpose: :extract).args_seen)
        .to eq([[], { purpose: :extract }])
    end

    it "names an anonymous class on the declaring class, so the child has a real constant" do
      klass = journey_class {
        excursion :interpret_item, journey { stage def compute; end }
      }

      expect(klass.const_get(:InterpretItem)).to be < Object
      expect(klass.const_get(:InterpretItem).journey_itinerary_stages).to eq([:compute])
    end
  end

  describe "the provisioner consult" do
    it "resolves under the declared name, never constructing the child", type: :journey do
      klass = journey_class {
        excursion :interpret, JourneyExcursionMacroSpecFixtures::NeverRun
      }
      journey = klass.new
      provide interpret: :provided_value

      expect(journey.__send__(:interpret)).to eq(:provided_value)
    end

    it "falls through and drives even under raise-on-unprovided provisioning", type: :journey do
      klass = journey_class {
        excursion :interpret, JourneyExcursionMacroSpecFixtures::Child
      }

      expect(klass.new.__send__(:interpret)).to be_a(JourneyExcursionMacroSpecFixtures::Child)
    end

    it "treats a provided nil as unprovided, same as any excursion", type: :journey do
      klass = journey_class {
        excursion :interpret, JourneyExcursionMacroSpecFixtures::Child
      }
      journey = klass.new
      provide interpret: nil

      expect(journey.__send__(:interpret)).to be_a(JourneyExcursionMacroSpecFixtures::Child)
    end
  end

  describe "a promoted body: `excursion def name!`" do
    it "generates a one-stage journey named on the declaring class" do
      klass = journey_class {
        excursion def interpret_item!(item) = item
      }

      promoted = klass.const_get(:InterpretItem)

      expect(promoted.journey_itinerary_stages).to eq([:interpret_item])
      expect(promoted.journey_snapshot_members.keys).to eq([:item])
    end

    it "drives the body as a child, and the call answers the child rather than the body" do
      klass = journey_class {
        attr_reader :seen

        excursion def interpret_item!(item) = (@seen = item)
      }
      journey = klass.new

      driven = journey.__send__(:interpret_item, :an_item)

      expect(journey.seen).to eq(:an_item)
      expect(driven).to be_succeeded.and be_past_interpret_item
    end

    it "leaves the raw body callable and unmediated, which is what a unit spec wants" do
      klass = journey_class {
        excursion def interpret_item!(item) = [:raw, item]
      }

      expect(klass.new.__send__(:interpret_item!, :an_item)).to eq(%i[raw an_item])
    end

    it "takes keyword parameters as constructor keywords too" do
      klass = journey_class {
        attr_reader :seen

        excursion def check_artwork!(show_notes:, artwork_parts:) = (@seen = [show_notes, artwork_parts])
      }
      journey = klass.new

      journey.__send__(:check_artwork, show_notes: "hi", artwork_parts: [1, 2])

      expect(journey.seen).to eq(["hi", [1, 2]])
    end

    it "refuses a declaration with no body to promote" do
      expect { journey_class { excursion :interpret_item } }
        .to raise_error(Journeys::Journey::StageError, /no interpret_item!/)
    end
  end

  describe "the block form" do
    it "authors the raw body, so both promoted forms leave the same pair behind" do
      klass = journey_class {
        excursion(:interpret_item) {|item| [:from_block, item] }
      }
      journey = klass.new

      expect(journey.__send__(:interpret_item!, :an_item)).to eq(%i[from_block an_item])
      expect(journey.__send__(:interpret_item, :an_item)).to be_succeeded
    end

    it "runs the block in the declaring journey's own context" do
      klass = journey_class {
        attr_accessor :completion

        excursion(:interpret) { @seen = completion }
        attr_reader :seen
      }
      journey = klass.new
      journey.completion = :the_completion

      journey.__send__(:interpret)

      expect(journey.seen).to eq(:the_completion)
    end
  end

  describe "arity decides the slot" do
    it "fills the same-named ivar for a call that passes nothing" do
      klass = journey_class {
        excursion :interpret, JourneyExcursionMacroSpecFixtures::Child
      }
      journey = klass.new

      driven = journey.__send__(:interpret)

      expect(journey.instance_variable_get(:@interpret)).to be(driven)
    end

    it "fills it from a provided value too, not only a driven one", type: :journey do
      klass = journey_class {
        excursion :interpret, JourneyExcursionMacroSpecFixtures::NeverRun
      }
      journey = klass.new
      provide interpret: :provided_value

      journey.__send__(:interpret)

      expect(journey.instance_variable_get(:@interpret)).to eq(:provided_value)
    end

    it "leaves no ivar for a call that passes arguments, since two calls are two children" do
      klass = journey_class {
        excursion def check_artwork!(episode) = episode
      }
      journey = klass.new

      journey.__send__(:check_artwork, :an_episode)

      expect(journey.instance_variable_defined?(:@check_artwork)).to be(false)
    end
  end

  # the slot filled only on a clean return, so a snag left it nil —
  # `Children#parked_at` rejoins a child on wait but not one that snagged, so
  # resuming (after a wire round-trip or not) rebuilt a second child from
  # scratch and re-ran its enactments.
  describe "a snagged child, resumed instead of rebuilt" do
    def clearable_child_class
      Class.new do
        include Journeys::Journey
        def self.name = "ClearableChild"
        def self.cleared? = @cleared == true
        def self.clear! = @cleared = true

        stage enact def charge! = nil
        stage def confirm = (raise("still settling") unless self.class.cleared?)
      end
    end

    # Records only excursion_* events, by address, for the group below.
    def excursion_event_recorder(events)
      lambda {|event, _journey, **payload|
        events << [event, payload[:address]] if event.to_s.start_with?("excursion_")
      }
    end

    def clearable_then_failing_child_class
      Class.new do
        include Journeys::Journey
        def self.name = "ClearableThenFailingChild"
        def self.cleared? = @cleared == true
        def self.clear! = @cleared = true

        stage enact def charge! = nil
        stage def confirm
          raise("still settling") unless self.class.cleared?

          fail!(:confirmation_refused)
        end
      end
    end

    it "keeps the child's own enactment count at one across a wire round-trip and resume" do
      child_class = clearable_child_class
      parent_class = journey_class {
        excursion :process, child_class
        snapshot process: { class: child_class }
        stage def drive = process
      }

      events = []
      recorder = ->(event, _journey, **payload) { events << payload[:effect] if event == :effect_enacted }
      outfit = Journeys::Journey.ambient_outfit.with(listeners: [recorder])

      parent = Journeys::Journey.outfitted(outfit) { parent_class.new.traverse }
      expect(parent).to be_snagged
      expect(events).to eq([:charge])

      resumed = parent_class.from_snapshot(parent.snapshot)
      child_class.clear!
      Journeys::Journey.outfitted(outfit) { resumed.traverse }

      expect(resumed).to be_succeeded
      expect(events).to eq([:charge])
      expect(resumed.instance_variable_get(:@process)).to be_succeeded.and be_past_confirm
    end

    it "resumes the same, unrebuilt child at the stage it snagged on, even with no wire round-trip" do
      child_class = clearable_child_class
      parent_class = journey_class {
        excursion :process, child_class
        snapshot process: { class: child_class }
        stage def drive = process
      }

      parent = parent_class.new.traverse
      expect(parent).to be_snagged
      snagged_child = parent.instance_variable_get(:@process)

      child_class.clear!
      parent.traverse

      expect(parent).to be_succeeded
      expect(parent.instance_variable_get(:@process)).to be(snagged_child)
      expect(snagged_child).to be_succeeded.and be_past_confirm
    end

    # the redrive goes through the ordinary Excursion#convey chokepoint,
    # which otherwise notifies excursion_started/excursion_ended around every
    # call — truthful for a fresh or completed drive, false for this one: the
    # child never stopped, so it never started or ended either.
    it "notifies excursion_rejoined on redrive, then excursion_ended once the rejoin concludes it" do
      child_class = clearable_child_class
      parent_class = journey_class {
        excursion :process, child_class
        snapshot process: { class: child_class }
        stage def drive = process
      }

      events = []
      outfit = Journeys::Journey.ambient_outfit.with(listeners: [excursion_event_recorder(events)])

      parent = Journeys::Journey.outfitted(outfit) { parent_class.new.traverse }
      expect(parent).to be_snagged
      expect(events).to eq([%i[excursion_started process], %i[excursion_ended process]])

      # The redrive concludes the child this time: excursion_ended still
      # follows excursion_rejoined, because the conclusion is a fact about
      # this call independent of whether the child merely continued.
      events.clear
      child_class.clear!
      Journeys::Journey.outfitted(outfit) { parent.traverse }

      expect(parent).to be_succeeded
      expect(events).to eq([%i[excursion_rejoined process], %i[excursion_ended process]])
    end

    it "notifies only excursion_rejoined for a redrive that snags again" do
      child_class = clearable_child_class
      parent_class = journey_class {
        excursion :process, child_class
        snapshot process: { class: child_class }
        stage def drive = process
      }

      events = []
      outfit = Journeys::Journey.ambient_outfit.with(listeners: [excursion_event_recorder(events)])

      parent = Journeys::Journey.outfitted(outfit) { parent_class.new.traverse }
      expect(parent).to be_snagged

      # No child_class.clear! — the redrive snags again, same as the first
      # drive, so it stays in flight and earns no conclusion event.
      events.clear
      Journeys::Journey.outfitted(outfit) { parent.traverse }

      expect(parent).to be_snagged
      expect(events).to eq([%i[excursion_rejoined process]])
    end

    it "notifies excursion_rejoined then excursion_ended for a redrive that fails outright" do
      child_class = clearable_then_failing_child_class
      parent_class = journey_class {
        excursion :process, child_class
        snapshot process: { class: child_class }
        stage def drive = process
      }

      events = []
      outfit = Journeys::Journey.ambient_outfit.with(listeners: [excursion_event_recorder(events)])

      parent = Journeys::Journey.outfitted(outfit) { parent_class.new.traverse }
      expect(parent).to be_snagged
      snagged_child = parent.instance_variable_get(:@process)

      # journey_over? is finished? || failed? — the success case above only
      # exercises the first disjunct. A declared fail! exercises the second.
      events.clear
      child_class.clear!
      Journeys::Journey.outfitted(outfit) { parent.traverse }

      expect(snagged_child).to be_failed
      expect(events).to eq([%i[excursion_rejoined process], %i[excursion_ended process]])
    end

    def waiting_slot_child_class
      Class.new do
        include Journeys::Journey
        def self.name = "WaitingSlotChildProbe"

        stage def hold = wait(for: 300)
        stage def finish = nil
      end
    end

    it "notifies excursion_rejoined for a slot child still on wait, the same as a snagged one" do
      waiting_child_class = waiting_slot_child_class
      parent_class = journey_class {
        excursion :process, waiting_child_class
        snapshot process: { class: waiting_child_class }
        stage def drive = process
      }

      clock = Journeys::Journey::VirtualClock.new(now: Time.zone.local(2026, 7, 26, 12, 0, 0))
      concierge = Journeys::Journey::TestConcierge.new(clock:)
      events = []
      outfit = Journeys::Journey.ambient_outfit.with(
        listeners: [excursion_event_recorder(events)], concierge:
      )

      parent = Journeys::Journey.outfitted(outfit) { parent_class.new.traverse }
      expect(parent).to be_waiting
      expect(events).to eq([%i[excursion_started process], %i[excursion_ended process]])

      events.clear
      concierge.advance(300)
      Journeys::Journey.outfitted(outfit) { parent.traverse }

      expect(parent).to be_succeeded
      expect(events).to eq([%i[excursion_rejoined process], %i[excursion_ended process]])
    end
  end

  describe "`stage excursion def`, which is one drive and says so" do
    it "walks as a stage under the declared name and leaves the child in the ivar" do
      klass = journey_class {
        stage excursion def interpret_items! = :the_work
      }
      journey = klass.new.traverse!

      expect(journey).to be_succeeded.and be_past_interpret_items
      expect(journey.instance_variable_get(:@interpret_items)).to be_succeeded
    end

    it "composes in the other declaration order too" do
      klass = journey_class {
        excursion stage def interpret_items! = :the_work
      }

      expect(klass.new.traverse!).to be_past_interpret_items
    end
  end

  describe "what a declaration refuses" do
    it "refuses to clobber an existing method with the generated driver" do
      expect {
        journey_class {
          def interpret = :hand_written
          excursion :interpret, JourneyExcursionMacroSpecFixtures::Child
        }
      }.to raise_error(Journeys::Journey::StageError, /refuses to clobber it/)
    end
  end

  describe "`journey { … }`" do
    it "yields an anonymous journey class, which whoever receives it names" do
      klass = journey_class {
        const_set(:MADE, journey { stage def compute; end })
      }

      expect(klass::MADE.new.traverse!).to be_succeeded
    end

    it "names itself when told to, which is what restores the seam inline" do
      klass = journey_class {
        journey(:item_interpretation) { stage def compute; end }

        stage def interpret = @child = excurse(self.class::ItemInterpretation)
        attr_reader :child
      }

      expect(klass.new.traverse!.child).to be_a(klass::ItemInterpretation)
    end

    it "is available at instance level, so the inline path gets the same rung" do
      klass = journey_class {
        stage def interpret = @child = excurse(journey(:item_interpretation) { stage(:compute) { nil } })
        attr_reader :child
      }

      expect(klass.new.traverse!.child).to be_succeeded
    end
  end
end
# rubocop:enable RSpec/DescribeClass
