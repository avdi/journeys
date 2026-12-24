# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # Worn by every journey a scout adopts, over the journey's own stage
      # seam: a stage's exit — its body returned normally, its boundary not
      # yet written — is a crossing. The scout's faults strike there first
      # (`fail_at(stage, after: :body)`), then an armed crash point
      # (`crash_in`); both are no-ops unarmed. A body that throws its outcome
      # or raises never reaches its exit.
      #
      # It sits on the adopted journey alone, so an excursed child — which
      # runs its own stages through its own seam — never meets it.
      module StageHook
        attr_writer :stage_faults, :crash_point

        def journey_around_stage(name, &)
          to_the_exit = proc { exiting(name) { super } }
          point = crash_point
          point ? point.around_stage(&to_the_exit) : to_the_exit.call
        end

        private

        attr_reader :crash_point

        # What the body returned is never touched: it may be a stand-in,
        # which would journal being messaged.
        def exiting(name)
          yield
          @stage_faults.strike(name, at: Faults::STAGE_EXIT)
        end
      end
    end
  end
end
