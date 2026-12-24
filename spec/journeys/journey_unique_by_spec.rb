# frozen_string_literal: true

require "spec_helper"

# `unique_by:` (ADR-0006): per-entry discriminators in the enacted ledger,
# enforcing idempotency by declaration, with the elision observable.
# rubocop:disable RSpec/DescribeClass
RSpec.describe "Journey enact unique_by:" do
  let(:klass) do
    Class.new do
      include Journeys::Journey
      def self.name = "UniqueByProbe"

      attr_reader :stored

      def store_twice(item_id) = 2.times { store_canonical_item(item_id:) }

      docket unique_by: :item_id
      enact def store_canonical_item!(item_id:) = (@stored ||= []) << item_id
    end
  end

  describe "enforcement" do
    it "performs the first handover for a discriminator" do
      journey = klass.new
      journey.__send__(:store_canonical_item, item_id: 7)
      expect(journey.stored).to eq([7])
    end

    it "elides a repeat handover under the same discriminator" do
      journey = klass.new
      journey.store_twice(7)
      expect(journey.stored).to eq([7])
    end

    it "still performs a handover under a different discriminator" do
      journey = klass.new
      journey.store_twice(7)
      journey.store_twice(9)
      expect(journey.stored).to eq([7, 9])
    end

    it "keeps one ledger entry per discriminator" do
      journey = klass.new
      journey.store_twice(7)
      journey.store_twice(9)
      expect(journey.enacted.to_data).to match("store_canonical_item" => { "7" => String, "9" => String })
    end

    it "does not reach the enactor for an elided handover" do
      seen = []
      journey = klass.new
      journey.journey_enactor = ->(name, _args, kwargs, _action) { seen << [name, kwargs] }
      journey.store_twice(7)
      expect(seen).to eq([[:store_canonical_item, { item_id: 7 }]])
    end
  end

  describe "the elision is observable" do
    it "notifies :effect_elided with the effect and its discriminator" do
      events = []
      journey = klass.new
      journey.journey_listeners << ->(event, _journey, **payload) { events << [event, payload] }
      journey.store_twice(7)
      expect(events).to include([:effect_elided, { effect: :store_canonical_item, discriminator: 7 }])
    end

    it "notifies :effect_enacted only for the handover that happened" do
      events = []
      journey = klass.new
      journey.journey_listeners << ->(event, _journey, **payload) { events << [event, payload] }
      journey.store_twice(7)
      enacted = events.select {|event,| event == :effect_enacted }
      expect(enacted.length).to eq(1)
    end
  end

  describe "asking about one entry" do
    it "answers per discriminator" do
      journey = klass.new
      journey.store_twice(7)
      expect(journey.enacted?(:store_canonical_item, item_id: 7)).to be(true)
      expect(journey.enacted?(:store_canonical_item, item_id: 9)).to be(false)
    end

    it "answers about the name when asked without a payload" do
      journey = klass.new
      journey.store_twice(7)
      expect(journey.enacted?(:store_canonical_item)).to be(true)
    end

    it "answers when one entry left" do
      journey = klass.new
      travel_to(Time.utc(2026, 7, 25, 9, 15)) { journey.store_twice(7) }
      expect(journey.enacted_at(:store_canonical_item, item_id: 7)).to eq("2026-07-25T09:15:00Z")
    end

    it "survives a process boundary, so a resumed run elides rather than repeats" do
      journey = klass.new
      journey.store_twice(7)
      restored = klass.from_journey_snapshot(JSON.parse(JSON.generate(journey.to_journey_snapshot)))
      restored.store_twice(7)
      expect(restored.stored).to be_nil
      expect(restored.enacted?(:store_canonical_item, item_id: 7)).to be(true)
    end
  end

  describe "the effect a handover carries" do
    let(:effect) { Journeys::Journey::Effect }

    let(:effect_probe) do
      Class.new do
        include Journeys::Journey
        def self.name = "EffectProbe"

        attr_reader :stored

        docket unique_by: :item_id
        enact def store_canonical_item!(item_id: nil) = (@stored ||= []) << item_id
        docket unique_by: :operation_type
        enact def charge_usage!(operation_type:) = operation_type
        enact def confirm_items! = nil
      end
    end

    # An enactor that answers `for_effect`, keeping each Effect it is handed.
    let(:effect_recorder) do
      Class.new do
        attr_reader :effects

        def initialize = @effects = []

        def for_effect(effect, _args, _kwargs, _action) = @effects << effect
      end
    end

    def handed_over(journey)
      recorder = effect_recorder.new
      journey.journey_enactor = recorder
      yield journey
      recorder.effects
    end

    def addressed(effects)
      expect(effects).to all(be_a(effect))
      effects.map {|handed| [handed.name, handed.instance] }
    end

    it "hands an enactor answering for_effect the Effect" do
      effects = handed_over(effect_probe.new) {|journey|
        journey.__send__(:store_canonical_item, item_id: 7)
        journey.__send__(:store_canonical_item)
        journey.__send__(:confirm_items)
        journey.__send__(:charge_usage, operation_type: :vision)
      }

      expect(addressed(effects)).to eq([
        [:store_canonical_item, 7], [:store_canonical_item, nil],
        [:confirm_items, nil], [:charge_usage, "vision"],
      ])
    end

    it "hands a payload-less handover of a unique_by: effect over as its bare Effect" do
      effects = handed_over(effect_probe.new) {|journey| journey.__send__(:store_canonical_item) }

      expect(addressed(effects)).to eq([[:store_canonical_item, nil]])
    end

    it "computes the discriminator once per handover" do
      computed = 0
      counting = Class.new do
        include Journeys::Journey
        def self.name = "CountingUniqueByProbe"

        docket unique_by: ->(item_id:) { (computed += 1) && item_id }
        enact def store!(item_id:) = item_id
      end

      effects = handed_over(counting.new) {|journey| journey.__send__(:store, item_id: 7) }

      expect(addressed(effects)).to eq([[:store, 7]])
      expect(computed).to eq(1)
    end

    ["", "a b"].each do |discriminator|
      # [pin]
      it "hands over, and elides a repeat of, the discriminator #{discriminator.inspect} under NullEnactor" do
        journey = klass.new

        journey.store_twice(discriminator)

        expect(journey.stored).to eq([discriminator])
      end

      it "files the discriminator #{discriminator.inspect} as the instance under PassthroughEnactor, once" do
        journey = klass.new
        enactor = Journeys::Journey::PassthroughEnactor.new(passthrough: [:store_canonical_item])
        journey.journey_enactor = enactor

        journey.store_twice(discriminator)

        expect(enactor.manifest.map(&:instance)).to eq([discriminator])
        expect(journey.stored).to eq([discriminator])
      end
    end

    describe "an undeclared name outside the grammar" do
      let(:unchartered) do
        Class.new do
          include Journeys::Journey
          def self.name = "UncharteredEnactProbe"
        end
      end

      def withholding_the_name
        raise_error(Journeys::Journey::StageError) {|error|
          expect(error.message).to start_with("enact for UncharteredEnactProbe: ")
          expect(error.message).not_to include("Bad Name")
        }
      end

      {
        "NullEnactor" => -> { Journeys::Journey::NullEnactor.new },
        "PassthroughEnactor" => -> { Journeys::Journey::PassthroughEnactor.new },
        "a lambda enactor" => -> { ->(_name, args, kwargs, action) { action.call(*args, **kwargs) } },
      }.each do |enactor_label, enactor|
        it "raises StageError at the handover under #{enactor_label}" do
          journey = unchartered.new
          journey.journey_enactor = enactor.call
          ran = false

          expect { journey.enact(:"Bad Name") { ran = true } }.to withholding_the_name
          expect(ran).to be(false)
        end
      end

      it "raises StageError, withholding the name, from a journey chartered for its enactments" do
        chartered = Class.new do
          include Journeys::Journey
          def self.name = "CharteredEnactProbe"

          charter :enactments
        end

        expect { chartered.new.enact(:"Bad Name") { nil } }
          .to raise_error(Journeys::Journey::StageError) {|error|
            expect(error.message).to start_with("enact for CharteredEnactProbe: ")
            expect(error.message).not_to include("Bad Name")
          }
      end

      it "raises StageError when asked whether, or when, it was handed over" do
        journey = unchartered.new

        expect { journey.enacted?(:"Bad Name") }.to withholding_the_name
        expect { journey.enacted_at(:"Bad Name") }.to withholding_the_name
      end
    end

    # [pin]
    it "calls an enactor answering only call with the Symbol name" do
      seen = []
      journey = effect_probe.new
      journey.journey_enactor = ->(name, _args, _kwargs, _action) { seen << name }

      journey.__send__(:store_canonical_item, item_id: 7)
      journey.__send__(:confirm_items)

      expect(seen).to eq(%i[store_canonical_item confirm_items])
    end

    # [pin]
    it "notifies :effect_enacted with the Symbol name" do
      events = []
      journey = effect_probe.new
      journey.journey_listeners << ->(event, _journey, **payload) { events << [event, payload[:effect]] }

      journey.__send__(:store_canonical_item, item_id: 7)

      expect(events).to include(%i[effect_enacted store_canonical_item])
    end
  end

  describe "the forms a declaration may take" do
    it "reads a callable against the payload the action receives" do
      klass = Class.new do
        include Journeys::Journey
        def self.name = "CallableUniqueByProbe"

        attr_reader :stored

        docket unique_by: ->(item:) { item.fetch(:id) }
        enact def store!(item:) = (@stored ||= []) << item
      end
      journey = klass.new
      2.times { journey.__send__(:store, item: { id: 4, note: "same" }) }
      expect(journey.stored.length).to eq(1)
      expect(journey.enacted?(:store, item: { id: 4 })).to be(true)
    end

    it "reads an Integer as a subscript into the positional payload" do
      klass = Class.new do
        include Journeys::Journey
        def self.name = "PositionalUniqueByProbe"

        attr_reader :deleted

        docket unique_by: 0
        enact def delete_item_sources!(id) = (@deleted ||= []) << id
      end
      journey = klass.new
      2.times { journey.__send__(:delete_item_sources, "abc") }
      expect(journey.deleted).to eq(["abc"])
    end

    it "refuses a discriminator that is not an identifier, naming the callable form" do
      klass = Class.new do
        include Journeys::Journey
        def self.name = "NonScalarUniqueByProbe"

        docket unique_by: :item
        enact def store!(item:) = item
      end
      expect { klass.new.__send__(:store, item: Object.new) }
        .to raise_error(Journeys::Journey::StageError, /unique_by: ->\(item:\) \{ item\.id \}/)
    end

    it "names the discriminator's class and never its value, which can be a listener's payment card note" do
      klass = Class.new do
        include Journeys::Journey
        def self.name = "ContentUniqueByProbe"

        docket unique_by: :item
        enact def store!(item:) = item
      end
      expect { klass.new.__send__(:store, item: { subject: "SECRET-MATERIAL" }) }
        .to raise_error(Journeys::Journey::StageError) {|error|
          expect(error.message).to include("Hash")
          expect(error.message).not_to include("SECRET-MATERIAL")
        }
    end

    it "matches a Symbol discriminator across the JSON round-trip that makes it a String" do
      klass = Class.new do
        include Journeys::Journey
        def self.name = "SymbolUniqueByProbe"

        attr_reader :charged

        docket unique_by: :period
        enact def charge!(period:) = (@charged ||= []) << period
      end
      journey = klass.new
      journey.__send__(:charge, period: :weekly)
      restored = klass.from_journey_snapshot(JSON.parse(JSON.generate(journey.to_journey_snapshot)))
      expect(restored.enacted?(:charge, period: :weekly)).to be(true)
    end
  end
end
# rubocop:enable RSpec/DescribeClass
