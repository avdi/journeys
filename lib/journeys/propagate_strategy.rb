# frozen_string_literal: true

module Journeys
  module Journey
    # `on_error: :propagate` — the default, and exactly the rule terminality had
    # before there were strategies at all (ADR-0014).
    #
    # A snagging child is parked and retryable, so its own error travels on and
    # the owner snags. A child that *declared* failure is over, so it raises
    # `ChildFailed` — terminal in the classifier — and the owner fails carrying
    # the child's own reason rather than inventing one.
    module PropagateStrategy
      def self.call(subject)
        trouble = subject.propagation
        reason = trouble.reason
        raise ChildFailed.new(child: trouble.child, reason:) if trouble.failed?

        raise reason
      end
    end
  end
end
