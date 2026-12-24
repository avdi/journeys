# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # How the bench's standing `Provisions` keep what an entry answered,
      # by the kind of entry. Each memo answers `answer_for(key, scout)`,
      # yielding the journey an answer is computed from when it keeps none
      # for that ask yet, and `forget(name)` once the name is provided anew.
      # An ask is kept by the asked address's parts, so a bare ask and an
      # instanced one are kept apart. A minted ask is a new question
      # (ADR-0038), so no memo keeps its answer.
      module ProvisionMemos
        # One answer per asked address for every scout: a value, or a block
        # that takes no journey, which is handed none.
        class Shared
          def initialize = @answers = {}

          def answer_for(key, _scout)
            return yield(nil) if Address.minted?(key)

            asked = Address.parts(key)
            @answers.fetch(asked) { @answers[asked] = yield(nil) }
          end

          def forget(name) = @answers.delete_if {|(answered, _instance), _value| answered == name }
        end

        # One answer per asked address and scout, kept while that scout drives
        # the journey it was computed from: a block that takes the journey,
        # handed the scout's, or the bench's own while the scout has none.
        class PerScout
          Kept = Data.define(:journey, :value)
          private_constant :Kept

          def initialize(bench_journey)
            @bench_journey = bench_journey
            @answers = {}.compare_by_identity
          end

          def answer_for(key, scout, &)
            return yield(answering_journey(scout)) if Address.minted?(key)

            kept_answer(key, scout, &)
          end

          def forget(name)
            @answers.each_value do |answers|
              answers.delete_if {|(answered, _instance), _kept| answered == name }
            end
          end

          private

          def answering_journey(scout) = scout.journey || @bench_journey.call

          def kept_answer(key, scout)
            journey = scout.journey
            answers = (@answers[scout] ||= {})
            asked = Address.parts(key)
            kept = answers[asked]
            return kept.value if kept && kept.journey.equal?(journey)

            value = yield(answering_journey(scout))
            answers[asked] = Kept.new(journey:, value:)
            value
          end
        end
      end
    end
  end
end
