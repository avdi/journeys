# frozen_string_literal: true

require "spec_helper"

# The `enact` class macro (ADR-0006) under the mediation convention (ADR-0007,
# ADR-0007): a declaration names the effect, the bang method is the raw action, and
# the generated bangless entry point is the mediated one Ruby can typo-check.
# rubocop:disable RSpec/DescribeClass
RSpec.describe "Journey.enact macro" do

  let(:klass) do
    Class.new do
      include Journeys::Journey
      def self.name = "EnactMacroProbe"

      attr_reader :stored, :cleared, :confirmed

      stage def hand_over
        store_canonical_item(item: :an_item)
        clear_preference_store
        confirm_items(items: %i[a b])
      end

      enact def store_canonical_item!(item:) = @stored = item

      enact(:clear_preference_store) { @cleared = true }

      private

      def confirm_items!(items:) = @confirmed = items
      enact :confirm_items
    end
  end

  describe "the registry" do
    it "registers every declared effect by its manifest name" do
      expect(klass.journey_enactments.keys)
        .to contain_exactly(:store_canonical_item, :clear_preference_store, :confirm_items)
    end

    it "accumulates across inheritance without writing back to the superclass" do
      subclass = Class.new(klass) do
        enact(:extra) { :done }
      end
      expect(subclass.journey_enactments.keys).to include(:store_canonical_item, :extra)
      expect(klass.journey_enactments.keys).not_to include(:extra)
    end

    it "merges options declared for an effect a second time" do
      klass.enact :confirm_items, guaranteed: true
      expect(klass.journey_enactments.fetch(:confirm_items).guaranteed).to be(true)
    end

    it "returns the effect key, so `stage enact def` composes" do
      expect(klass.enact(:composed) { :done }).to eq(:composed)
    end
  end

  describe "the generated entry point" do
    it "mediates the def-captured bang action" do
      journey = klass.new.traverse!
      expect(journey.stored).to eq(:an_item)
    end

    it "mediates a declared block action" do
      journey = klass.new.traverse!
      expect(journey.cleared).to be(true)
    end

    it "mediates a bare declaration standing over a private raw method" do
      journey = klass.new.traverse!
      expect(journey.confirmed).to eq(%i[a b])
    end

    it "records the ledger key under the declared name, which is the method's own" do
      journey = klass.new.traverse!
      expect(journey.enacted?(:confirm_items)).to be(true)
      expect(journey.enacted?(:never_declared)).to be(false)
    end

    it "routes through the enactor, so an interceptor sees the payload" do
      manifest = []
      journey = klass.new
      journey.journey_enactor = ->(name, args, kwargs, _action) { manifest << [name, args, kwargs] }
      journey.traverse!
      expect(manifest).to include([:store_canonical_item, [], { item: :an_item }])
    end

    it "is private, so the only way in from outside is the raw bang method" do
      expect(klass.private_instance_methods).to include(:store_canonical_item, :confirm_items)
      expect(klass.public_instance_methods).not_to include(:store_canonical_item)
    end

    it "leaves the raw bang method callable, unmediated and unrecorded" do
      journey = klass.new
      journey.__send__(:store_canonical_item!, item: :raw_item)
      expect(journey.stored).to eq(:raw_item)
      expect(journey.enacted?(:store_canonical_item)).to be(false)
    end
  end

  describe "a stage that is one handover: `stage enact def`" do
    let(:composed_class) do
      Class.new do
        include Journeys::Journey
        def self.name = "StageEnactProbe"

        attr_reader :swept

        stage enact def sweep! = @swept = true
      end
    end

    it "registers the stage under the manifest name, bang and all stripped" do
      expect(composed_class.journey_itinerary_stages).to eq([:sweep])
    end

    it "runs the mediated entry point, so the handover is on the manifest" do
      journey = composed_class.new.traverse!
      expect(journey.swept).to be(true)
      expect(journey.enacted?(:sweep)).to be(true)
    end

    it "goes through the enactor, so a test enactor intercepts the stage's whole body" do
      journey = composed_class.new
      journey.journey_enactor = ->(*) { :held }
      journey.traverse!
      expect(journey.swept).to be_nil
      expect(journey.enacted?(:sweep)).to be(true)
    end

    it "composes in the other declaration order too" do
      klass = Class.new do
        include Journeys::Journey
        def self.name = "EnactStageProbe"

        attr_reader :swept

        enact stage def sweep! = @swept = true
      end
      journey = klass.new.traverse!
      expect(journey.enacted?(:sweep)).to be(true)
      expect(journey.swept).to be(true)
    end

    it "says what is missing when a bang stage has no mediating declaration" do
      klass = Class.new do
        include Journeys::Journey
        def self.name = "UnmediatedStageProbe"

        stage def sweep! = :done
      end
      expect { klass.new.traverse }
        .to raise_error(Journeys::Journey::StageError, /has no sweep to run/)
    end
  end

  describe "the symbol call site" do
    it "still reaches a declared effect's action" do
      journey = klass.new
      journey.__send__(:enact, :clear_preference_store)
      expect(journey.cleared).to be(true)
    end
  end

  describe "what a declaration refuses" do
    it "rejects a bare name whose bang implementation does not exist yet" do
      expect {
        Class.new do
          include Journeys::Journey
          def self.name = "ForwardPromiseProbe"
          enact :not_written_yet
        end
      }.to raise_error(Journeys::Journey::StageError, /not_written_yet!/)
    end

    it "refuses to clobber an existing method with the generated entry point" do
      expect {
        Class.new do
          include Journeys::Journey
          def self.name = "EnactCollisionProbe"
          def deliver = :hand_written
          enact(:deliver) { :done }
        end
      }.to raise_error(Journeys::Journey::StageError, /deliver/)
    end
  end

  describe "the default action ladder" do
    let(:ladder_class) do
      Class.new do
        include Journeys::Journey
        def self.name = "EnactLadderProbe"

        attr_reader :performed

        enact(:deliver) { @performed = :declared_block }

        def hand_over_with_own_action = enact(:deliver) { @performed = :call_site_block }

        private

        def deliver!(...) = @performed = :bang_method
      end
    end

    it "prefers a block passed at the call site" do
      journey = ladder_class.new
      journey.hand_over_with_own_action
      expect(journey.performed).to eq(:call_site_block)
    end

    it "then the block the declaration carried" do
      journey = ladder_class.new
      journey.__send__(:deliver)
      expect(journey.performed).to eq(:declared_block)
    end

    it "then the bang method, when the declaration carried no block" do
      journey = Class.new do
        include Journeys::Journey
        def self.name = "EnactBangLadderProbe"

        attr_reader :performed

        enact def deliver! = @performed = :bang_method
      end.new
      journey.__send__(:deliver)
      expect(journey.performed).to eq(:bang_method)
    end

    it "names the missing bang method when an undeclared effect has no action at all" do
      journey = Class.new do
        include Journeys::Journey
        def self.name = "EnactNoActionProbe"
      end.new
      expect { journey.__send__(:enact, :mystery) }
        .to raise_error(Journeys::Journey::StageError, /mystery!/)
    end
  end
end
# rubocop:enable RSpec/DescribeClass
