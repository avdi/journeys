# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # Where `Scout#crash_in` lands: the scout's durable journey, parked on
      # `stage`. Vets that a crash there can mean something, drives the stage
      # to its crash point, and leaves the journey dead — whether or not the
      # crash point was reached, since a halted stage's in-memory work never
      # reached the row either.
      class CrashSite
        def initialize(scout:, stage:, after:, resumer:)
          @scout = scout
          @journey = scout.journey
          @stage = stage.to_sym
          @after = after
          @resumer = resumer
        end

        def crash
          assert_crashable!
          after = @after&.to_sym
          @journey.extend(CrashHook)
          killing_the_journey do
            drive_to_crash(CrashPoint.new(stage: @stage, after:)) if after
          end
          @scout.journal.record(kind: :crash, key: @stage, payload: { after: })
          Crash.new(journey: @journey, resumer: @resumer)
        end

        private

        # Each refusal is an example set up so no crash could mean anything:
        # no such stage, no row to resume from, a process already dead or
        # done, or a scout not parked where the crash is meant to land.
        def assert_crashable!
          assert_crash_point!
          assert_known_stage!
          assert_lodged!
          assert_alive!
          assert_in_flight!
          assert_parked!
        end

        def assert_crash_point!
          return if @after in nil | Symbol | String

          raise ArgumentError, "crash_in(after:) takes nil, :body, or an enactment name; " \
                               "got #{@after.inspect}"
        end

        def assert_known_stage!
          return if @journey.journey_known_stage?(@stage)

          raise ArgumentError, "unknown stage #{@stage.inspect} for #{label}; it declares " \
                               "#{@journey.itinerary.map(&:to_sym).inspect}"
        end

        def assert_lodged!
          return if @journey.id

          raise ArgumentError, "crash_in needs a run its haven has written; #{label} has reached no " \
                               "boundary, so there is no row to resume from"
        end

        def assert_alive!
          return unless @journey.try(:crash_dead?)

          raise ArgumentError, "crash_in needs a live journey; this #{label} already died in crash_in — " \
                               "crash the journey its crash's `resume` hands back"
        end

        def assert_in_flight!
          return unless @journey.journey_over?

          raise ArgumentError, "crash_in needs a run in flight; the journey is #{standing}"
        end

        def assert_parked!
          return if @journey.cursor == @stage

          stage = @stage.inspect
          raise ArgumentError, "crash_in(#{stage}) needs the scout parked on #{stage}, but the journey is " \
                               "#{standing}; park with retrace(to: #{stage}) — walk(#{stage}) runs the stage"
        end

        def killing_the_journey
          yield
        ensure
          @journey.crash_dead!
        end

        # The journey's own `continue`, not the scout's: arriving at a retrace
        # target is no concern of a drive that ends in a crash.
        def drive_to_crash(point)
          arm(point)
          @journey.continue
        rescue Crashed
          nil
        rescue CrashRaised => carrier
          raise carrier.raised
        rescue CrashUnfired => unfired
          raise ExpectationFailed.new(unfired.message, expected: point.description, stage: @journey.cursor,
                                                       outcome: @scout.outcome, journal: @scout.journal)
        ensure
          arm(nil)
        end

        # The stage's exit is the journey's own; a handover may be a child's,
        # and every handover lands through the scout's enactor.
        def arm(point)
          @journey.crash_point = point
          @scout.enactor.crash_point = point
        end

        def label = @journey.journey_class_label

        def standing = @scout.standing
      end
    end
  end
end
