# frozen_string_literal: true

module Journeys
  module Journey
    # How long to wait before the next attempt (ADR-0015) — the part of a retrying
    # guide that has nothing to do with journeys, and now nothing to do with
    # waiting either.
    #
    # It answers an interval and stops there. Waiting it out belongs to a
    # `wait` at a stage boundary, where the concierge decides how — sleeping
    # inline, booking a `wake_at` on a job backend, or advancing a virtual clock
    # in a spec — which is why there is nothing here to inject.
    class Backoff
      SCHEDULES = {
        none: ->(wait, _attempt) { wait },
        exponential: ->(wait, attempt) { wait * (2**(attempt - 1)) }
      }.freeze

      def initialize(wait: 0, backoff: :none)
        @wait = wait
        @schedule = SCHEDULES.fetch(backoff) {
          raise ArgumentError, "unknown backoff #{backoff.inspect}; known: #{SCHEDULES.keys.inspect}"
        }
      end

      def interval(attempt) = @schedule.call(@wait, attempt)
    end
  end
end
