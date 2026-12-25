# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # The bench's enactor: integrated, every enactment runs, exactly as
      # production does; isolated, only passthrough names run and everything
      # else is journaled intercepted (ADR-0030).
      #
      # The manifest and the passthrough machinery stay `PassthroughEnactor`'s
      # (ADR-0006); what this subclass adds is reading the scout's own state and
      # writing the journal's own record of the crossing, with the filed
      # (manifest) copy of the payload rather than the raw one a stage body
      # might still hold and mutate.
      #
      # :reek:DataClump — (effect, args, kwargs, action) is the enactor
      # protocol's own call, handed on whole.
      class Enactor < PassthroughEnactor
        def initialize(scout:)
          super()
          @scout = scout
        end

        # Armed by `crash_in` for one drive of the parked stage, and struck
        # by every handover made through this enactor: the scout's journey's
        # own, and those of any child it excursed under the scout's outfit.
        attr_writer :crash_point

        def passes_through?(name) = @scout.integrated? || super

        # Mirrors `Provisioner#passthrough`'s own name set into the passthrough
        # names `PassthroughEnactor#passes_through?` reads under an isolated scout.
        def passthrough(*names) = @passthrough.merge(names.map(&:to_sym))

        # A fault before the effect strikes ahead of the manifest, so nothing
        # is filed or run. One after it strikes once the handover is filed and
        # journaled — `have_enacted` must not deny an effect that landed — and
        # escapes the handover before the ledger records the entry, so a
        # retry hands it over again. Each strikes with the handover's Effect,
        # so an instanced fault meets its own handover only. An action that
        # raises is the snag itself: it is journaled as it escapes (`run`),
        # and the after-effect fault and the crash point, which strike only
        # on a normal return, are left unspent.
        def for_effect(effect, args, kwargs, action)
          faults.strike(effect, at: :before_effect)
          ran = passes_through?(effect.name)
          result = super
          journal_enactment(effect, ran ? :ran : :intercepted)
          landed(effect)
          result
        end

        # A transact (ADR-0041) is answered by the scout provisioner's ladder:
        # a provision's answer stands in for the effect, and otherwise the
        # effect runs, as a passthrough or under an integrated scout. Either
        # way it is filed and journaled as a handover, and the faults strike
        # where they strike any handover's.
        def for_transact(effect, args, kwargs, action)
          faults.strike(effect, at: :before_effect)
          answered = @scout.provisioner.for_transact(effect)
          file(effect, args, kwargs)
          result = answered.equal?(UNSET) ? run(effect, args, kwargs, action) : provided_answer(effect, answered)
          journal_transact(effect, answered)
          landed(effect)
          result
        end

        private

        def faults = @scout.faults

        # The handover reached the world: an after-effect fault strikes
        # first, then an armed crash point.
        def landed(effect)
          faults.strike(effect, at: :after_effect)
          @crash_point&.strike_if_armed(effect.name)
        end

        # A passed-through action that raises still fell through to the world,
        # so its crossing is journaled on the way out, naming the class that
        # escaped and never its message, which may carry the payload.
        def run(effect, args, kwargs, action)
          super
        rescue StandardError => escaped
          journal_enactment(effect, :ran, escaped: escaped.class)
          raise
        end

        # A provided answer names the provision it read, so the bench can
        # account for it as read.
        # :reek:FeatureEnvy — the answer's own rung and provision are what is journaled.
        def journal_transact(effect, answered, **extra)
          return journal_enactment(effect, :ran) if answered.equal?(UNSET)

          journal_enactment(effect, answered.rung, provision: answered.provision, source: answered.source, **extra)
        end

        # A provision that raises stood in for an effect that raised: it was
        # read, so its crossing is journaled on the way out, as `run` does.
        def provided_answer(effect, answered)
          answered.value
        rescue StandardError => escaped
          journal_transact(effect, answered, escaped: escaped.class)
          raise
        end

        def journal_enactment(effect, rung, **extra)
          filed = manifest.last
          @scout.journal.record(kind: :enactment, key: effect, rung:,
                                payload: { args: filed.args, kwargs: filed.kwargs, **extra })
        end
      end
    end
  end
end
