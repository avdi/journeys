# frozen_string_literal: true

module Journeys
  # Runs the journey in the caller's own thread, which is what makes a failure
  # the caller's to see: whatever the traversal raises reaches the caller
  # unchanged, so this strategy has no way to refuse quietly. A revocation's
  # cascade is read through `PersistedRun#hand_over_to_launch_strategy`, which leaves one
  # this strategy stopped short pending for the retention sweep instead of
  # raising.
  class InlineLaunchStrategy
    def call(journey) = journey.traverse!

    # Nothing is queued, so a run this strategy left snagged has no retry coming.
    def queues? = false
  end
end
