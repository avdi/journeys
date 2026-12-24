# frozen_string_literal: true

module Journeys
  module Journey
    # The conveyance half of the fiber outfit (ADR-0021), and deliberately almost
    # nothing: every drive is the same stepping loop the inline conveyance walks,
    # run as a guest of the outfit's `FiberConcierge`. The whole difference lives
    # at the seam the loop already had — `journey_attend` between steps — where a
    # park suspends the fiber instead of blocking the process.
    #
    # That is why the two conveyances agree on everything else. A tree driven
    # here commits the same stages in the same order, writes the same registers,
    # notifies the same listeners, and comes to rest in the same state; what it
    # does differently is wait for several things at once, and let a sibling be
    # what frees a waiter.
    #
    # **The pairing is required, not assumed.** The conveyance holds no reactor
    # of its own — one desk per tree is the concierge's rule (ADR-0013), and a
    # conveyance carrying a second one would quietly give a subtree its own sense
    # of time. It reads the desk off the outfit at the moment of use and refuses
    # to drive without one, which is what `Journey.fiber_outfit` exists to hand
    # it.
    class FiberConveyance
      # Without a block the caller wants the step enumerator — hand-driving, or a
      # `to:`/`through:` target — which is stepping rather than scheduling, so it
      # is the plain loop. A wait reached that way finds the desk outside its
      # lobby and gets the base concierge's answer.
      def call(journey, &block)
        return Journey.inline_conveyance(journey) unless block

        desk(journey).convey { Journey.inline_conveyance(journey, &block) }
      end

      # What `RollCall` asks a conveyance that can run a party at once (ADR-0019):
      # each member on its own fiber, all of them on one desk, so the round is a
      # round rather than a queue.
      def abreast(party, &) = desk(party.first).abreast(party, &)

      private

      # :reek:FeatureEnvy — checking the desk is a fitting question, and its
      # answer is about the desk.
      def desk(journey)
        concierge = journey.journey_concierge
        return concierge if concierge.is_a?(FiberConcierge)

        raise StageError,
              "the :fiber conveyance needs a FiberConcierge, not #{concierge.class}; " \
              "see Journey.fiber_outfit"
      end
    end
  end
end
