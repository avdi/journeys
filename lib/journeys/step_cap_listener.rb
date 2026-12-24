# frozen_string_literal: true

module Journeys
  module Journey
    # You cannot stop an author writing an infinite stage loop; you can stop a
    # test hanging on one (ADR-0019).
    #
    # It counts stage attempts across a whole tree — installed in the ambient
    # scope, it sees children too — and past the cap raises `StepCapExceeded`
    # carrying the tail of the log, which is the loop's own confession. A mail
    # loop that never receives, a wait on a wake that is instantly and
    # perpetually due, an accidental `stage :itself`: all three read the same
    # way from outside, and all three are caught here.
    #
    # `StageError` family, for two reasons: an accidental loop is misuse, and
    # nothing in the snag path may swallow the one error that exists to stop
    # a hang.
    #
    # This is ADR-0011's "stage re-entered past a threshold" check, shipped in the
    # mode ADR-0011 licenses — a strict bundle raising where a raise is the point.
    # The harness installs it; production gets neither the raise nor the warning
    # by default, because a long-lived mail loop is a legitimate shape there. A
    # run stranded for real — parked with no progress for days, not spinning in
    # a tight loop — is a different problem: it calls for a periodic sweep that
    # finds and disposes of stale runs, not an in-process attempt counter that
    # resets every time the process restarts.
    class StepCapListener
      LOG_TAIL = 12
      private_constant :LOG_TAIL

      # The cap is writable so one example can raise or lower it without
      # displacing the listener the harness already installed — a second
      # listener would not replace the first, it would race it.
      attr_accessor :cap

      # `mode:` is every diagnostic's contract (`Journey::Diagnostics`), and it
      # defaults to `:raise` here because stopping the hang is what this listener
      # is for: a host that puts it in a warning posture has asked to be told
      # about the loop rather than rescued from it.
      def initialize(cap: Journey.test_step_cap, mode: :raise)
        @cap = cap
        @mode = mode
        @steps = 0
      end

      # :reek:ControlParameter — a listener is handed every event and answers
      # for one, which is the protocol rather than a branch on a flag.
      def call(event, journey, **)
        return unless event == :stage_started

        @steps += 1
        return if @steps <= @cap

        exceeded(journey)
      end

      private

      # Said once and then stood down: a warning repeated on every further step
      # buries the confession it exists to print.
      def exceeded(journey)
        trouble = StepCapExceeded.new(cap: @cap, journey:,
                                      tail: journey.journey_log.last(LOG_TAIL))
        raise trouble if @mode == :raise
        return if @confessed

        @confessed = true
        confession = Diagnostics::Finding.of(journey, diagnostic: :step_cap, message: trouble.message)
        Diagnostics.report.call(confession)
      end
    end
  end
end
