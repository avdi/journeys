# frozen_string_literal: true

module Journeys
  module Journey
    # The first guide (ADR-0015): drive a child, and if it *fails*, make a new one and
    # drive that, up to a declared number of further attempts.
    #
    # It **re-creates rather than re-drives** because journeys are disposable
    # (ADR-0001) — a failed journey is over, and the disposability guard refuses to
    # step it again. That is the whole reason a guide is built from a maker
    # instead of a built child.
    #
    # Only a *declared failure* is retried. A snag is already retryable by
    # whoever is stepping the run, and absorbing it here would take that decision
    # away from the scheduler that owns it.
    #
    # This journey could not have been written before ADR-0014: a failed child used to
    # throw past every rescue in the driving stage's body, so there was no way to
    # notice one and go again.
    class RetriesGuide
      include Journey

      # The degenerate form — `retries: 3` — means three further attempts and
      # defaults for the rest. The project's conversion-function pattern: the
      # richer spelling is the Hash the constructor already takes, so
      # `retries: { times: 3, wait: 300, backoff: :exponential }` needs nothing
      # new to work.
      def self.journey_guide_options(value) = value.is_a?(Hash) ? value : { times: value }

      # What this guide rides, so an owner gets back the child it named rather
      # than the machinery it asked to wrap around it.
      attr_reader :journey_guided

      def initialize(make_child, times:, **backoff)
        @make_child = make_child
        @times = times
        @schedule = Backoff.new(**backoff)
        @attempts = 0
      end

      # The child is recorded before it is driven, not after: an owner asking
      # what it rode wants an answer on the failing path too, and that is the
      # path where the drive never returns.
      stage def attempt
        @attempts += 1
        @journey_guided = @make_child.call
        excurse(@journey_guided)
        nil
      rescue ChildFailed
        raise if @attempts > @times

        journey_notify(:child_retried, attempt: @attempts, child: @journey_guided)
        stage :pause
        nil
      end

      # Waiting is two stages where it used to be one line, and the line was a
      # `Kernel.sleep` inside a running stage (ADR-0020). Parked at a boundary the
      # interval is the concierge's to spend: inline it genuinely waits, a job
      # outfit books it and frees the worker, a spec advances a clock.
      #
      # `Wake.after` anchors at its own first park (ADR-0020), so each attempt's
      # backoff measures from that attempt — which is what makes an exponential
      # ladder mean what it says rather than sliding forever.
      diversion def pause
        wait for: @schedule.interval(@attempts)
        stage :attempt
        nil
      end
    end
  end
end
