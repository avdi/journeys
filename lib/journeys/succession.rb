# frozen_string_literal: true

module Journeys
  module Journey
    # Who a journey took its remaining work over from, and who it handed that
    # work on to (ADR-0016). Nesting is `fork` — the parent stays on the stack and
    # waits; a relay is the tail call, so no frame is added and nobody waits.
    #
    # Three references that change together, under the rule that makes them one
    # object's: a nominated successor is **provisional** until the stage that
    # named it completes, exactly as a provisional next stage is (`Position`),
    # so a stage that snags after calling `relay` leaves no successor behind.
    # Committing is also the one moment both journeys are in hand, which is why
    # the link back is made here rather than at either end.
    class Succession
      # What this journey took over from. The successor starts a **fresh log** —
      # a log is the history of stages *this* journey completed, and inheriting
      # one would quietly redefine `past?(:x)` from "I did this" to "someone in
      # my lineage did this", which is not a question a stage body asks. The
      # `enacted` ledger goes the other way, reachable *through* this link
      # rather than copied, because `enacted?` is an idempotency guard and must
      # not weaken across a succession.
      attr_reader :predecessor, :successor

      def initialize(journey:) = @journey = journey

      def nominate(successor) = @provisional = successor

      # Dropped on every outcome that is not a completion, in step with the
      # provisional next stage it travels with.
      def discard_provisional = @provisional = nil

      def took_over_from(predecessor) = @predecessor = predecessor

      def commit
        successor = @provisional
        @provisional = nil
        return unless successor

        journey = @journey
        successor.journey_succession.took_over_from(journey)
        journey.journey_pass_drive_terms(successor)
        @successor = successor
        journey.journey_notify(:succeeded_by, successor:)
      end

      # The end of the chain: a journey that handed its remaining work on is
      # answerable for where that work got to, which is what makes `traverse!`
      # raise on a successor's error rather than silently reporting the
      # predecessor's clean finish.
      def last = @successor&.journey_last || @journey
    end
  end
end
