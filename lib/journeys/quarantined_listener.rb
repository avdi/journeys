# frozen_string_literal: true

require "timeout"

module Journeys
  module Journey
    # What a quarantined failure repeats *as*, and so the key a
    # `RepeatThrottle` tallies it under: the listener, the funnel it is
    # reported through, and the class it raised. Two listeners built at
    # the same source line — a lambda rebuilt per request, a spec's own
    # `let` — are two different offenders (`Struct`'s equality is by these
    # three references, never by `Journey.listener_reference`, so it can tell
    # them apart even when their names would collide); the same listener
    # watched twice over, once through the standard funnel and once through a
    # diagnostic's own, is two different offenders too, since that is two
    # different reports reaching two different places. The error *class* is
    # as fine-grained as this gets — two distinct bugs in the same listener
    # that happen to raise the same class repeat as one offender, and only
    # the first of the two is ever seen in full; the other survives only as a
    # number in a later summary.
    Occurrence = Struct.new(:listener, :funnel, :error_class) do
      def residual_warning(count)
        "quarantined listener #{safe_listener_reference} raised #{Journey.class_label(error_class)} " \
          "#{count} more time(s) before the process exited"
      end

      private

      # A listener that could not name itself while it was live is no more
      # nameable during a best-effort flush at exit; falling back to the bare
      # class is the same precedent `reference_for` sets for a journey that
      # cannot name itself, applied here to the listener instead.
      def safe_listener_reference
        Journey.listener_reference(listener)
      rescue Quarantinable
        Journey.class_label(listener.class)
      end
    end

    # Keeps a misbehaving listener from interrupting the work it is watching
    # (ADR-0011).
    #
    # Every observer an `Audience` notifies goes through one of these, so an
    # observer's defect never takes down the observed work and "the listener
    # broke" never reads as "the business snagged". A failure goes to the
    # report instead of into the flow, and the run carries on to the next
    # listener.
    #
    # A host wraps listeners itself for the one thing isolation alone cannot
    # answer: `within:`, a wall-clock cap for a listener that hangs rather than
    # raises. The report's read of the run's identity has its own cap of the
    # same length, so a listener and an identity that both hang can take up to
    # twice `within:`.
    #
    # Quarantine is a *strategy*, and this is the cheap one: rescue, report,
    # carry on. A stricter strategy — its own fiber, thread, or ractor — is a
    # different implementation of this same one-method seam, not a different
    # place in the machinery.
    class QuarantinedListener
      # Where a quarantined listener's failure goes when nothing has installed
      # a funnel, injectable because the framework has no facade to reach for
      # (ADR-0023). A host seeds its own — this engine counts the failure and
      # hands it to error reporting — and the default says it on stderr, by
      # name: a message may quote what the listener was handed.
      #
      # Every named context value a quarantine passes is a name (`listener:`
      # is a `Journey.listener_reference`), which is what makes interpolating
      # one here safe. `suppressed:` is the one exception — a plain count
      # `RepeatThrottle` hands to a report standing in for the repeats
      # since the last one (nil for a first failure), safe to interpolate for
      # the ordinary reason numbers are.
      #
      # Which funnel is installed is a boot decision and reads no per-request
      # override, deliberately: what a request or an example wants to vary is
      # the telemetry and the reporter *inside* the funnel, and both of those
      # are re-resolved on every failure.
      DEFAULT_REPORT = lambda {|error, event: nil, listener: nil, suppressed: nil, **|
        repeats = " (plus #{suppressed} suppressed repeat(s) of the same failure)" if suppressed
        Kernel.warn("quarantined listener #{listener} raised on #{event.inspect}: " \
                    "#{Journey.trouble_reference(error)}#{repeats}")
      }

      # A listener broken on every event costs the log one summary per
      # hundred repeats rather than one line per event.
      RELEASE_CADENCE = RepeatThrottle.every(100)

      def self.report = @report ||= DEFAULT_REPORT

      # The throttle deciding how often a repeat of the same (listener, error
      # class) is worth reporting again: process-wide by default, since that
      # is where an unwrapped ambient listener lives too — a fresh
      # `QuarantinedListener` wraps the same underlying listener on every
      # notification (`Audience#observers`), so per-instance state here would
      # never accumulate a tally at all.
      def self.throttle = @throttle ||= RepeatThrottle.new(release_when: RELEASE_CADENCE).flush_at_exit

      class << self
        attr_writer :report, :throttle
      end

      def self.wrap(listeners, within: nil, report: nil, throttle: nil)
        Array(listeners).map {|listener| new(listener, within:, report:, throttle:) }
      end

      # A funnel given here is this wrapper's for life; left out, the installed
      # one is read per failure, so a host that wraps at boot still reports
      # through the funnel it installs afterwards — which is the one that
      # scrubs. A throttle given here is this wrapper's for life too, for the
      # same reason tests give one: everything else shares the class-wide
      # tally on purpose.
      def initialize(listener, report: nil, within: nil, throttle: nil)
        @listener = listener
        @report   = report
        @within   = within
        @throttle = throttle
      end

      def call(event, journey, **payload)
        capped { @listener.call(event, journey, **payload) }
      rescue Quarantinable => caught
        report(caught, event:, journey:, stage: payload[:stage])
        nil
      end

      private

      # Everything here runs inside the rescue above, so a raise from a
      # reference, from a listener naming itself, or from the host's own
      # reporter would escape as the interruption this class exists to prevent.
      # The report is given up on instead, in two passes, because a quarantine
      # that reports nothing is the silent swallow it was built to refuse.
      #
      # The throttle decides whether this occurrence is told at all: the
      # first one always is, and a repeat only as often as the throttle's
      # cadence releases one. The occurrences that do get reported go through the same
      # funnel with the same identifying context — listener, event, stage,
      # journey — so a host's telemetry and error reporting see exactly what
      # they always have, just not on every single occurrence; a repeat's
      # report additionally carries `suppressed:`, the count skipped before
      # it, so what a host chose not to be told about is still on the record.
      #
      # The stage is the event's, never the cursor: they differ after a commit.
      def report(caught, event:, journey:, stage:)
        throttle.report(Occurrence.new(@listener, funnel, caught.class)) do |suppressed|
          funnel.call(caught, listener: Journey.listener_reference(@listener), event:,
                              stage: stage&.to_s, journey: reference_for(journey),
                              **(suppressed&.positive? ? { suppressed: } : {}))
        end
      rescue Quarantinable
        bare_report(caught, event)
      end

      def funnel = @report || QuarantinedListener.report

      def throttle = @throttle || QuarantinedListener.throttle

      # Second pass, carrying only what the first could not have choked on.
      def bare_report(caught, event)
        funnel.call(caught, event:)
      rescue Quarantinable
        nil
      end

      # A journey names itself (ADR-0011), through the reader that bounds what a
      # host's override may answer — the report reaches a third party the same
      # way the count does. The host's `journey_identity` runs under a cap of
      # its own, `within:` again, so a method that hangs cannot pin the worker
      # by way of the report; a stuck listener plus a stuck identity can take up
      # to twice `within:`. When that read fails or runs out of time the report
      # names the class only, dropping the row id, because the fallback runs no
      # host code.
      def reference_for(journey)
        capped { Journey.reference_of(journey) }
      rescue Quarantinable
        journey ? { journey: Journey.class_label(journey.class) } : {}
      end

      def capped(&)
        return yield unless @within

        Timeout.timeout(@within, &)
      end
    end
  end
end
