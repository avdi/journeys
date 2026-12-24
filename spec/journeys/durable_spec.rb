# frozen_string_literal: true

require "spec_helper"

# A durable journey (ADR-0034), told against the in-memory haven so the
# framework's half is exercised with no table at all.
RSpec.describe Journeys::Journey::Durable do
  let(:haven) { Journeys::Journey::MemoryHaven.new }
  let(:haven_registry) { Journeys::Journey::HavenRegistry.new("DurableProbe" => haven) }

  around {|example| Journeys::Journey.with_havens(haven_registry) { example.run } }

  before do
    stub_const("DurableProbe", Class.new do
      include Journeys::Journey::Durable

      field :owner, required: true
      field :note
      field :count, default: 0
      field :pending, ending: :clear, default: []

      snapshot :tally

      def self.handed = @handed ||= []

      stage def gather
        @tally = { "seen" => 2 }
        self.count += 2
        pending << "a"
      end

      docket payload: -> { { kind: "charge" } }, unique_by: :kind
      stage enact def hand_over!(kind:) = DurableProbe.handed << [kind, id]

      stage def settle = self.count += 1
    end)
  end

  def new_run(**) = DurableProbe.new(owner: "someone", **)

  describe "fields" do
    it "reads each field's default until it is written, and never shares a default between runs" do
      first = new_run
      first.pending << "a"

      expect(first).to have_attributes(owner: "someone", count: 0, note: nil)
      expect(new_run.pending).to eq([])
    end

    it "refuses a field the class does not declare, and a required one left out" do
      expect { new_run(nope: 1) }.to raise_error(ArgumentError, /declares no field nope/)
      expect { DurableProbe.new }.to raise_error(ArgumentError, /requires owner/)
    end

    it "names the fields every ending clears as carried in flight" do
      expect(DurableProbe.journey_carried_in_flight).to eq(%w[pending])
    end

    it "refuses an ending it does not know" do
      expect {
        DurableProbe.field :odd, ending: :later
      }.to raise_error(ArgumentError, /ending: must be one of/)
    end

    it "refuses, when the class is admitted, metadata no layer of its haven reads" do
      DurableProbe.field :odd, erasre: :keep

      expect { new_run }
        .to raise_error(Journeys::Journey::ConfigurationError, /metadata its haven does not read: erasre/)
    end

    it "admits metadata a capability of its haven reads, and asks that capability to admit the fields" do
      tagging = Class.new(DelegateClass(Journeys::Journey::Haven)) do
        def feature(name) = name == :tag ? self : __getobj__.feature(name)
        def feature?(name) = !feature(name).nil?
        def admit_fields(klass) = (@admitted = klass)
        attr_reader :admitted
      end
      DurableProbe.field :odd, tag: :anything

      decorated = tagging.new(haven)
      registry = Journeys::Journey::HavenRegistry.new("DurableProbe" => decorated)
      Journeys::Journey.with_havens(registry) do
        expect(new_run.odd).to be_nil
      end
      expect(decorated.admitted).to be(DurableProbe)
    end

    it "refuses a method defined over a field declared before it" do
      expect { DurableProbe.class_eval { stage def note = nil } }
        .to raise_error(Journeys::Journey::ConfigurationError, /declares note as a field/)
    end

    it "refuses a required field given as nil" do
      expect { DurableProbe.new(owner: nil) }.to raise_error(ArgumentError, /requires owner/)
    end

    it "refuses a name the class already answers: a field, a register, a stage" do
      %i[note log gather].each do |name|
        expect { DurableProbe.field name }
          .to raise_error(Journeys::Journey::ConfigurationError, /already answers #{name}/)
      end
    end
  end

  describe "without a haven" do
    let(:haven_registry) { Journeys::Journey::HavenRegistry.new }

    it "refuses to build a run" do
      expect { new_run }.to raise_error(Journeys::Journey::NoHaven, /DurableProbe has no haven/)
    end

    it "refuses to find one" do
      expect { DurableProbe.find(1) }.to raise_error(Journeys::Journey::NoHaven)
    end

    it "names the declaring journey as the key to register, from a subclass too" do
      stub_const("DurableProbe::Part", Class.new(DurableProbe))

      expect { DurableProbe::Part.new(owner: "someone") }
        .to raise_error(Journeys::Journey::NoHaven, /register\("DurableProbe", haven\)/)
    end

    it "is a configuration error, which no job retries" do
      expect(Journeys::Journey::NoHaven.ancestors).not_to include(Journeys::Journey::StoreError)
    end
  end

  describe "writing and restoring" do
    it "is written at launch, so a strategy has an id to enqueue" do
      run = new_run
      run.launch

      expect(run.id).not_to be_nil
    end

    it "is written at every boundary, and restored with its registers, fields and members" do
      run = new_run
      run.traverse(through: :gather)

      found = DurableProbe.find(run.id)

      expect(found).to have_attributes(cursor: :hand_over, owner: "someone", count: 2, pending: ["a"])
      expect(found.log).to include("gather")
      expect(found.instance_variable_get(:@tally)).to eq({ "seen" => 2 })
      expect(found).to be_journey_restored
    end

    it "finds a run by the String id a GlobalID carries" do
      run = new_run
      run.launch

      expect(DurableProbe.find(run.id.to_s)).to eq(run)
    end

    it "never hands a restored run the object that wrote it" do
      run = new_run
      run.traverse(through: :gather)
      run.pending << "written later"

      expect(DurableProbe.find(run.id).pending).to eq(["a"])
    end

    it "does not hand an effect over twice however often the run is restored" do
      run = new_run
      run.traverse(to: :hand_over)
      run.continue

      2.times { DurableProbe.find(run.id).__send__(:hand_over, kind: "charge") }

      expect(DurableProbe.handed).to eq([["charge", run.id]])
    end

    it "loses a race to a newer write" do
      run = new_run
      run.traverse(to: :gather)
      DurableProbe.find(run.id).traverse(through: :gather)

      expect { run.continue }.to raise_error(Journeys::Journey::StaleStoreError)
    end
  end

  describe "a run held by value" do
    it "is refused as a parent's member, which would lose its id and fields" do
      expect { new_run.to_journey_snapshot }
        .to raise_error(Journeys::Journey::ConfigurationError, /hold its id as a member/)
    end

    it "is refused from a parent's member data" do
      expect { DurableProbe.from_journey_snapshot({ "cursor" => "gather", "log" => [] }) }
        .to raise_error(Journeys::Journey::ConfigurationError, /hold its id as a member/)
    end

    it "rebuilds from a snapshot only as an unlodged copy, for a reader that never writes it" do
      snapshot = Journeys::Journey::Snapshot.new(cursor: :gather, log: [],
                                                     error: nil, failed: false, members: {})

      expect(DurableProbe.from_snapshot(snapshot)).to have_attributes(cursor: :gather, id: nil)
    end

    it "refuses to write a copy rebuilt from a snapshot, which would lodge a second run" do
      snapshot = Journeys::Journey::Snapshot.new(cursor: :gather, log: [],
                                                     error: nil, failed: false, members: {})
      copy = DurableProbe.from_snapshot(snapshot)

      expect { copy.journey_lodging }
        .to raise_error(Journeys::Journey::ConfigurationError, /restore the run/)
    end

    it "is refused from the plain hash a parent's member would hold" do
      expect { DurableProbe.from_journey_snapshot({ "cursor" => "gather" }) }
        .to raise_error(Journeys::Journey::ConfigurationError, /hold its id as a member/)
    end

    it "parks at a waypoint through its haven, with its fields, and is found back" do
      waypoint = Journeys::Journey::Waypoint.new(attributes: { owner: "someone", count: 5 },
                                                     members: { tally: { "seen" => 1 } })

      parked = waypoint.park(DurableProbe, :settle)

      expect(parked).to be_journey_restored.and have_attributes(cursor: :settle, owner: "someone", count: 5)
      expect(parked.log).to include("gather", "hand_over")
      expect(parked.instance_variable_get(:@tally)).to eq({ "seen" => 1 })
    end
  end

  describe "ending" do
    it "drops members and in-flight fields, keeps the rest, and stamps the ending by the run's clock" do
      run = new_run
      run.traverse

      found = DurableProbe.find(run.id)

      expect(found).to have_attributes(count: 3, pending: [], owner: "someone")
      expect(found.instance_variable_get(:@tally)).to be_nil
      expect(run.pending).to eq([])
      expect(haven.ended_at(run.id)).to be_within(1).of(run.journey_concierge.now)
    end

    it "keeps the moment of the first ending when an ended run is written again" do
      run = new_run
      run.traverse
      first = haven.ended_at(run.id)
      run.journey_lodging.write_without_members

      expect(haven.ended_at(run.id)).to eq(first)
    end
  end

  describe "the in-memory haven" do
    it "refuses a run it does not hold as that run's own fault" do
      expect {
        DurableProbe.find(404)
      }.to raise_error(Journeys::Journey::FaultyRecordError, /404 is not here/)
    end

    it "answers when a run was lodged: nil before its first write, and never moved by a later one" do
      run = new_run
      expect(run.journey_lodging.lodged_at).to be_nil

      first = Time.utc(2026, 5, 1, 9)
      travel_to(first) { run.journey_lodging.write }
      travel_to(first + 3600) { run.journey_lodging.write }

      expect(DurableProbe.find(run.id).journey_lodging.lodged_at).to eq(first)
    end

    it "is the :ephemeral capability" do
      expect(haven.feature?(:ephemeral)).to be(true)
    end

    it "shows how many runs it holds and never what they hold" do
      new_run(note: "private").launch

      expect([haven.inspect, DurableProbe.find(1).journey_lodging.inspect].join).not_to include("private")
    end

    it "ends a run it holds in flight where it is stored, once, and leaves an ended one alone" do
      run = new_run.tap { _1.traverse(through: :gather) }

      expect(haven.end_unloadable(DurableProbe, run.id, reason: :faulty)).to eq(1)
      expect(haven.end_unloadable(DurableProbe, run.id, reason: :faulty)).to eq(0)
      ended = DurableProbe.find(run.id)
      expect(ended).to have_attributes(failed?: true, error: :faulty, pending: [], count: 2)
      expect(ended.instance_variable_get(:@tally)).to be_nil
      expect(haven.ended_at(run.id)).not_to be_nil
    end

    it "leaves a run written since the cutoff alone" do
      run = new_run.tap { _1.traverse(through: :gather) }

      expect(haven.end_unloadable(DurableProbe, run.id, reason: :faulty, untouched_since: 1.day.ago)).to eq(0)
    end

    it "redacts an owner's runs: in-flight ones end first, then the redaction takes what it names" do
      finished = new_run(note: "private").tap(&:traverse)
      in_flight = new_run(note: "private").tap { _1.traverse(through: :gather) }
      other = DurableProbe.new(owner: "someone else", note: "theirs").tap(&:traverse)

      haven.redact(DurableProbe, owned_by: { owner: "someone" }, clear: [:note], replace: { owner: "[gone]" },
                                 reason: :purged, at: Time.current)

      expect(DurableProbe.find(finished.id)).to have_attributes(
        owner: "[gone]", note: nil, count: 3, error: nil
      )
      expect(DurableProbe.find(in_flight.id)).to have_attributes(owner: "[gone]", failed?: true)
      expect(DurableProbe.find(in_flight.id).instance_variable_get(:@tally)).to be_nil
      expect(DurableProbe.find(other.id)).to have_attributes(owner: "someone else", note: "theirs")
    end

    it "keeps a claim's work while the run holds, and the next write is not stale" do
      run = new_run.tap { _1.journey_lodging.write }

      expect(run.journey_lodging.claim_current { :done }).to eq(:done)
      expect { run.traverse(through: :gather) }.not_to raise_error
    end

    # It proves the version check and nothing more: holding no transaction,
    # it has already run the block when it finds the run taken.
    it "refuses a claim once another write took the run, after its block has run" do
      run = new_run.tap { _1.journey_lodging.write }
      DurableProbe.find(run.id).traverse(through: :gather)
      ran = false

      expect { run.journey_lodging.claim_current { ran = true } }
        .to raise_error(Journeys::Journey::StaleStoreError)
      expect(ran).to be(true)
    end

    it "writes an isolated write as it writes any other" do
      run = new_run.tap { _1.journey_lodging.write_isolated }

      expect(DurableProbe.find(run.id).owner).to eq("someone")
    end

    it "redacts only the runs every owned_by pair matches, and takes field names as strings too" do
      noted = new_run(note: "private").tap(&:traverse)
      plain = new_run.tap(&:traverse)

      haven.redact(DurableProbe, owned_by: { owner: "someone", note: "private" }, clear: ["note"],
                                 replace: { "owner" => "[gone]" }, reason: :purged, at: Time.current)

      expect(DurableProbe.find(noted.id)).to have_attributes(owner: "[gone]", note: nil)
      expect(DurableProbe.find(plain.id)).to have_attributes(owner: "someone")
    end

    it "answers no rows for its classes, as a store error" do
      expect { DurableProbe.journey_rows }
        .to raise_error(Journeys::Journey::StoreError, /DurableProbe has no run table/)
    end

    it "refuses to end a run by column write, as a store error" do
      run = new_run.tap(&:traverse)

      expect { DurableProbe.journey_end_unloadable(run.id, reason: :faulty_record) }
        .to raise_error(Journeys::Journey::StoreError, /DurableProbe has no run table/)
    end

    it "refuses erasure, as a store error" do
      expect { DurableProbe.journey_erase(owner: "someone", at: Time.current) }
        .to raise_error(Journeys::Journey::StoreError, /DurableProbe has no run table/)
    end
  end

  describe "identity" do
    before { stub_const("DurableProbe::Part", Class.new(DurableProbe)) }

    it "belongs to the declaring journey, which its subclasses share" do
      expect(DurableProbe::Part.journey_declarer).to be(DurableProbe)
      expect(DurableProbe::Part.journey_haven).to be(haven)
    end

    it "keeps a subclass from persisting members of its own" do
      stub_const("DurableProbe::Keeper", Class.new(DurableProbe) { snapshot :own_tally })

      expect { DurableProbe::Keeper.new(owner: "someone") }
        .to raise_error(Journeys::Journey::ConfigurationError, /cannot persist own_tally/)
    end

    it "lets a subclass keep members that never persist" do
      stub_const("DurableProbe::Scratcher", Class.new(DurableProbe) { snapshot scratch: { persist: false } })

      expect(DurableProbe::Scratcher.new(owner: "someone")).to be_a(DurableProbe::Scratcher)
    end

    it "keeps a subclass from declaring fields of its own" do
      expect { DurableProbe::Part.field :extra }
        .to raise_error(Journeys::Journey::ConfigurationError, /declared on DurableProbe/)
    end

    it "makes a saved run equal to every object for it, and an unsaved one equal only to itself" do
      run = new_run

      expect(run).not_to eq(new_run)

      run.launch

      expect(DurableProbe.find(run.id)).to eq(run).and(have_attributes(hash: run.hash))
    end

    it "inspects as its class, id and stage, never its in-flight state" do
      run = new_run(note: "private")

      expect(run.inspect).to eq("#<DurableProbe id: nil, stage: :embark>")
    end
  end
end
