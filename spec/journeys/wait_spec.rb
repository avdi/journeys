# frozen_string_literal: true

require "spec_helper"

# ADR-0020: waiting on the world — the wait layer.
# ADR-0020.
#
# The instance variables below belong to the fixture journeys.
RSpec.describe Journeys::Journey::Wait do
  let(:concierge) do
    clock = Journeys::Journey::VirtualClock.new(now: Time.zone.local(2026, 7, 26, 12))
    Journeys::Journey::TestConcierge.new(clock:)
  end

  before { outfit_with(concierge:) }

  def advance(seconds = nil, to: nil) = concierge.advance(seconds, to:)

  # :reek:UtilityFunction — spec-local fixture builders hold no state.
  def waiting_journey(&gate)
    Class.new do
      include Journeys::Journey
      def self.name = "WaitProbe"

      attr_reader :arrived_at

      stage :hold
      define_method(:hold, &gate)
      stage def finish = @arrived_at = :done
    end.new
  end

  describe "the gate" do
    it "parks when the wake is not due" do
      run = waiting_journey { wait for: 300 }.traverse

      expect(run).to be_waiting
      expect(run).not_to be_error
      expect(run).not_to be_snagged
      expect(run).not_to be_failed
      expect(run).to be_halted
    end

    it "falls straight through when the wake is already due" do
      past = concierge.now - 1
      run = waiting_journey { wait until: past }.traverse

      expect(run).to be_succeeded
      expect(run.arrived_at).to eq(:done)
    end

    it "holds the cursor on the stage that parked, unlogged" do
      run = waiting_journey { wait for: 300 }.traverse

      expect(run.stage).to eq(:hold)
      expect(run.log).not_to include("hold")
    end

    it "refuses a call that names no condition at all" do
      run = waiting_journey { wait }

      expect { run.traverse! }.to raise_error(ArgumentError, /needs a condition/)
    end

    it "refuses two conditions, naming the composed form instead" do
      run = waiting_journey { wait for: 300, until: Time.current }

      expect { run.traverse! }.to raise_error(ArgumentError, /compose them instead/)
    end
  end

  describe "wakes by name (ADR-0020)" do
    it "resolves `for:` and `until:` through the registry like any other wake" do
      expect(Journeys::Journey::Wake.resolve(:for)).to be(Journeys::Journey::AfterWake)
      expect(Journeys::Journey::Wake.resolve(:until)).to be(Journeys::Journey::AtWake)
    end

    it "finds a wake the framework ships by convention, with nothing registered" do
      expect(Journeys::Journey::Wake.resolve(:readable))
        .to be(Journeys::Journey::ReadableWake)
    end

    it "refuses a name nobody registered, listing what it knows" do
      expect { Journeys::Journey::Wake.resolve(:teleport) }
        .to raise_error(Journeys::Journey::UnknownWake, /teleport/)
    end

    it "takes an application's own wake by its registered name" do
      quota_wake = Class.new(Journeys::Journey::Wake) do
        def initialize(user)
          super()
          @user = user
        end

        # :reek:UnusedParameters — this probe is never due, so the run parks.
        def due?(now:) = false

        def description = "quota for #{@user}"
      end
      Journeys::Journey::Wake.register(:quota, quota_wake)

      run = waiting_journey { wait quota: "alice" }.traverse

      expect(run).to be_waiting
      expect(run.journey_wait.description).to eq("quota for alice")
    ensure
      Journeys::Journey::Wake.registry.delete(:quota)
    end

    it "hands the journey's own courier and handle to a mail wake the call site only named" do
      run = waiting_journey { wait mail: String }.traverse

      expect(run).to be_awaiting_mail
      expect(run.journey_wait.description).to eq("mail matching String")
    end
  end

  describe "the fourth outcome (ADR-0020)" do
    subject(:run) { waiting_journey { wait for: 300 }.traverse }

    it "is not an error, so the strict drive stays quiet" do
      expect { waiting_journey { wait for: 300 }.traverse! }.not_to raise_error
    end

    it "carries no error value" do
      expect(run.error).to be_nil
    end

    it "is not over, so the run is still steppable" do
      expect(run).not_to be_over
    end

    it "announces itself as itself" do
      seen = []
      journey = waiting_journey { wait for: 300 }
      journey.journey_listeners << ->(event, _j, **payload) { seen << [event, payload] }
      journey.traverse

      expect(seen.map(&:first)).to include(:stage_waiting)
      expect(seen.map(&:first)).not_to include(:stage_snagged)
    end

    it "describes what it is waiting for" do
      expect(run.journey_wait.description).to eq("after 300s")
    end
  end

  describe "the anchor rule (ADR-0020)" do
    subject(:run) { waiting_journey { wait for: 300 } }

    it "resolves the deadline at the first park" do
      run.traverse

      expect(run.journey_wait.wake_at).to eq(concierge.now + 300)
    end

    it "does not re-anchor on re-entry" do
      run.traverse
      deadline = run.journey_wait.wake_at

      advance 299
      run.traverse

      expect(run).to be_waiting
      expect(run.journey_wait.wake_at).to eq(deadline)
    end

    it "passes once the anchored deadline arrives" do
      run.traverse
      advance 300
      run.traverse

      expect(run).to be_succeeded
    end

    it "re-anchors when the stage states a different wake" do
      seconds = 300
      journey = waiting_journey { wait for: seconds }
      journey.traverse
      first = journey.journey_wait.wake_at

      seconds = 600
      advance 10
      journey.traverse

      expect(journey.journey_wait.wake_at).not_to eq(first)
    end
  end

  describe "an absolute wake" do
    it "waits for the instant and needs no anchor" do
      three_pm = concierge.now + 3.hours
      run = waiting_journey { wait until: three_pm }
      run.traverse
      expect(run).to be_waiting

      advance(to: three_pm)
      run.traverse

      expect(run).to be_succeeded
    end
  end

  describe "IO readiness" do
    it "waits for the handle, and the spec makes it ready" do
      reader, writer = IO.pipe
      run = waiting_journey { wait on: Journeys::Journey::Wake.readable(reader) }

      run.traverse
      expect(run).to be_waiting
      expect(run.journey_wait.description).to match(/readable/)
      expect(run.journey_wait.wake_at).to be_nil

      writer.write("chunk")
      run.traverse

      expect(run).to be_succeeded
    ensure
      reader&.close
      writer&.close
    end
  end

  describe "a composite (ADR-0020)" do
    it "is due when either member is" do
      reader, writer = IO.pipe
      deadline = concierge.now + 60
      wake = Journeys::Journey::Wake.readable(reader) | Journeys::Journey::Wake.at(deadline)
      run = waiting_journey { wait on: wake }

      run.traverse
      expect(run).to be_waiting

      writer.write("early")
      run.traverse

      expect(run).to be_succeeded
    ensure
      reader&.close
      writer&.close
    end

    it "books the earliest deadline among its members" do
      soon = concierge.now + 60
      later = concierge.now + 600
      wake = Journeys::Journey::Wake.at(later) | Journeys::Journey::Wake.at(soon)
      run = waiting_journey { wait on: wake }.traverse

      expect(run.journey_wait.wake_at).to eq(soon)
    end

    it "carries no wake_at when no member is temporal" do
      reader, = IO.pipe
      wake = Journeys::Journey::Wake.readable(reader)
      run = waiting_journey { wait on: wake }.traverse

      expect(run.journey_wait.wake_at).to be_nil
    ensure
      reader&.close
    end
  end

  describe "the boundary rule (ADR-0020)" do
    def owner_of(child)
      Class.new do
        include Journeys::Journey
        def self.name = "WaitOwner"

        attr_reader :arrived_at

        define_method(:journey_child) { child }
        stage def send_child = excurse(journey_child)
        stage def finish = @arrived_at = :done
      end.new
    end

    it "parks the owner when the child is waiting" do
      run = owner_of(waiting_journey { wait for: 300 }).traverse

      expect(run).to be_waiting
      expect(run).not_to be_error
      expect(run.arrived_at).to be_nil
    end

    it "walks on once the child's wake comes due" do
      run = owner_of(waiting_journey { wait for: 300 })
      run.traverse
      advance 300
      run.traverse

      expect(run).to be_succeeded
      expect(run.arrived_at).to eq(:done)
    end

    def party_of(*children)
      Class.new do
        include Journeys::Journey
        def self.name = "WaitParty"

        attr_reader :muster

        define_method(:journey_party) { children }
        stage def send_party = @party = journey_party.map {|child| detach(child) }
        stage def call_roll = @muster = rejoin(@party, on_error: :return)
      end.new
    end

    # :reek:UtilityFunction — spec-local fixture builders hold no state.
    def unwatchable
      Class.new(Journeys::Journey::Wake) do
        # :reek:UnusedParameters — a wake that is never due ignores the clock.
        def due?(now:) = false
        def description = "the unwatchable"
      end.new
    end

    it "reports a member nobody can wake as stuck, not arrived" do
      barren = unwatchable
      child = waiting_journey { wait on: barren }
      owner = party_of(child).tap(&:traverse)

      expect(owner.muster.arrived).to be_empty
      expect(owner.muster.troubled.map(&:child)).to eq([child])
      expect(owner.muster.troubled.first.reason).to be_a(described_class)
      expect(owner.muster.troubled.first).to be_snagged
    end

    it "parks the owner on the earliest deadline while members of its party wait" do
      late = waiting_journey { wait for: 300 }
      early = waiting_journey { wait for: 100 }
      owner = party_of(late, early).tap(&:traverse)

      expect(owner).to be_waiting
      expect(owner.muster).to be_nil
      expect(owner.journey_wait.wake_at).to eq(concierge.now + 100)
    end

    it "calls the roll again at each wake, and decides it when the last member is in" do
      late = waiting_journey { wait for: 300 }
      early = waiting_journey { wait for: 100 }
      owner = party_of(late, early).tap(&:traverse)

      advance 100
      owner.traverse
      expect(early).to be_succeeded
      expect(owner.journey_wait.wake_at).to eq(concierge.now + 200)

      advance 200
      owner.traverse
      expect(owner).to be_succeeded
      expect(owner.muster).to contain_exactly(late, early)
    end

    it "decides nothing about a troubled member while another member waits" do
      failing = waiting_journey { fail!(:refused) }
      owner = party_of(failing, waiting_journey { wait for: 300 }).tap(&:traverse)
      expect(owner).to be_waiting

      advance 300
      owner.traverse

      expect(owner.muster.troubled.map(&:reason)).to eq([:refused])
      expect(owner.muster.arrived.length).to eq(1)
    end

    it "parks the owner behind a waiting member when the drive is told not to wait" do
      outfit_with(concierge: Journeys::Journey::Concierge.new)
      owner = party_of(waiting_journey { wait for: 300 }).tap { _1.traverse(wait: false) }

      expect(owner).to be_waiting
      expect(owner.journey_wait.wake_at).to be_within(1).of(Journeys::Journey.now + 300)
    end

    it "waits behind a member on a deadline though another member is stuck" do
      barren = unwatchable
      owner = party_of(waiting_journey { wait on: barren }, waiting_journey { wait for: 300 }).tap(&:traverse)

      expect(owner).to be_waiting
      expect(owner.journey_wait.wake_at).to eq(concierge.now + 300)
    end

    it "keeps driving the round while a sibling is still freeing the waiter" do
      reader, writer = IO.pipe
      waiter = waiting_journey { wait on: Journeys::Journey::Wake.readable(reader) }
      writing = Class.new do
        include Journeys::Journey
        def self.name = "WaitWriter"

        define_method(:journey_pipe) { writer }
        stage def wind_up = nil
        stage def write_it = journey_pipe.write("chunk")
      end.new

      owner = party_of(waiter, writing).tap(&:traverse)

      expect(owner.muster).to contain_exactly(waiter, writing)
    ensure
      reader&.close
      writer&.close
    end
  end

  describe "the concierge (ADR-0020)" do
    it "answers :parked for a wake it recognizes but will not wait out" do
      run = waiting_journey { wait for: 300 }.traverse

      expect(run.journey_attend).to eq(:parked)
    end

    it "answers :proceed once the wake is due" do
      run = waiting_journey { wait for: 300 }.traverse
      advance 300

      expect(run.journey_attend).to eq(:proceed)
    end

    it "answers :stuck for a wake offering nothing anyone can watch" do
      barren = Class.new(Journeys::Journey::Wake) do
        # :reek:UnusedParameters — a wake that is never due ignores the clock.
        def due?(now:) = false
        def description = "the unwatchable"
      end.new
      run = waiting_journey { wait on: barren }.traverse

      expect(run.journey_attend).to eq(:stuck)
    end
  end

  # Wait.from_data parses the persisted wake_at with stdlib Time.iso8601,
  # restoring a plain Time, while the framework's own now (Journey.clock, set to
  # Time.current at boot) is an ActiveSupport::TimeWithZone. due?'s now >=
  # wake_at has to hold across that mix, which this pins against a real zone
  # rather than the plain Time the active_support_free_spec's subprocess is
  # restricted to.
  describe "a restored wait compared against a real TimeWithZone" do
    def restored(wake_at:)
      wake = Journeys::Journey::Wake.at(wake_at)
      described_class.from_data(described_class.for(wake, now: wake_at - 1).to_data)
    end

    it "is not yet due against a TimeWithZone before the restored wake_at" do
      Time.use_zone("Pacific Time (US & Canada)") do
        wake_at = Time.zone.local(2026, 7, 26, 15, 0, 0)
        wait = restored(wake_at:)

        expect(wait.due?(now: wake_at - 1)).to be(false)
      end
    end

    it "is due against a TimeWithZone at or after the restored wake_at" do
      Time.use_zone("Pacific Time (US & Canada)") do
        wake_at = Time.zone.local(2026, 7, 26, 15, 0, 0)
        wait = restored(wake_at:)

        expect(wait.due?(now: wake_at)).to be(true)
        expect(wait.due?(now: wake_at + 1)).to be(true)
      end
    end
  end
end
