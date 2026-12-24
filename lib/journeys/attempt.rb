# frozen_string_literal: true

module Journeys
  module Journey
    # One stage's crossing (ADR-0025), the `Handover` of the traversal side: a
    # sequence of steps over a single stage name — resolve the name to a
    # callable, run it under the callback seam, read what it came to, and apply
    # that to the registers.
    #
    # It is one object because those steps are one transaction. The outcome
    # decides everything downstream together: whether the claimed mail settles or
    # returns to the queue, whether the cursor advances or holds, whether a
    # nominated successor commits or is dropped, and which event the audience
    # hears. Splitting them is how a run ends up half-moved.
    class Attempt
      def initialize(journey:, stage:)
        @journey = journey
        @stage = stage
      end

      def make
        journey = @journey
        body = resolve
        journey.journey_notify(:stage_started, stage: @stage)
        apply(journey.journey_attempting { run(body) })
      end

      private

      # The single polymorphic chokepoint for turning a stage name into a
      # callable (ADR-0012).
      def resolve
        journey = @journey
        sym = @stage.to_sym
        raise StageError, "unknown stage #{@stage.inspect} for #{journey.journey_class_label}" unless
          journey.journey_known_stage?(sym)

        body(sym)
      end

      # A stage whose whole body is one handover declares itself as one
      # (`stage enact def abandon_runs!`), and what it runs is the **mediated**
      # method the declaration generated under that same name — never the raw
      # bang the author wrote, which would re-introduce the very bypass the
      # convention exists to make visible (ADR-0006).
      # :reek:ManualDispatch — a missing mediated method is the diagnosis to give.
      # :reek:FeatureEnvy — the callable is the journey's; naming it is the job.
      def body(sym)
        journey = @journey
        return journey.method(sym) if journey.respond_to?(sym, true)

        raise StageError,
              "stage #{sym.inspect} for #{journey.journey_class_label} has no #{sym} to run — a stage " \
              "declared over a raw `#{sym}!` needs an `enact` or `excursion` declaration"
      end

      def run(body)
        journey = @journey
        catch(:journey_outcome) do
          journey.journey_around_stage(@stage) { body.call }
          Outcome.completed
        rescue StandardError => caught
          classify(caught)
        end
      end

      # A child that declared failure records the child's *own* reason (ADR-0014),
      # so an unhandled `ChildFailed` leaves the error register `fail!`'s throw
      # used to leave. Anything else is retryable unless the class said otherwise
      # (ADR-0003) — the framework still never infers terminality, `fail_on` is
      # the declaration and this is only where it is consulted.
      #
      # What a declared terminal records is the *reason* the declaration named,
      # not the object that carried the run to it. The two part company at the
      # boundary: the reason is a value a reader can match, while the raised
      # object is detail its own raise site is free to reword. `traverse!` loses
      # nothing by it — a non-exception register raises `JourneyError`, which
      # carries the reason as its `value`.
      # :reek:FeatureEnvy — classifying an error is inherently about the error.
      def classify(caught)
        return Outcome.failed(child_reason(caught)) if caught.is_a?(ChildFailed)

        declared = @journey.journey_declarations.terminal_errors.reason_for(caught)
        declared ? Outcome.failed(declared) : Outcome.errored(caught)
      end

      # A child restored failed with an empty error register carries no
      # reason. The owner fails as a bare `fail!` would, rather than recording
      # a reasonless failure. Raising here would escape `traverse!` from inside
      # the rescue this runs in.
      # :reek:NilCheck — nil is the one reason the register cannot carry.
      def child_reason(failure)
        reason = failure.reason
        return true if reason.nil?

        reason
      end

      # A stage that calls `abandon!` on itself ends the run before this ever
      # runs — register written, children dismissed, postbox closed, the
      # abandonment already persisted (ADR-0003). Applying the stage's own
      # outcome on top of that would overwrite the ending with whatever the
      # stage happened to return: completing a finished stage, advancing the
      # cursor, possibly arriving. Once `journey_over?` is true here, it was
      # made true from inside the very body this outcome came from, and
      # nothing that body did afterwards gets to revive the run.
      #
      # `abandon!` is the only outcome verb that ends a run this way — a
      # direct register write and boundary save — rather than throwing into
      # `run`'s `catch(:journey_outcome)` the way `fail!`/`error!`/`wait` do.
      # A future verb that can likewise end a run from inside a stage without
      # throwing would need the same guard here, not a `journey_guard_disposability`
      # raise: this call is the one already in flight when the journey ended.
      def apply(outcome)
        journey = @journey
        return if journey.journey_over?

        journey.journey_record_outcome(outcome)
        committed = outcome.completed?
        journey.journey_postbox.settle(committed:)
        return commit if committed
        return record_wait(outcome) if outcome.waiting?

        record_trouble(outcome)
      end

      # A park where nothing went wrong: the cursor holds and the provisional
      # next is dropped exactly as a snag drops it, but no child is dismissed —
      # a waiting journey's children are waiting too — and the event says so.
      def record_wait(outcome)
        hold
        @journey.journey_notify(outcome.event, stage: @stage, wait: outcome.wait)
      end

      # A snag and a declared failure part company in what they announce and in
      # nothing else: both leave the cursor where it stood and drop the
      # provisional next, because a parked run and an ended one are equally not
      # somewhere else.
      def record_trouble(outcome)
        journey = @journey
        hold
        journey.journey_discharge_mail if outcome.failed?
        journey.journey_notify(outcome.event, stage: @stage, error: outcome.error)
      end

      # :reek:FeatureEnvy — the two registers it drops are the journey's.
      def hold
        journey = @journey
        journey.journey_succession.discard_provisional
        journey.journey_position.discard_provisional
      end

      def commit
        journey = @journey
        stage = @stage
        journey.journey_succession.commit
        arrived = journey.journey_position.commit(stage) == FINISHED
        journey.journey_notify(:stage_committed, stage:)
        return unless arrived

        arrive
      end

      # Nothing below a journey can be in flight once the journey itself is over,
      # and a register that outlives its own run is the leak ADR-0018 warned about
      # wearing a different hat. Its handle closes with it, and whatever was
      # still held for it is unclaimed — announced, never dropped (ADR-0019).
      # :reek:FeatureEnvy — arriving is entirely about the journey that arrived.
      def arrive
        journey = @journey
        journey.journey_discharge_mail
        journey.journey_notify(:journey_finished)
        # After the boundary write, deliberately: the promise is broken either
        # way, and a raise that left the row short of `:finished` would have a
        # retry re-run `arrive` and break it again forever.
        journey.journey_declarations.assert_promises_kept(journey.journey_enacted)
      end
    end
  end
end
