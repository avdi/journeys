# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # A scout's companions source (ADR-0037), nearest first: the example's
      # `accompany`, a travelog body's, then the registry layers a group's
      # `accompany` and the application's standing companions fill. Every
      # answer is journaled as a `:companion` crossing naming its rung.
      #
      # Unanswered, an integrated scout lets the declared default run, and the
      # journey keeps what it built. An isolated scout lets it run only while
      # the default of a need it passes through is the reader (ADR-0030), and
      # for that read only, so a later read outside that default raises as any
      # other would. Otherwise `UnmetCompanion` names the fix. Each
      # fall-through is journaled at rung `:default` and never remembered here.
      #
      # One answer per key per scout, so the fake a spec reads is the one the
      # journey travels with, and a second scout gets fakes of its own.
      class Companions
        # A scout's companion registry chain, read as the farthest layer.
        class RegistryLayer
          def initialize(scout) = @scout = scout

          def answers?(key) = registry.answers?(key)

          def [](key) = present(key, registry.resolve(key, @scout))

          private

          def registry = @scout.companion_registry

          # :reek:NilCheck — nil is the absent answer the bench refuses.
          def present(key, value)
            return value unless value.nil?

            raise UnmetCompanion, "companion #{key.inspect} answered nil; #{Accompaniment::ABSENT}"
          end
        end

        # The rung an `accompany` answers at, by the scope that wrote it.
        RUNG_BY_SOURCE = { example: :accompanied, travelog: :travelog }.freeze
        FALL_THROUGH = :default

        def initialize(scout:)
          @scout = scout
          @journal = scout.journal
          @layers = { accompanied: Accompaniments.new, travelog: Accompaniments.new,
                      registry: RegistryLayer.new(scout) }
          @resolved = {}
        end

        def accompany(accompaniment, source:)
          key = accompaniment.key
          refuse_resolved(key)
          @layers.fetch(RUNG_BY_SOURCE.fetch(source)).add(accompaniment)
          @journal.record(kind: :accompany, key:, payload: { source: })
        end

        # The companions protocol a journey asks with itself as the reader.
        def companion_for(name, journey:)
          key = name.to_sym
          @resolved.fetch(key) { answer(key, journey) }
        end

        # A declared companion behind its surface (ADR-0044): the journey
        # reads the guard, and the spec's own handle on the fake is the
        # fake itself.
        def guard_companion(key, companion, surface)
          CompanionGuard.new(name: key, target: companion, surface:)
        end

        private

        def answer(key, journey)
          rung, layer = @layers.find {|_rung, candidate| candidate.answers?(key) }
          if layer
            remember(key, layer[key], rung:)
          elsif @scout.integrated?
            fall_through(key, UNSET)
          elsif passed_through_default_reading?(journey)
            fall_through(key, UNSET_THIS_READ)
          else
            raise UnmetCompanion, unanswered_message(key, journey)
          end
        end

        def remember(key, value, rung:)
          @journal.record(kind: :companion, key:, rung:)
          @resolved[key] = value
        end

        def fall_through(key, unanswered)
          @journal.record(kind: :companion, key:, rung: FALL_THROUGH)
          unanswered
        end

        # The reader is whichever journey asks, an excursed child included,
        # and the need is matched by name alone, as the provisioner matches a
        # passed-through need: a child's need of the same name passes through
        # too, so its default reaches its companions as well. Asked only of an
        # isolated scout, so the provisioner's set is the whole answer; the
        # enactor's own `passes_through?` would also say yes to everything on
        # an integrated one.
        # :reek:NilCheck — no need's default is running.
        def passed_through_default_reading?(journey)
          need = journey.journey_answering_need
          !need.nil? && @scout.provisioner.passes_through?(need)
        end

        def refuse_resolved(key)
          return unless @resolved.key?(key)

          raise ArgumentError,
                "#{key.inspect} was already resolved on this scout; an accompany now would never be read"
        end

        # :reek:FeatureEnvy — composing the message from the key is the job.
        def unanswered_message(key, journey)
          name = key.inspect
          "companion #{name} for #{Journey.class_label(journey.class)}: nothing on this isolated scout " \
            "answers it; register bench.companion(#{name}) { … } in JourneyTestBenchSupport.configure, " \
            "or accompany(#{name}) { … }"
        end
      end
    end
  end
end
