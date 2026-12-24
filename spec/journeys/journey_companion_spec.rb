# frozen_string_literal: true

require "spec_helper"

# ADR-0037: a companion is a collaborator the journey travels with. It resolves
# through the outfit's companions, then the declaration's block, then
# UnmetCompanion; lazily, once per in-memory journey, and never as an ask.
# rubocop:disable RSpec/DescribeClass
RSpec.describe "Journey.companion" do
  # :reek:UtilityFunction — a spec-local fixture builder; no instance state.
  def journey_class(name = "CompanionProbe", &body)
    Class.new do
      include Journeys::Journey
      define_singleton_method(:name) { name }

      class_eval(&body)
    end
  end

  def counting_companion_class(calls)
    journey_class {
      companion(:courier) { calls.push(:built) && :real_courier }
      define_method(:read_courier) { courier }
    }
  end

  describe "the resolution ladder" do
    let(:klass) do
      journey_class do
        companion(:courier) { :real_courier }

        def read_courier = courier
      end
    end

    it "runs the declared block when the outfit has no answer" do
      expect(klass.new.read_courier).to eq(:real_courier)
    end

    it "takes the outfit's answer over the block, which then never runs" do
      calls = []
      outfit_with(companions: { courier: :fake_courier })

      expect(counting_companion_class(calls).new.read_courier).to eq(:fake_courier)
      expect(calls).to be_empty
    end

    it "falls to the block when the outfit answers nil" do
      outfit_with(companions: { courier: nil })

      expect(klass.new.read_courier).to eq(:real_courier)
    end

    it "falls to the block when the outfit answers unset" do
      outfit_with(companions: Journeys::Journey::NullCompanions.new)

      expect(klass.new.read_courier).to eq(:real_courier)
    end

    it "returns a callable answer as the companion, uncalled" do
      courier = :fake.method(:to_s)
      outfit_with(companions: { courier: })

      expect(klass.new.read_courier).to be(courier)
    end

    it "is not answered by the provisioner, which answers needs" do
      journey = klass.new
      journey.provisioner = { courier: :provided }

      expect(journey.read_courier).to eq(:real_courier)
    end
  end

  describe "an unanswered companion" do
    it "raises UnmetCompanion naming the key and class when no block is declared" do
      klass = journey_class("BodylessProbe") {
        companion :courier

        def read_courier = courier
      }

      expect { klass.new.read_courier }
        .to raise_error(Journeys::Journey::UnmetCompanion,
                        /unanswered companion :courier for BodylessProbe/)
    end

    it "raises UnmetCompanion when a required companion's block returns nil" do
      klass = journey_class("NilProbe") {
        companion(:courier) { nil }

        def read_courier = courier
      }

      expect { klass.new.read_courier }
        .to raise_error(Journeys::Journey::UnmetCompanion,
                        /companion :courier for NilProbe resolved to nil/)
    end
  end

  describe "an optional companion" do
    let(:klass) do
      journey_class do
        companion(:camera, optional: true) { nil }

        def read_camera = camera
        def camera_present = camera?
      end
    end

    it "returns nil and answers false to its predicate when it resolves to nothing" do
      journey = klass.new

      expect(journey.read_camera).to be_nil
      expect(journey.camera_present).to be(false)
    end

    it "answers true to its predicate when it resolves to something" do
      outfit_with(companions: { camera: :lens })
      journey = klass.new

      expect(journey.camera_present).to be(true)
      expect(journey.read_camera).to eq(:lens)
    end

    it "returns nil when declared without a block and the outfit has no answer" do
      bodyless = journey_class {
        companion :camera, optional: true

        def read_camera = camera
      }

      expect(bodyless.new.read_camera).to be_nil
    end

    it "takes its option from a docket" do
      docketed = journey_class {
        docket optional: true
        companion(:camera) { nil }

        def read_camera = camera
      }

      expect(docketed.new.read_camera).to be_nil
    end

    it "generates no predicate for a required companion" do
      required = journey_class { companion(:courier) { :real_courier } }

      expect(required.private_method_defined?(:courier?)).to be(false)
    end

    it "keeps its reader and predicate private" do
      expect(klass.private_method_defined?(:camera)).to be(true)
      expect(klass.private_method_defined?(:camera?)).to be(true)
    end
  end

  describe "lazy and memoized" do
    let(:calls) { [] }
    let(:klass) { counting_companion_class(calls) }

    it "does not run the block before the first read" do
      klass.new

      expect(calls).to be_empty
    end

    it "runs the block once across repeated reads" do
      journey = klass.new
      3.times { journey.read_courier }

      expect(calls).to eq([:built])
    end

    it "runs the block once when the predicate is asked before the reader" do
      seen = calls
      optional = journey_class {
        companion(:camera, optional: true) { seen.push(:built) && :lens }

        def camera_then_read = [camera?, camera]
      }

      expect(optional.new.camera_then_read).to eq([true, :lens])
      expect(seen).to eq([:built])
    end

    it "is resolved by no stage of its own: a journey that never reads it never builds it" do
      klass.class_eval { stage def go = nil }
      klass.new.traverse!

      expect(calls).to be_empty
    end
  end

  describe "not an ask" do
    let(:events) { [] }
    let(:klass) do
      journey_class do
        companion(:courier) { :real_courier }

        def read_courier = courier
        def read_fact = need(:fact) { :known }
      end
    end

    before { ambient_listener(->(event, _journey, **) { events << event }) }

    it "a need read in the same journey is heard by an outfit listener" do
      klass.new.read_fact

      expect(events).to include(:need_resolved)
    end

    it "notifies no listener when a companion is read" do
      klass.new.read_courier

      expect(events).to be_empty
    end
  end

  describe "never snapshotted" do
    let(:calls) { [] }
    let(:klass) do
      recorded = calls
      journey_class do
        snapshot :seen
        stage def look = @seen = courier

        companion(:courier) { recorded.push(:built) && :real_courier }
      end
    end

    it "captures a declared member in the snapshot" do
      journey = klass.new.traverse!

      expect(journey.snapshot.members).to include(:seen)
    end

    it "leaves the companion out of the snapshot and the member protocol" do
      journey = klass.new.traverse!

      expect(journey.snapshot.members.keys).to eq([:seen])
      expect(journey.to_journey_snapshot["members"].keys).to eq(["seen"])
    end

    it "resolves again after a restore, on a fresh memo" do
      journey = klass.new.traverse!
      restored = klass.from_journey_snapshot(journey.to_journey_snapshot)
      restored.__send__(:courier)

      expect(calls).to eq(%i[built built])
    end
  end

  describe "a companion's default never asks a need" do
    it "refuses an inline need asked from a companion's default, naming both" do
      klass = journey_class {
        companion(:courier) { need(:route) { 1 } }

        def read_courier = courier
      }

      expect { klass.new.read_courier }
        .to raise_error(Journeys::Journey::StageError,
                        /companion :courier's default asked need :route/)
    end

    it "refuses a macro need read cold from a companion's default" do
      klass = journey_class {
        need(:route) { :a_route }
        companion(:courier) { route }

        def read_courier = courier
      }

      expect { klass.new.read_courier }
        .to raise_error(Journeys::Journey::StageError,
                        /companion :courier's default asked need :route/)
    end

    it "refuses a macro need read from a companion's default, even once warmed" do
      klass = journey_class {
        need(:route) { :a_route }
        companion(:courier) { route }

        def warm_then_read = [route, courier]
      }

      expect { klass.new.warm_then_read }
        .to raise_error(Journeys::Journey::StageError,
                        /companion :courier's default asked need :route/)
    end

    it "refuses a need asked further down a chain of companion defaults" do
      klass = journey_class {
        companion(:courier) { vehicle }
        companion(:vehicle) { need(:route) { 1 } }

        def read_courier = courier
      }

      expect { klass.new.read_courier }
        .to raise_error(Journeys::Journey::StageError,
                        /companion :vehicle's default asked need :route/)
    end

    it "lets a companion's default read another companion" do
      klass = journey_class {
        companion(:courier) { [:courier, vehicle] }
        companion(:vehicle) { :van }

        def read_courier = courier
      }

      expect(klass.new.read_courier).to eq(%i[courier van])
    end

    it "refuses a companion whose default reads itself" do
      klass = journey_class {
        companion(:courier) { courier }

        def read_courier = courier
      }

      expect { klass.new.read_courier }
        .to raise_error(Journeys::Journey::StageError,
                        /companion :courier's default reads itself/)
    end

    it "refuses companions whose defaults read each other" do
      klass = journey_class {
        companion(:courier) { vehicle }
        companion(:vehicle) { courier }

        def read_courier = courier
      }

      expect { klass.new.read_courier }
        .to raise_error(Journeys::Journey::StageError,
                        /companion :courier's default reads itself \(\[:courier, :vehicle\]\)/)
    end

    it "lets a need's default use a companion" do
      klass = journey_class {
        companion(:courier) { :real_courier }

        def read_route = need(:route) { [courier, :route] }
      }

      expect(klass.new.read_route).to eq(%i[real_courier route])
    end

    it "lets a later need resolve after a companion's default raised" do
      klass = journey_class {
        companion :missing
        companion(:courier) { missing }

        def recover_then_ask
          courier
        rescue Journeys::Journey::UnmetCompanion
          need(:route) { :a_route }
        end
      }

      expect(klass.new.recover_then_ask).to eq(:a_route)
    end
  end

  describe "journey_answering_need" do
    it "is nil while no need's default runs" do
      expect(journey_class { stage def only = nil }.new.journey_answering_need).to be_nil
    end

    it "names the need whose inline default is running" do
      journey = journey_class { def ask = need(:route) { journey_answering_need } }.new

      expect(journey.ask).to eq(:route)
    end

    it "names the need whose declared default is running" do
      journey = journey_class { need(:route) { journey_answering_need } }.new

      expect(journey.__send__(:route)).to eq(:route)
    end

    it "names the need whose raw default is running" do
      journey = journey_class {
        need :route
        def route! = journey_answering_need
      }.new

      expect(journey.__send__(:route)).to eq(:route)
    end

    it "restores the outer need once a need asked inside its default resolves" do
      journey = journey_class {
        def ask = need(:route) { [need(:leg) { journey_answering_need }, journey_answering_need] }
      }.new

      expect(journey.ask).to eq(%i[leg route])
    end

    it "is nil again once a default has raised" do
      journey = journey_class { def ask = need(:route) { raise ArgumentError, "no route" } }.new

      expect { journey.ask }.to raise_error(ArgumentError)
      expect(journey.journey_answering_need).to be_nil
    end

    it "is nil after a provisioner answered, since no default ran" do
      journey = journey_class { def ask = [need(:route) { :default }, journey_answering_need] }.new
      journey.journey_provisioner = { route: :provided }

      expect(journey.ask).to eq([:provided, nil])
    end
  end

  describe "a companions source answering companion_for" do
    let(:source_class) do
      Class.new do
        attr_reader :asked

        def initialize(answer) = @answer = answer

        def companion_for(name, journey:)
          @asked = [name, journey]
          @answer
        end
      end
    end
    let(:klass) do
      journey_class do
        companion(:courier) { :real_courier }

        def read_courier = courier
      end
    end

    it "is asked with the reading journey" do
      source = source_class.new(:fake_courier)
      outfit_with(companions: source)
      journey = klass.new

      expect(journey.read_courier).to eq(:fake_courier)
      expect(source.asked).to eq([:courier, journey])
    end

    it "falls to the block when it answers nil" do
      outfit_with(companions: source_class.new(nil))

      expect(klass.new.read_courier).to eq(:real_courier)
    end

    it "falls to the block when it answers unset, keeping what the block built" do
      calls = []
      outfit_with(companions: source_class.new(Journeys::Journey.const_get(:UNSET)))
      journey = counting_companion_class(calls).new
      2.times { journey.read_courier }

      expect(journey.read_courier).to eq(:real_courier)
      expect(calls).to eq([:built])
    end

    it "runs the block again on every read while it answers unset for this read only" do
      calls = []
      outfit_with(companions: source_class.new(Journeys::Journey.const_get(:UNSET_THIS_READ)))
      journey = counting_companion_class(calls).new
      2.times { journey.read_courier }

      expect(journey.read_courier).to eq(:real_courier)
      expect(calls).to eq(%i[built built built])
    end

    it "keeps a later answer once a this-read-only fall-through has passed" do
      source = source_class.new(Journeys::Journey.const_get(:UNSET_THIS_READ))
      outfit_with(companions: source)
      journey = klass.new
      journey.read_courier
      source.instance_variable_set(:@answer, :fake_courier)

      expect(journey.read_courier).to eq(:fake_courier)
    end

    it "leaves a Hash answering through []" do
      outfit_with(companions: { courier: :hashed_courier })

      expect(klass.new.read_courier).to eq(:hashed_courier)
    end
  end

  describe "inheritance" do
    let(:parent) do
      journey_class("CompanionParent") do
        companion(:courier) { :real_courier }
      end
    end

    it "resolves an inherited companion in a subclass" do
      child = Class.new(parent) { def read_courier = courier }

      expect(child.new.read_courier).to eq(:real_courier)
    end

    it "refuses a subclass redeclaring an inherited companion" do
      expect { Class.new(parent) { companion(:courier) { :other } } }
        .to raise_error(Journeys::Journey::StageError, /courier already defined/)
    end

    it "refuses a subclass redeclaring an inherited need as a companion" do
      need_parent = journey_class("NeedParent") { need(:route) { :a_route } }

      expect { Class.new(need_parent) { companion(:route) { :other } } }
        .to raise_error(Journeys::Journey::StageError, /:route is already a need/)
    end
  end

  describe "an excursion's child" do
    it "resolves its companion through the outfit its parent wears" do
      child_class = journey_class("CompanionChild") {
        attr_reader :seen

        stage def look = @seen = courier

        companion(:courier) { :real_courier }
      }
      parent_class = journey_class("CompanionExcursionParent") {
        attr_reader :child

        stage :run_child
        define_method(:run_child) { @child = excurse(child_class.new) }
      }
      parent = parent_class.new
      parent.journey_outfit = ambient_outfit.with(companions: { courier: :fake_courier })

      expect(parent.traverse!.child.seen).to eq(:fake_courier)
    end
  end

  describe "refusing to clobber" do
    it "refuses a reader somebody wrote" do
      expect {
        journey_class do
          def courier = :hand_written
          companion(:courier) { :real_courier }
        end
      }.to raise_error(Journeys::Journey::StageError, /courier already defined/)
    end

    it "refuses a predicate somebody wrote for an optional companion" do
      expect {
        journey_class do
          def camera? = true
          companion(:camera, optional: true) { nil }
        end
      }.to raise_error(Journeys::Journey::StageError, /camera\? already defined/)
    end

    it "leaves neither a declaration nor a reader behind when it refuses" do
      klass = journey_class { def camera? = true }

      expect { klass.companion(:camera, optional: true) { nil } }
        .to raise_error(Journeys::Journey::StageError)
      expect(klass.journey_companions).not_to have_key(:camera)
      expect(klass.private_method_defined?(:camera)).to be(false)
    end

    it "leaves an inherited declaration untouched when a subclass's redeclaration is refused" do
      parent = journey_class { companion(:courier) { :real_courier } }
      child = Class.new(parent)

      expect { child.companion(:courier, optional: true) { :other } }
        .to raise_error(Journeys::Journey::StageError)
      expect(child.journey_companions.fetch(:courier).optional).to be(false)
    end
  end
end
# rubocop:enable RSpec/DescribeClass
