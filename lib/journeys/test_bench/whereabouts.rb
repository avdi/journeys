# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # Where a scout's journey rests: its outcome, and that outcome as a
      # failure message words it.
      class Whereabouts
        def initialize(journey) = @journey = journey

        # The one place every `failed?`/`waiting?`/`snagged?`/`finished?` read
        # lives, for `Retrace`'s contract and `continue`'s expectation alike.
        def outcome
          return :failed if @journey.failed?
          return :waiting if @journey.waiting?
          return :snagged if @journey.snagged?
          return :finished if @journey.finished?

          :running
        end

        def to_s
          cursor = @journey.cursor.inspect
          case outcome
          when :failed then "failed"
          when :waiting then "waiting on #{@journey.waiting_on}"
          when :snagged then "snagged at #{cursor}"
          when :finished then "finished"
          else "at #{cursor}"
          end
        end
      end
    end
  end
end
