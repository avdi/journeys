# frozen_string_literal: true

module Journeys
  module Journey
    # Persistence as an observation (ADR-0010): the machinery keeps no knowledge of
    # storage, and a durable journey is one that happens to be watched by
    # something that writes down what it sees.
    #
    # It subscribes to the outcome events, which is what puts the write
    # *inside* outcome application rather than in an `ensure` around it (ADR-0004).
    # That placement is the whole point: a stage killed part-way through — by a
    # `StageError`, a `ListenerError`, a misuse — never reaches an outcome, so
    # nothing it half-did is ever projected, and the row stays at the boundary
    # it last reached.
    #
    # It holds nothing: each write goes through the run's lodging as it
    # stands at that outcome, read only when there is something to write, so
    # a run is lodged by its first write and written wherever its haven last
    # lodged it.
    #
    # :reek:ControlParameter — branching on the event is the listener protocol,
    # not a flag threaded in from a caller who already knew the answer.
    class PersistenceListener
      def call(event, journey, **payload)
        case event
        when :stage_committed   then commit(journey, payload[:stage])
        when :stage_snagged, :stage_waiting then write_boundary(journey)
        when :journey_failed, :journey_abandoned then write_ending(journey)
        end
      end

      private

      # Arrival ends resumability, so the last commit of a run drops the member
      # columns rather than re-capturing ivars that are still populated in
      # memory (ADR-0008). A snag leaves the run where a retry will find it,
      # members and all — a snagged run is one that may yet go on
      # (`snagged? = error? && !failed?`). A declared failure is not: `over?` is
      # `finished? || failed?`, so its member columns have already outlived the
      # only thing they are for, and they hold episode-derived content while they
      # wait. The settle-at-rest notification — a driver stepping a journey that
      # already finished — is not a boundary and writes nothing.
      def commit(journey, stage)
        return if stage == FINISHED

        journey.finished? ? write_ending(journey) : write_boundary(journey)
      end

      def write_boundary(journey) = journey.journey_lodging.write

      def write_ending(journey) = journey.journey_lodging.write_without_members
    end
  end
end
