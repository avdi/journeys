# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # The process running a stage died: raised on the bench where a real
      # process would have been killed. A `StageError`, so no `Attempt`
      # classifies it into a snag and writes the row — it escapes the drive
      # with the row still at the boundary before the stage.
      class Crashed < StageError
        attr_reader :stage, :after

        def initialize(stage:, after:)
          @stage = stage
          @after = after
          super("the process running #{stage.inspect} died #{moment}")
        end

        private

        def moment = after == CrashPoint::BODY ? "after its body" : "after enacting #{after.inspect}"
      end

      # The parked stage ended without reaching its crash point. Raised before
      # the stage's outcome is applied, so a crash that never happened writes
      # nothing either; `Scout#crash_in` reports it as the harness's verdict.
      class CrashUnfired < StageError; end

      # Carries an error the parked stage raised past the stage's attempt,
      # which would otherwise classify it into a snag and write the row;
      # `Scout#crash_in` raises the carried error itself.
      class CrashRaised < StageError
        attr_reader :raised

        def initialize(raised)
          @raised = raised
          super(raised.message)
        end
      end

      # A journey that died in `crash_in` is never driven again: it stands for
      # a process that no longer exists, and driving it would write whatever
      # it held in memory.
      class DeadJourney < StageError; end

      # What `crash_in` hands back: the dead in-memory journey, kept for
      # diagnostics, and `resume`, which finds the run from its row the way
      # the next process would. One crash resumes once; asking again hands
      # back the same journey.
      class Crash
        attr_reader :journey

        def initialize(journey:, resumer:)
          @journey = journey
          @resumer = resumer
        end

        def resume = @resume ||= @resumer.call
      end
    end
  end
end
