# frozen_string_literal: true

module Journeys
  module Journey
    # The companions one in-memory journey has resolved (ADR-0037), and the
    # rule their defaults answer to.
    #
    # The ladder is the outfit's answer, then the declared block, then
    # `UnmetCompanion`. Each companion resolves on its first read and stays
    # resolved for the life of this object, which lives as long as the
    # in-memory journey: a restored journey starts with an empty shelf and
    # resolves its companions again. The one exception is a default the
    # outfit allowed for a single read (`UNSET_THIS_READ`), which is handed
    # back and not kept. Nothing here is journaled or captured,
    # because a companion is not an ask.
    #
    # A companion's default may read the journey's identity and input and
    # other companions, never a need, so a chain of needs cannot form through
    # one. The shelf knows which defaults are running, which is what lets the
    # journey refuse a need asked from inside one.
    #
    # What it is handed: `declared`, the class's companion declarations;
    # `answer`, a callable returning the outfit's answer for a name at the
    # moment of a read; `evaluate`, a callable running a default block in the
    # journey's context; `label`, the class as messages name it; and `guard`,
    # a callable that hands back a companion behind its declared surface
    # (ADR-0044). A companion whose surface is open is never handed to it.
    # :reek:TooManyInstanceVariables — the shelf is handed its collaborators whole.
    class CompanionShelf
      # `nil` from the outfit means unanswered, as it does for a need: a plain
      # Hash answers `nil` for every name it was never given.
      # :reek:NilCheck
      def self.unanswered?(answer) = answer.nil? || answer.equal?(UNSET) || answer.equal?(UNSET_THIS_READ)

      UNGUARDED = ->(_key, companion, _surface) { companion }

      def initialize(declared:, answer:, evaluate:, label:, guard: UNGUARDED)
        @guard = guard
        @declared = declared
        @answer = answer
        @evaluate = evaluate
        @label = label
        @resolved = {}
        @defaults_running = []
      end

      # An answer of `UNSET_THIS_READ` hands back the default's value without
      # keeping it, so the next read asks the outfit again.
      def fetch(key) = guarded(key, held(key))

      # Whether the companion resolved to something, asked of the companion
      # itself and never of its guard.
      # :reek:NilCheck — nil is how an optional companion nothing answered reads.
      def present?(key) = !held(key).nil?

      def refuse_need(need_key)
        return if @defaults_running.empty?

        raise StageError,
              "companion #{@defaults_running.last.inspect}'s default asked need " \
              "#{need_key.inspect}; a companion's default may read the journey's " \
              "identity and input, never a need (ADR-0037)"
      end

      # Names what has resolved and never the companions themselves, so a
      # journey's inspection prints no collaborator's state.
      def inspect = "#<#{self.class.name} #{@label} resolved=#{@resolved.keys.inspect}>"

      private

      def held(key)
        return @resolved[key] if @resolved.key?(key)

        answer = @answer.call(key)
        value = resolve(key, answer)
        @resolved[key] = value unless answer.equal?(UNSET_THIS_READ)
        value
      end

      # :reek:NilCheck — a required companion that resolved to nil is refused.
      def resolve(key, answer)
        entry = declaration(key)
        value = self.class.unanswered?(answer) ? default(key, entry) : answer
        refuse_nil(key) if value.nil? && !entry.optional
        value
      end

      # :reek:FeatureEnvy :reek:NilCheck — an optional companion nothing answered is nil, and a
      # declaration made without a surface (a shelf built by hand) has none.
      def guarded(key, value)
        surface = @declared.fetch(key).surface
        return value if value.nil? || surface.nil? || surface.open?

        @guard.call(key, value, surface)
      end

      def declaration(key)
        @declared.fetch(key) { raise StageError, "#{@label} declares no companion #{key.inspect}" }
      end

      def default(key, entry)
        case entry
        in { block: Proc => block } then run_default(key, block)
        in { optional: true }       then nil
        else                             refuse_unanswered(key)
        end
      end

      def run_default(key, block)
        refuse_cycle(key)
        @defaults_running.push(key)
        while_default_runs { Hole.within(:query) { @evaluate.call(block) } }
      end

      def while_default_runs
        yield
      ensure
        @defaults_running.pop
      end

      def refuse_cycle(key)
        return unless @defaults_running.include?(key)

        raise StageError,
              "companion #{key.inspect}'s default reads itself (#{@defaults_running.inspect})"
      end

      def refuse_unanswered(key)
        raise UnmetCompanion,
              "unanswered companion #{key.inspect} for #{@label}: " \
              "the outfit has none and it declares no default"
      end

      def refuse_nil(key)
        raise UnmetCompanion,
              "companion #{key.inspect} for #{@label} resolved to nil; " \
              "declare it optional: true if its absence is legitimate"
      end
    end
  end
end
