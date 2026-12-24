# frozen_string_literal: true

module Journeys
  module Journey
    # What became of the last stage attempted, and therefore how the journey
    # stands (ADR-0025): nothing to report, a snag it can be retried past, a loss
    # somebody declared irrevocable, or a wait for something that has not
    # happened yet.
    #
    # The closed set is the whole point. It was two ivars that could disagree —
    # a `failed` flag true with no error, an error present but the flag stale —
    # and a rule spread over four predicates: a failure carries an error, a
    # snag is an error nobody declared terminal, and completing clears both.
    # One value cannot hold a contradiction, and each verb below names the
    # transition that produced it, so a reader never has to infer which one a
    # pair of assignments meant.
    #
    # **Waiting is a member of the set rather than an error wearing a coat**
    # (ADR-0020). Parking on a wait with an error would make `traverse!` raise
    # where nothing is faulty — `excurse` drives every child strictly — and
    # would map a patient wait to `journey.errored` for anyone watching. The
    # error register's own contract is "an Exception *or* any interpretable
    # error-ish value" (ADR-0003), and a wait is not error-ish: it is a journey
    # in perfect health that arrived somewhere early.
    #
    # A stage body's throw carries one of these, so `fail!`/`error!`, a raised
    # error the classifier read as terminal, and an unfulfilled `wait` all
    # arrive as the same shape and are applied through one path.
    class Outcome
      def self.completed = new

      def self.errored(value) = new(error: value)

      def self.failed(reason) = new(error: reason, failed: true)

      # Parked, and nothing is wrong. Carries the `Wait` describing what would
      # let the journey continue.
      def self.waiting(wait) = new(wait:)

      # Both restore paths — a snapshot and an ActiveRecord `find` — carry the
      # error and the terminality flag and nothing else, so the outcome is
      # derived from the pair rather than assigned as two fields.
      def self.restore(error:, failed:, wait: nil) = new(error:, failed:, wait:)

      attr_reader :error, :wait

      # :reek:BooleanParameter — the constructor is the private shape behind the
      # named verbs above, which is where callers say what they mean.
      def initialize(error: nil, failed: false, wait: nil)
        @error = error
        @failed = failed
        @wait = wait
        freeze
      end

      # :reek:NilCheck — the error register's emptiness is what "nothing to
      # report" means; a journey may legitimately fail with `false`.
      def error? = !@error.nil?

      def failed? = @failed == true

      # :reek:NilCheck — a wait's presence *is* the waiting state.
      def waiting? = !@wait.nil?

      def completed? = !error? && !waiting?

      # Parked rather than ended: something went wrong that nobody declared
      # terminal, so stepping the journey again is a retry. Deliberately false
      # for a wait — snagged and on wait are siblings, both meaning
      # parked, neither meaning the other (ADR-0020).
      def snagged? = error? && !failed?

      # Nothing to do right now, for any of the three reasons there are. A
      # failure carries its reason in the error register, so `failed?` already
      # implies `error?`; naming it keeps the predicate definitional. A
      # reasonless failure once read as completed: the attempt committed the
      # stage, moved the cursor past it, and the inline conveyance re-attempted
      # the next stage forever. `fail!`, `abandon!` and a reasonless child's
      # failure now never record one.
      def halted? = error? || failed? || waiting?

      # What this outcome announces itself as. A commit has its own event
      # because it also has to say whether the journey arrived; a wait has
      # its own because a wait is not a warning.
      def event
        return :stage_waiting if waiting?

        failed? ? :journey_failed : :stage_snagged
      end
    end
  end
end
