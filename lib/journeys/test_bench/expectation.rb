# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # What `Scout#continue(expect:)` checks a step against, resolved once
      # from the keyword's shape: a stage name, a nullary predicate,
      # anything answering `===` for the journey, or nothing at all. Each
      # member answers two questions for its own shape only —
      # `assert_askable!` before the step drives, `met?` after — so the scout
      # holds an expectation and never asks what shape it was. The same
      # family-plus-`for` shape as `Archetype` (ADR-0027); no `Kernel`
      # function, since `Scout#continue` is the one caller.
      class Expectation
        def self.for(expected)
          case expected
          in nil then Anything.new
          in Symbol if expected.end_with?("?") then Predicate.new(expected)
          in Symbol then Stage.new(expected)
          else Matcher.new(expected)
          end
        end

        attr_reader :expected

        def initialize(expected = nil) = @expected = expected

        def assert_askable!(_journey); end

        def met?(_journey) = raise NotImplementedError, "#{self.class} must answer met?"

        def description = @expected.inspect

        private

        def journey_class_name(journey) = Journey.class_label(journey.class)

        # `continue` with no `expect:` — the Null Object, so the scout never
        # has to check for nil.
        class Anything < Expectation
          def met?(_journey) = true
        end

        # A stage name: met when the cursor stands on it, not snagged —
        # `Retrace#check_stage!`'s own rule for a stage target.
        class Stage < Expectation
          def assert_askable!(journey)
            if @expected == :finished
              raise ArgumentError, "`:finished` is not a stage; spell the expectation `expect: :finished?`"
            end
            return if journey.journey_known_stage?(@expected)

            raise ArgumentError,
                  "unknown stage #{@expected.inspect} for #{journey_class_name(journey)}; expect: takes " \
                  "a stage name, a nullary predicate like :snagged?, or a matcher answering ==="
          end

          # :reek:FeatureEnvy — reading the journey's own cursor and error state is the job.
          def met?(journey) = journey.cursor == @expected && !journey.error?
        end

        # A nullary predicate such as `:snagged?`, spelled with its `?`.
        # :reek:ManualDispatch — asking whether the journey answers the
        # predicate before sending it is the validation.
        class Predicate < Expectation
          def assert_askable!(journey)
            return if journey.respond_to?(@expected)

            raise ArgumentError, "#{journey_class_name(journey)} does not respond to #{@expected.inspect}"
          end

          def met?(journey) = journey.public_send(@expected)
        end

        # Anything answering `===` for the journey: a lambda, an RSpec
        # matcher. Duck-typed, never an RSpec constant (ADR-0023): a matcher
        # answers `description` and `failure_message`; a plain object answers
        # neither and shows as itself.
        # :reek:ManualDispatch — the duck-typing IS the job.
        class Matcher < Expectation
          def met?(journey) = @expected === journey

          def description
            shown = @expected.respond_to?(:description) ? @expected.description : @expected.inspect
            return shown unless @expected.respond_to?(:failure_message)

            "#{shown} — #{@expected.failure_message}"
          end
        end
      end
    end
  end
end
