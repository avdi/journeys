# frozen_string_literal: true

require "spec_helper"

# What a scout's Givens value combines: optional fallback keywords,
# travelog-body values, then retrace-call values, merged shallowly, nearest last.
RSpec.describe Journeys::Journey::TestBench::Givens do
  let(:journey_class) do
    Class.new do
      include Journeys::Journey
      def self.name = "GivensProbe"

      def initialize(recipient: "world", episodes: [])
        super()
        @recipient = recipient
        @episodes = episodes
      end

      stage def plan = @plan.first

      need(:@plan) { [:planned_by, dispatcher] }
      companion(:dispatcher) { :production_dispatcher }

      attr_reader :recipient, :episodes
    end
  end

  def givens(defaults: -> { {} }) = described_class.new(journey_class:, defaults:)

  describe "#keywords" do
    it "merges the defaults, then the travelog layer, then the example layer" do
      merged = givens(defaults: -> { { recipient: "default", episodes: [:default_episode] } })
        .take({ recipient: "travelog" }, source: :travelog)
        .take({ episodes: [:example_episode] }, source: :example)

      expect(merged.keywords).to eq(recipient: "travelog", episodes: [:example_episode])
    end

    describe "#with" do
      it "restores the source layer after the block raises" do
        layered = givens.take({ recipient: "travelog" }, source: :travelog)

        expect do
          layered.with({ recipient: "call" }, source: :example) do
            expect(layered.keywords).to eq(recipient: "call")
            raise ArgumentError, "constructor refused the keyword"
          end
        end.to raise_error(ArgumentError, "constructor refused the keyword")

        expect(layered.keywords).to eq(recipient: "travelog")
      end
    end

    it "lets the example layer win over the travelog layer for the same key" do
      merged = givens.take({ recipient: "travelog" }, source: :travelog)
        .take({ recipient: "example" }, source: :example)

      expect(merged.keywords).to eq(recipient: "example")
    end

    it "replaces a nested value whole, never merging into it" do
      merged = givens(defaults: -> {
        { episodes: %i[first second] }
      }).take({ episodes: [:third] }, source: :example)

      expect(merged.keywords).to eq(episodes: [:third])
    end

    it "runs the defaults once, and only when keywords are first asked for" do
      calls = 0
      counted_defaults = lambda do
        calls += 1
        {}
      end
      layered = givens(defaults: counted_defaults).take({ recipient: "Ada" }, source: :travelog)
      expect(calls).to eq(0)

      layered.keywords
      layered.keywords
      layered.build

      expect(calls).to eq(1)
    end
  end

  describe "#overridden?" do
    it "is false with defaults alone" do
      expect(givens(defaults: -> { { recipient: "default" } })).not_to be_overridden
    end

    it "is true once a travelog or example layer is taken" do
      expect(givens.take({ recipient: "Ada" }, source: :travelog)).to be_overridden
      expect(givens.take({ recipient: "Ada" }, source: :example)).to be_overridden
    end
  end

  describe "#build" do
    it "builds the journey class from the merged keywords" do
      journey = givens.take({ recipient: "Ada" }, source: :example).build

      expect(journey).to be_a(journey_class)
      expect([journey.recipient, journey.episodes]).to eq(["Ada", []])
    end
  end

  describe "#take" do
    it "refuses a layer it does not keep" do
      expect { givens.take({ recipient: "Ada" }, source: :group) }
        .to raise_error(ArgumentError, /no given layer :group/)
    end

    it "names the call it was taken for in a refusal" do
      expect { givens.take({}, source: :travelog) }.to raise_error(ArgumentError, /\Agiven names no keyword/)
      expect { givens.take({}, source: :example) }
        .to raise_error(ArgumentError, /\Aretrace\(given:\) names no keyword/)
    end
  end

  describe ".vet" do
    def vet(pairs) = described_class.vet(pairs, journey_class:, call: "given")

    def refusal_of(pairs)
      vet(pairs)
    rescue ArgumentError => refusal
      refusal.message
    end

    it "accepts constructor keywords" do
      expect { vet(recipient: "opaque-1") }.not_to raise_error
    end

    it "refuses a non-Hash, naming its class" do
      message = refusal_of(["opaque-1"])

      expect(message).to include("given answers the constructor's keywords: a Hash (got an Array)")
      expect(message).not_to include("opaque-1")
    end

    it "refuses a key that is no Symbol, naming the key's class" do
      message = refusal_of("opaque-1" => "opaque-1")

      expect(message).to include("keys are constructor keywords, Symbols (got a key of class String)")
      expect(message).not_to include("opaque-1")
    end

    it "refuses a key naming a companion of the class" do
      message = refusal_of(dispatcher: "opaque-1")

      expect(message).to include(":dispatcher is a companion of GivensProbe; accompany it")
      expect(message).to include("given carries identity and input only")
      expect(message).not_to include("opaque-1")
    end

    it "refuses a key naming a need of the class" do
      message = refusal_of(plan: "opaque-1")

      expect(message).to include(":plan is a need of GivensProbe; provide it")
      expect(message).not_to include("opaque-1")
    end

    it "checks no declarations on a class that is no journey" do
      expect {
        described_class.vet({ plan: 1 }, journey_class: Struct.new(:plan, keyword_init: true), call: "given")
      }
        .not_to raise_error
    end
  end

  describe ".vet_nonempty" do
    def vet_nonempty(pairs) = described_class.vet_nonempty(pairs, journey_class:, call: "given { … }")

    it "refuses pairs that name nothing, naming the call" do
      expect { vet_nonempty({}) }.to raise_error(ArgumentError, "given { … } names no keyword; drop it")
    end

    def refusal_of(pairs)
      vet_nonempty(pairs)
    rescue ArgumentError => refusal
      refusal.message
    end

    it "vets what it takes as .vet does" do
      message = refusal_of(dispatcher: "opaque-1")

      expect(message).to include("given { … }: :dispatcher is a companion of GivensProbe")
      expect(message).not_to include("opaque-1")
    end

    it "accepts constructor keywords" do
      expect { vet_nonempty(recipient: "Ada") }.not_to raise_error
    end
  end
end
