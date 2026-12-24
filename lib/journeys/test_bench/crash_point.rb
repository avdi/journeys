# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # One armed crash for one drive of the stage a scout is parked on: it
      # dies after that stage's body returns (`after: :body`), or after the
      # first handover under the `after:` name to land through the scout's
      # enactor — the journey's own, or one a child it excursed makes, since
      # a child reaches the same enactor through the scout's outfit.
      #
      # A stage that returns, or throws its outcome (`fail!`, a wait), without
      # reaching the crash halts as `CrashUnfired` before the outcome is
      # applied. A raise from the body is carried past the stage's attempt as
      # `CrashRaised`, so it is never classified into a snag that writes the
      # row; anything that is not a `StandardError` passes through untouched.
      class CrashPoint
        BODY = :body

        def initialize(stage:, after:)
          @stage = stage
          @after = after
          @fired = false
        end

        def description = "crash_in(#{@stage.inspect}, after: #{@after.inspect})"

        def around_stage
          returned = false
          catch(:journey_outcome) do
            yield
            returned = true
          end
          strike if returned && body?
          raise CrashUnfired, unfired_message
        rescue StandardError => raised
          raise CrashRaised, raised
        end

        # A handover reached the world; the crash fires if it is the armed one.
        def strike_if_armed(name)
          return unless name.to_sym == @after

          strike
        end

        private

        def body? = @after == BODY

        def strike
          @fired = true
          raise Crashed.new(stage: @stage, after: @after)
        end

        def unfired_message
          return "#{description} crashed, but the stage rescued the crash and went on" if @fired

          "#{description} never crashed; it fires #{firing_rule}"
        end

        def firing_rule
          return "once the stage's body returns" if body?

          "on the first handover of #{@after.inspect} to land through the scout's enactor, by this " \
            "journey or a child it excursed"
        end
      end
    end
  end
end
