# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # Worn by a journey `crash_in` touches, over its drives: a dead journey
      # refuses every drive and `abandon!`, both of which ask
      # `journey_guard_disposability` first, and every `post`. The crash point itself is
      # struck by the `StageHook` at the stage's exit and by the scout's
      # `Enactor` at a handover.
      module CrashHook
        def crash_dead! = @crash_dead = true
        def crash_dead? = !!@crash_dead

        def journey_guard_disposability
          refuse_if_dead!
          super
        end

        # Mail addressed to a dead journey would be delivered to a process
        # that no longer exists, so `Scout#post` asks first as well.
        def refuse_if_dead!
          return unless @crash_dead

          raise DeadJourney, "this #{journey_class_label} died in crash_in; " \
                             "drive the journey its crash's `resume` hands back"
        end
      end
    end
  end
end
