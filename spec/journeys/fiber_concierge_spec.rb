# frozen_string_literal: true

require "spec_helper"

# ADR-0021: the fiber outfit — the conveyance that runs every drive as a guest of
# a reactor concierge. ADR-0020,
# ADR-0021.
#
# Nothing here is substituted: every example drives real journeys through the
# real desk, so a green one is evidence about scheduling rather than about a
# stand-in. The clock is virtual, which is the one thing a spec cannot let pass
# by any other means.
#
# The instance variables below belong to the fixture journeys.
RSpec.describe Journeys::Journey::FiberConcierge do
  let(:concierge) do
    clock = Journeys::Journey::VirtualClock.new(now: Time.zone.local(2026, 7, 26, 12, 0, 0))
    Journeys::Journey::TestFiberConcierge.new(clock:)
  end

  let(:step_cap_listener) { Journeys::Journey::StepCapListener.new }

  before do
    Journeys::Journey.ambient_outfit = Journeys::Journey.fiber_outfit(concierge:)
    ambient_listener(step_cap_listener)
  end

  def advance(seconds = nil, to: nil) = concierge.advance(seconds, to:)

  def step_cap(cap) = step_cap_listener.cap = cap

  # The desk's own register, asked directly: a drive that ended must have left
  # nobody suspended, since anything still in a fiber is state outside the
  # registers.
  def lobby = concierge.instance_variable_get(:@lobby)

  # Every stage every journey in the example committed, in the order the whole
  # tree committed them — which is where interleaving is visible and nowhere
  # else, since a register only ever describes one journey.
  def transcript
    log = []
    ambient_listener(lambda do |event, journey, **payload|
      log << "#{journey.journey_name}.#{payload[:stage]}" if event == :stage_committed
    end)
    log
  end

  # :reek:UtilityFunction — spec-local fixture builders hold no state.
  def waiting_journey(name = "Waiter", &gate)
    Class.new do
      include Journeys::Journey
      define_singleton_method(:name) { name }
      def journey_name = self.class.name

      attr_reader :arrived_at

      stage :hold
      define_method(:hold, &gate)
      stage def finish = @arrived_at = :done
    end.new
  end

  def party_of(*children)
    Class.new do
      include Journeys::Journey
      def self.name = "FiberParty"
      def journey_name = "party"

      attr_reader :muster

      define_method(:journey_party) { children }
      stage def send_party = @party = journey_party.map {|child| detach(child) }
      stage def call_roll = @muster = rejoin(@party, on_error: :return)
    end.new
  end

  describe "the kit" do
    it "pairs the conveyance with the desk, derived from the outfit in hand" do
      outfit = Journeys::Journey.fiber_outfit(concierge:)

      expect(outfit.conveyance).to be_a(Journeys::Journey::FiberConveyance)
      expect(outfit.concierge).to be(concierge)
      expect(outfit.derived_from).not_to be_nil
    end

    it "keeps every other choice the application already made" do
      recorder = ->(_name, args, kwargs, action) { action.call(*args, **kwargs) }
      outfit_with(enactor: recorder)

      expect(Journeys::Journey.fiber_outfit.enactor).to be(recorder)
    end

    it "is named in the conveyance registry, so a verb can peel it" do
      expect(Journeys::Journey.conveyance(:fiber))
        .to be_a(Journeys::Journey::FiberConveyance)
    end

    it "mints a fresh desk per call, because one desk per tree is the rule" do
      expect(Journeys::Journey.fiber_outfit.concierge)
        .not_to be(Journeys::Journey.fiber_outfit.concierge)
    end

    it "refuses to drive without a desk to be a guest of" do
      outfit_with(concierge: Journeys::Journey::Concierge.new)
      run = waiting_journey { nil }

      expect { run.traverse(conveyance: :fiber) }
        .to raise_error(Journeys::Journey::StageError, /needs a FiberConcierge/)
    end
  end

  describe "ordinary driving" do
    it "walks a journey to arrival" do
      run = waiting_journey { nil }.traverse

      expect(run).to be_succeeded
      expect(run.arrived_at).to eq(:done)
      expect(run.log).to eq(%w[embark hold finish arrive])
    end

    it "leaves a snag retryable on the stage that snagged" do
      attempts = 0
      run = waiting_journey { attempts += 1; raise "not yet" if attempts == 1 }

      run.traverse
      expect(run).to be_snagged
      expect(run.stage).to eq(:hold)

      run.traverse

      expect(run).to be_succeeded
    end

    it "ends on a declared failure" do
      run = waiting_journey { fail!(:no) }.traverse

      expect(run).to be_failed
      expect(run.error).to eq(:no)
    end

    it "leaves no guest behind once a drive is over" do
      waiting_journey { nil }.traverse

      expect(lobby.parked).to be_empty
      expect(lobby.instance_variable_get(:@guests)).to be_empty
    end

    it "steps one stage at a time when that is what the caller asked for" do
      run = waiting_journey { nil }
      run.continue

      expect(run.stage).to eq(:hold)
      expect(lobby.instance_variable_get(:@guests)).to be_empty
    end

    it "honors a traversal target, which is stepping rather than scheduling" do
      run = waiting_journey { nil }.traverse(to: :finish)

      expect(run.stage).to eq(:finish)
      expect(run.arrived_at).to be_nil
    end

    it "carries a guest's backtrace out of the fiber that ran it" do
      run = waiting_journey { raise ArgumentError, "deep inside" }.traverse

      expect(run.error.backtrace.join).to include("fiber_concierge_spec")
    end

    it "hands the ambient outfit to the fiber it spawns" do
      seen = nil
      desk = concierge
      run = waiting_journey { seen = Journeys::Journey.ambient_outfit.concierge }
      run.traverse

      expect(seen).to be(desk)
    end
  end

  describe "waiting for the whole lobby at once (ADR-0020)" do
    it "waits once for a party parked on the same interval, not once per member" do
      waiters = Array.new(3) { waiting_journey { wait for: 300 } }
      party = party_of(*waiters)

      party.traverse

      expect(party.muster).to all(be_succeeded)
      expect(concierge.waits).to eq([300])
    end

    it "waits to the earliest deadline anybody named, then to the next" do
      soon = waiting_journey { wait for: 60 }
      later = waiting_journey { wait for: 300 }

      party_of(soon, later).traverse

      expect(concierge.waits).to eq([60, 240])
      expect(concierge.now).to eq(Time.zone.local(2026, 7, 26, 12, 5, 0))
    end

    it "does not wait when the drive asked to be told instead" do
      run = waiting_journey { wait for: 300 }.traverse(wait: false)

      expect(run).to be_waiting
      expect(concierge.waits).to be_empty
    end

    it "re-enters on the anchored deadline exactly as the inline loop does" do
      run = waiting_journey { wait for: 300 }
      run.traverse(wait: false)
      deadline = run.journey_wait.wake_at

      advance 300
      run.traverse(wait: false)

      expect(deadline).to eq(Time.zone.local(2026, 7, 26, 12, 5, 0))
      expect(run).to be_succeeded
    end
  end

  describe "a sibling as the thing that frees a waiter (ADR-0019)" do
    before { stub_const("OrderMail", Data.define(:item_id)) }

    def listener_journey(name)
      Class.new do
        include Journeys::Journey
        define_singleton_method(:name) { "FiberListener" }
        define_method(:journey_name) { name }

        attr_reader :heard

        stage def listen = @heard = receive(matching: OrderMail)
      end.new
    end

    def speaker_journey(name, to:)
      Class.new do
        include Journeys::Journey
        define_singleton_method(:name) { "FiberSpeaker" }
        define_method(:journey_name) { name }
        define_method(:addressee) { to }

        stage def think = nil
        stage def speak = post(OrderMail.new(item_id: "opening"), to: addressee)
      end.new
    end

    it "hands the waiter its mail inside the round the sibling posted it in" do
      listener = listener_journey("listener")
      speaker = speaker_journey("speaker", to: listener.journey_handle)
      seen = transcript

      party_of(listener, speaker).traverse

      expect(listener.heard.item_id).to eq("opening")
      expect(seen).to include("listener.listen")
      expect(seen.index("speaker.speak")).to be < seen.index("listener.listen")
    end

    it "keeps the waiter suspended while a sibling still has stages to walk" do
      listener = listener_journey("listener")
      speaker = speaker_journey("speaker", to: listener.journey_handle)
      seen = transcript

      party_of(listener, speaker).traverse

      expect(seen).to eq(%w[
        party.embark party.send_party
        listener.embark
        speaker.embark speaker.think speaker.speak speaker.arrive
        listener.listen listener.arrive
        party.call_roll party.arrive
      ])
    end

    it "reports a deadlock rather than hanging, naming who waits for what" do
      party = party_of(listener_journey("a"), listener_journey("b")).tap(&:traverse)

      expect(party.muster.arrived).to be_empty
      expect(party.muster.troubled.map {|trouble| trouble.reason.description })
        .to all(eq("mail matching OrderMail"))
    end
  end

  describe "an owner blocked on a child" do
    def owner_of(child)
      Class.new do
        include Journeys::Journey
        def self.name = "FiberOwner"
        def journey_name = "owner"

        attr_reader :arrived_at

        define_method(:journey_child) { child }
        stage def send_child = excurse(journey_child)
        stage def finish = @arrived_at = :done
      end.new
    end

    it "waits with the child rather than unwinding, and walks on when it wakes" do
      run = owner_of(waiting_journey { wait for: 300 }).traverse

      expect(run).to be_succeeded
      expect(run.arrived_at).to eq(:done)
      expect(concierge.waits).to eq([300])
    end

    it "parks with the child when the drive declined to wait" do
      run = owner_of(waiting_journey { wait for: 300 }).traverse(wait: false)

      expect(run).to be_waiting
      expect(run.arrived_at).to be_nil
    end

    it "carries a child's raised error across the fiber that ran it" do
      run = owner_of(waiting_journey { raise ArgumentError, "from the child" }).traverse

      expect(run).to be_snagged
      expect(run.error).to be_a(ArgumentError)
    end

    it "lets a logic error out of the lobby rather than swallowing it" do
      run = owner_of(waiting_journey { stage :nowhere })

      expect { run.traverse }
        .to raise_error(Journeys::Journey::StageError, /nowhere/)
    end
  end

  describe "the step cap still confesses (ADR-0019)" do
    it "stops an accidental loop instead of spinning the desk" do
      looping = Class.new do
        include Journeys::Journey
        def self.name = "FiberLoop"
        def journey_name = "loop"

        stage def spin = stage(:spin)
      end.new

      expect { looping.traverse }
        .to raise_error(Journeys::Journey::StepCapExceeded)
    end

    it "catches a party member's loop, since the count is the whole tree's" do
      spinning = Class.new do
        include Journeys::Journey
        def self.name = "FiberPartyLoop"
        def journey_name = "spinner"

        stage def spin = stage(:spin)
      end
      party = party_of(waiting_journey { nil }, spinning.new)

      expect { party.traverse }
        .to raise_error(Journeys::Journey::StepCapExceeded)
    end
  end

  describe "the transactional claim survives the fiber (ADR-0019)" do
    before { stub_const("OrderMail", Data.define(:item_id)) }

    it "returns mail a snagged stage claimed, so the retry finds it again" do
      attempts = 0
      run = Class.new do
        include Journeys::Journey
        def self.name = "FiberClaimant"
        def journey_name = "claimant"

        attr_reader :taken

        define_method(:one_more!) { attempts += 1 }
        stage def collect
          @taken = receive(matching: OrderMail)
          raise "not this time" if one_more! == 1
        end
      end.new
      courier = Journeys::Journey.ambient_outfit.courier
      run.post(OrderMail.new(item_id: "once"), to: run.journey_handle)

      run.traverse
      expect(run).to be_snagged
      expect(courier.held_for(run.journey_handle).length).to eq(1)

      run.traverse

      expect(run).to be_succeeded
      expect(run.taken.item_id).to eq("once")
    end
  end

  describe "scale" do
    it "holds a large party in one lobby and lets it all in" do
      step_cap 1_000
      waiters = Array.new(50) { waiting_journey { wait for: 300 } }
      party = party_of(*waiters)

      party.traverse

      expect(party.muster).to all(be_succeeded)
      expect(concierge.waits).to eq([300])
      expect(lobby.instance_variable_get(:@guests)).to be_empty
    end

    it "nests as deep as the tree does" do
      step_cap 1_000
      deep = (1..25).inject(waiting_journey("bottom") { nil }) {|child, level|
        owner_of(child, "level-#{level}")
      }

      expect(deep.traverse).to be_succeeded
    end

    def owner_of(child, name)
      Class.new do
        include Journeys::Journey
        define_singleton_method(:name) { name }
        def journey_name = self.class.name

        define_method(:journey_child) { child }
        stage def send_child = excurse(journey_child)
      end.new
    end
  end

  # The virtual clock proves the pooling; only a real desk proves the waiting.
  describe "a desk that really waits" do
    let(:concierge) { Journeys::Journey::FiberConcierge.new }

    it "sleeps once for a whole party rather than once per member" do
      pause = 0.05
      waiters = Array.new(5) { waiting_journey { wait for: pause } }
      party = party_of(*waiters)

      elapsed = ActiveSupport::Benchmark.realtime { party.traverse }

      expect(party.muster).to all(be_succeeded)
      expect(elapsed).to be < (pause * 5)
    end

    it "selects on every handle the lobby is watching, in one call" do
      readers, writers = Array.new(3) { IO.pipe }.transpose
      waiters = readers.map {|reader|
        waiting_journey { wait on: Journeys::Journey::Wake.readable(reader) }
      }
      hand = Thread.new do
        sleep 0.05
        writers.each {|writer| writer.write("go") }
      end

      party_of(*waiters).traverse

      expect(waiters.map(&:arrived_at)).to all(eq(:done))
    ensure
      hand&.join
      readers.to_a.concat(writers.to_a).each(&:close)
    end
  end
end
