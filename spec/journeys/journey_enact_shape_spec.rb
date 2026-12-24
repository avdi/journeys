# frozen_string_literal: true

require "spec_helper"

# What an enactment declaration licenses about its payload (ADR-0006): the
# signature the macro reads off the action it captured, and the optional `given:`
# annotations, which are keyword-only (ADR-0006) and admit any `===`-responder.
# rubocop:disable RSpec/DescribeClass
RSpec.describe "Journey enact payload shapes" do
  def journey_class(&body)
    Class.new do
      include Journeys::Journey
      def self.name = "EnactShapeProbe"
      class_eval(&body) if body
    end
  end

  describe "the signature, which comes free with the declaration" do
    it "is read off a def-captured action" do
      klass = journey_class { enact def deliver!(eml:, level: :normal) = [eml, level] }
      expect(klass.journey_enactments.fetch(:deliver).signature)
        .to eq([%i[keyreq eml], %i[key level]])
    end

    it "is read off a declared block" do
      klass = journey_class { enact(:deliver) {|eml:| eml } }
      expect(klass.journey_enactments.fetch(:deliver).signature).to eq([%i[keyreq eml]])
    end

    it "refuses a payload missing a keyword the action requires" do
      klass = journey_class { enact def deliver!(eml:) = eml }
      expect { klass.new.__send__(:deliver) }
        .to raise_error(Journeys::Journey::StageError, /missing required keyword\(s\) \[:eml\]/)
    end

    it "catches that even under an intercepting enactor, which never runs the action" do
      klass = journey_class { enact def deliver!(eml:) = eml }
      journey = klass.new
      journey.journey_enactor = ->(*) { :held }
      expect { journey.__send__(:deliver) }
        .to raise_error(Journeys::Journey::StageError, /missing required keyword/)
    end

    it "asks nothing of an action that takes whatever it is given" do
      klass = journey_class { enact def anonymize!(**payload) = payload }
      expect { klass.new.__send__(:anonymize) }.not_to raise_error
    end
  end

  describe "given: annotations" do
    it "admits a value its Class annotation matches" do
      klass = journey_class {
        docket given: { count: Integer }
        enact def charge!(count:) = count
      }
      expect { klass.new.__send__(:charge, count: 3) }.not_to raise_error
    end

    it "refuses a value its annotation does not admit, naming both" do
      klass = journey_class {
        docket given: { count: Integer }
        enact def charge!(count:) = count
      }
      expect { klass.new.__send__(:charge, count: "three") }
        .to raise_error(Journeys::Journey::StageError, /payload :count is String, which Integer/)
    end

    it "takes any ===-responder: a Range" do
      klass = journey_class {
        docket given: { credits: (1..) }
        enact def charge!(credits:) = credits
      }
      expect { klass.new.__send__(:charge, credits: 0) }
        .to raise_error(Journeys::Journey::StageError, /:credits/)
    end

    it "takes any ===-responder: a Regexp" do
      klass = journey_class {
        docket given: { eml: /\A(From|Received):/ }
        enact def deliver_contribution!(eml:) = eml
      }
      expect { klass.new.__send__(:deliver_contribution, eml: "From: someone") }
        .not_to raise_error
    end

    it "takes any ===-responder: a lambda" do
      klass = journey_class {
        docket given: { items: ->(value) { value.all?(Integer) } }
        enact def store_items!(items:) = items
      }
      expect { klass.new.__send__(:store_items, items: [1, :two]) }
        .to raise_error(Journeys::Journey::StageError, /:items/)
    end

    it "takes an Archetype, since the floor is only `===`" do
      klass = journey_class {
        docket given: { items: Archetype([Integer]) }
        enact def store_items!(items:) = items
      }
      expect { klass.new.__send__(:store_items, items: [1, 2]) }.not_to raise_error
    end

    it "says nothing about a keyword the call site left out" do
      klass = journey_class {
        docket given: { level: Symbol }
        enact def deliver!(eml:, level: :normal) = [eml, level]
      }
      expect { klass.new.__send__(:deliver, eml: "x") }.not_to raise_error
    end

    it "rejects a given: key naming no keyword parameter, at class-load time" do
      expect {
        journey_class {
          docket given: { itmes: Array }
          enact def store_items!(items:) = items
        }
      }.to raise_error(ArgumentError,
                       /\Aenact :store_items: given: key\(s\) \[:itmes\] name no keyword parameter/)
    end

    it "rejects a non-Hash given:, since annotations are keyword-only" do
      expect {
        journey_class {
          docket given: [Integer]
          enact def store_items!(items:) = items
        }
      }.to raise_error(ArgumentError, /\Aenact :store_items: given: annotates keyword inputs/)
    end

    it "annotates freely when the action takes **payload" do
      klass = journey_class {
        docket given: { account_id: String }
        enact def anonymize!(**payload) = payload
      }
      expect { klass.new.__send__(:anonymize, account_id: :not_a_string) }
        .to raise_error(Journeys::Journey::StageError, /:account_id/)
    end
  end
end
# rubocop:enable RSpec/DescribeClass
