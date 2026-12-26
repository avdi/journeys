# frozen_string_literal: true

module Journeys
  module Journey
    # Who a journey took its remaining work over from, and who it handed that
    # work on to (ADR-0016). Nesting is `fork` — the parent stays on the stack and
    # waits; a relay is the tail call, so no frame is added and nobody waits.
    #
    # Three references that change together, under the rule that makes them one
    # object's: a nominated next leg is **provisional** until the stage that
    # named it completes, exactly as a provisional next stage is (`Position`),
    # so a stage that snags after calling `relay` leaves no next leg behind.
    # Committing is also the one moment both journeys are in hand, which is why
    # the link back is made here rather than at either end.
    class Relay
      # What this journey took over from. The next leg starts a **fresh log** —
      # a log is the history of stages *this* journey completed, and inheriting
      # one would quietly redefine `past?(:x)` from "I did this" to "someone in
      # my lineage did this", which is not a question a stage body asks. The
      # `enacted` ledger goes the other way, reachable *through* this link
      # rather than copied, because `enacted?` is an idempotency guard and must
      # not weaken across a relay.
      attr_reader :previous_leg

      # The class name and id of the next leg, as a store holds them: what lets
      # a run loaded after a crash find the leg it named.
      attr_reader :named

      def initialize(journey:) = @journey = journey

      def nominate(next_leg) = @provisional = next_leg

      # Dropped on every outcome that is not a completion, in step with the
      # provisional next stage it travels with.
      def discard_provisional = @provisional = nil

      def took_over_from(previous_leg) = @previous_leg = previous_leg

      def restore(named) = @named = named&.freeze

      def next_leg = @next_leg ||= found

      def commit
        next_leg = @provisional
        @provisional = nil
        return unless next_leg

        journey = @journey
        next_leg = lodged(next_leg) if storable?(next_leg)
        next_leg.journey_relay.took_over_from(journey)
        journey.journey_pass_drive_terms(next_leg)
        @next_leg = next_leg
        journey.journey_notify(:relayed_to, next_leg:)
      end

      # The end of the chain: a journey that handed its remaining work on is
      # answerable for where that work got to, which is what makes `traverse!`
      # raise on a next leg's error rather than silently reporting the
      # previous leg's clean finish.
      def last = next_leg&.journey_last_leg || @journey

      private

      def storable?(leg) = [@journey, leg].all? { _1.respond_to?(:journey_lodging) }

      # Both rows are written before the stage commits, so no crash leaves a
      # committed relay stage with nothing to say who it relayed to. The leg
      # named first stands: a stage run again finds the leg its first run lodged.
      def lodged(leg)
        return found if @named

        lodging = @journey.journey_lodging
        lodging.atomically do
          leg.journey_lodging.write
          @named = [leg.class.name, leg.id].freeze
          lodging.write
        end
        leg
      end

      def found
        name, id = @named
        name && Object.const_get(name).find(id)
      end
    end
  end
end
