# frozen_string_literal: true

require "spec_helper"

# A scout's companions (ADR-0037): the example's `accompany`, a travelog
# body's, then the registry layers; unanswered, the declared default runs
# only on an integrated scout or under a passed-through need's default.
RSpec.describe Journeys::Journey::TestBench::Companions do
  let(:unset) { Journeys::Journey.const_get(:UNSET) }
  let(:journey_class) do
    Class.new do
      include Journeys::Journey
      def self.name = "CompanionsProbe"

      companion(:courier) { :real_courier }

      stage def read_courier = nil
    end
  end
  let(:companion_registry) { Journeys::Journey::TestBench::Registry.new }
  # The reading journey, as much of it as the source asks: which need's
  # default is running.
  let(:reading_journey) { Data.define(:journey_answering_need) }
  let(:bench) do
    Journeys::Journey::TestBench.new(registry: Journeys::Journey::TestBench::Registry.new,
                                         companions: companion_registry)
  end

  def a_scout = Journeys::Journey::TestBench::Scout.new(bench:, journey_class:)

  def ask(scout, name = :courier, journey: journey_class.new) = scout.companions.companion_for(name, journey:)

  def rungs(scout) = scout.journal.crossings(kind: :companion).map(&:rung)

  def journey_answering(need) = reading_journey.new(need)

  describe "precedence, nearest first" do
    it "takes the example's accompany over the travelog's" do
      scout = a_scout
      scout.accompany(courier: :example_courier)
      scout.running_travelog_body { scout.accompany(courier: :travelog_courier) }

      expect(ask(scout)).to eq(:example_courier)
      expect(rungs(scout)).to eq([:accompanied])
    end

    it "takes the travelog's accompany over the registry's" do
      companion_registry.register(:courier) { :registry_courier }
      scout = a_scout
      scout.running_travelog_body { scout.accompany(courier: :travelog_courier) }

      expect(ask(scout)).to eq(:travelog_courier)
      expect(rungs(scout)).to eq([:travelog])
    end

    it "answers from the registry when nothing accompanied the name" do
      companion_registry.register(:courier) { :registry_courier }
      scout = a_scout

      expect(ask(scout)).to eq(:registry_courier)
      expect(rungs(scout)).to eq([:registry])
    end
  end

  describe "one answer per name per scout" do
    it "hands one scout the same object on every ask, calling the factory once" do
      calls = []
      scout = a_scout
      scout.accompany(:courier) { calls.push(:built) && Object.new }

      first = ask(scout)

      expect(ask(scout)).to be(first)
      expect(calls).to eq([:built])
    end

    it "hands two scouts their own registry fakes" do
      companion_registry.register(:courier) { Object.new }

      expect(ask(a_scout)).not_to be(ask(a_scout))
    end

    it "returns a Method value uncalled" do
      maker = Object.new.method(:object_id)
      scout = a_scout
      scout.accompany(courier: maker)

      expect(ask(scout)).to be(maker)
    end

    it "refuses an accompany once the name resolved on this scout" do
      scout = a_scout
      scout.accompany(courier: :first)
      ask(scout)

      expect { scout.accompany(courier: :second) }
        .to raise_error(ArgumentError,
                        ":courier was already resolved on this scout; an accompany now would never be read")
    end
  end

  describe "absence" do
    it "refuses accompanying nil" do
      expect { a_scout.accompany(courier: nil) }
        .to raise_error(ArgumentError,
                        "accompany(courier: nil): an optional companion cannot be made absent here; " \
                        "nil means unanswered")
    end

    it "refuses a factory that answers nil" do
      scout = a_scout
      scout.accompany(:courier) { nil }

      expect { ask(scout) }
        .to raise_error(Journeys::Journey::UnmetCompanion,
                        "companion :courier answered nil; " \
                        "an optional companion cannot be made absent here; nil means unanswered")
    end

    it "refuses a registry factory that answers nil" do
      companion_registry.register(:courier) { nil }

      expect { ask(a_scout) }.to raise_error(Journeys::Journey::UnmetCompanion, /answered nil/)
    end
  end

  describe "when nothing answers" do
    it "lets the default run on an integrated scout, journaling the fall-through" do
      scout = a_scout
      scout.integrate!

      expect(ask(scout)).to be(unset)
      expect(rungs(scout)).to eq([:default])
    end

    it "asks again once the scout is isolated, since a fall-through is never remembered" do
      scout = a_scout
      scout.integrate!
      ask(scout)
      scout.isolate!

      expect { ask(scout) }.to raise_error(Journeys::Journey::UnmetCompanion)
    end

    it "raises on an isolated scout, naming the bench's two fixes" do
      expect { ask(a_scout) }.to raise_error(
        Journeys::Journey::UnmetCompanion,
        "companion :courier for CompanionsProbe: nothing on this isolated scout answers it; register " \
        "bench.companion(:courier) { … } in JourneyTestBenchSupport.configure, or accompany(:courier) { … }"
      )
    end

    it "lets the default run for that read only while a passed-through need's default reads it" do
      scout = a_scout
      scout.passthrough(:route)

      expect(ask(scout, journey: journey_answering(:route))).to be(Journeys::Journey.const_get(:UNSET_THIS_READ))
      expect(rungs(scout)).to eq([:default])
    end

    it "raises while a need nobody passed through is the reader" do
      scout = a_scout
      scout.passthrough(:route)

      expect { ask(scout, journey: journey_answering(:other_need)) }
        .to raise_error(Journeys::Journey::UnmetCompanion, /nothing on this isolated scout answers it/)
    end
  end
end
