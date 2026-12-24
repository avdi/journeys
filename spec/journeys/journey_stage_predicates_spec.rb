# frozen_string_literal: true

require "spec_helper"

# ADR-0002: parameterized at?/past?/ahead_of? plus macro-generated at_<name>?/
# past_<name>? sugar. ADR-0002.
RSpec.describe Journeys::Journey do
  def journey_class(&body)
    Class.new do
      include Journeys::Journey
      class_eval(&body) if body
    end
  end

  describe "#at?" do
    it "is true when the cursor is on the named stage" do
      journey = staged_at(journey_class { stage def alpha = nil }, :alpha)
      expect(journey.at?(:alpha)).to be(true)
    end

    it "is false when the cursor is elsewhere" do
      journey = staged_at(journey_class {
        stage def alpha = nil
        stage def beta  = nil
      }, :alpha)
      expect(journey.at?(:beta)).to be(false)
    end

    it "accepts a diversion name" do
      journey = staged_at(journey_class {
        stage def main = nil
        diversion def cleanup = nil
      }, :main)
      expect(journey.at?(:cleanup)).to be(false)
    end

    it "raises StageError eagerly for an unknown stage name" do
      journey = journey_class { stage def alpha = nil }.new
      expect { journey.at?(:typo) }
        .to raise_error(Journeys::Journey::StageError, /typo/)
    end
  end

  describe "#past?" do
    it "is false before the stage has ever completed" do
      journey = staged_at(journey_class { stage def alpha = nil }, :alpha)
      expect(journey.past?(:alpha)).to be(false)
    end

    it "is true once the stage has completed" do
      journey = journey_class { stage def alpha = nil }.new
      journey.traverse(through: :alpha)
      expect(journey.past?(:alpha)).to be(true)
    end

    it "is log-based: stays true after a divert-back onto the same stage" do
      klass = journey_class {
        attr_accessor :hits, :looped

        stage def alpha = (self.hits = (hits || []) << :alpha)
        stage def beta
          self.hits = (hits || []) << :beta
          stage(:alpha) unless looped
          self.looped = true
        end
      }
      journey = klass.new
      journey.traverse(through: :beta) # alpha, beta both log; beta re-stages :alpha
      expect(journey.stage).to eq(:alpha) # cursor diverted back onto alpha
      expect(journey.at?(:alpha)).to be(true)
      expect(journey.past?(:alpha)).to be(true) # already logged from the first pass
    end

    it "raises StageError eagerly for an unknown stage name" do
      journey = journey_class { stage def alpha = nil }.new
      expect { journey.past?(:typo) }
        .to raise_error(Journeys::Journey::StageError, /typo/)
    end
  end

  describe "#ahead_of?" do
    it "is the complement of past? for an on-itinerary stage not yet reached" do
      journey = staged_at(journey_class {
        stage def alpha = nil
        stage def beta  = nil
      }, :alpha)
      expect(journey.ahead_of?(:beta)).to be(true)
    end

    it "is false once the stage has completed" do
      journey = journey_class { stage def alpha = nil }.new
      journey.traverse(through: :alpha)
      expect(journey.ahead_of?(:alpha)).to be(false)
    end

    it "is true for a diversion never walked" do
      journey = staged_at(journey_class {
        stage def main = nil
        diversion def cleanup = nil
      }, :main)
      expect(journey.ahead_of?(:cleanup)).to be(true)
    end

    it "is false for a diversion once it has run" do
      klass = journey_class {
        stage def main = stage(:cleanup)
        diversion def cleanup = nil
      }
      journey = klass.new
      journey.traverse(through: :cleanup)
      expect(journey.ahead_of?(:cleanup)).to be(false)
    end

    it "raises StageError eagerly for an unknown stage name" do
      journey = journey_class { stage def alpha = nil }.new
      expect { journey.ahead_of?(:typo) }
        .to raise_error(Journeys::Journey::StageError, /typo/)
    end
  end

  describe "generated per-stage predicates" do
    it "stage generates at_<name>?/past_<name>? sugar over the parameterized forms" do
      journey = staged_at(journey_class { stage def query_candidates = nil }, :query_candidates)
      expect(journey.at_query_candidates?).to be(true)
      expect(journey.past_query_candidates?).to be(false)
      journey.continue
      expect(journey.at_query_candidates?).to be(false)
      expect(journey.past_query_candidates?).to be(true)
    end

    it "diversion generates the same sugar" do
      klass = journey_class {
        stage def main = stage(:cleanup)
        diversion def cleanup = nil
      }
      journey = klass.new
      expect(journey.past_cleanup?).to be(false)
      journey.traverse(through: :cleanup)
      expect(journey.past_cleanup?).to be(true)
    end

    it "generated predicates are public" do
      klass = journey_class { stage def alpha = nil }
      expect(klass.public_instance_methods).to include(:at_alpha?, :past_alpha?)
    end

    it "system stages (:embark/:arrive) get no generated forms" do
      klass = journey_class { stage def alpha = nil }
      expect(klass.new).not_to respond_to(:at_embark?)
      expect(klass.new).not_to respond_to(:at_depart?)
      expect(klass.new).not_to respond_to(:at_arrive?)
    end

    it "an enact+stage composition generates predicates through the same stage registration" do
      klass = journey_class {
        stage enact def helper! = nil
      }
      journey = staged_at(klass, :helper)
      expect(journey.at_helper?).to be(true)
    end

    it "raises StageError at declaration time when a generated name collides" do
      expect {
        journey_class {
          def at_alpha? = "hand-written"
          stage def alpha = nil
        }
      }.to raise_error(Journeys::Journey::StageError, /at_alpha\?/)
    end

    it "does not re-generate (or collide) when a subclass re-declares an inherited stage" do
      parent = journey_class { stage :alpha }
      expect { Class.new(parent) { stage :alpha } }.not_to raise_error
    end
  end
end
