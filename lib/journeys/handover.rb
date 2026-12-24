# frozen_string_literal: true

module Journeys
  module Journey
    # One effect's crossing (ADR-0025): the name it was declared under, the payload
    # the call site handed it, and the rules for getting it out of the journey
    # and onto the ledger.
    #
    # It is one object rather than a sequence of private methods because a
    # handover is a sequence of checks over a single triple — the declaration
    # exists, the payload carries what the action requires and only what its
    # annotations admit, `unique_by:` says whether this entry already left, the
    # enactor runs it, the ledger records it — and every check was taking
    # `(key, args, kwargs)` back apart to ask its own question. Holding the
    # triple once is what turns each check into a question about *this* handover.
    #
    # What stays the journey's: the ledger (its own register and snapshot
    # member), the enactor seam, and the notification scope.
    #
    # :reek:TooManyMethods — one method per check, plus the ladders they read.
    class Handover
      # The enactor protocol's one dispatch: an enactor answering `for_effect`
      # is handed the whole Effect; any other (`NullEnactor`, a lambda) is
      # called by name.
      # :reek:ManualDispatch — opting into the richer protocol is the seam's
      # own contract, as `for_need` is.
      def self.deliver(enactor, effect, args, kwargs, action)
        return enactor.for_effect(effect, args, kwargs, action) if enactor.respond_to?(:for_effect)

        enactor.call(effect.name, args, kwargs, action)
      end

      def initialize(journey:, key:, args: [], kwargs: {}, action: nil)
        @journey = journey
        @key = key
        @args = args
        @kwargs = kwargs
        @action = action
      end

      # The whole crossing. Always returns nil — a used return value means the
      # call should have been a `need` or a `transact`, not an `enact`.
      #
      # `:effect_enacted` hands listeners the live args and kwargs the enactor
      # received, not a copy — `PassthroughEnactor` files the copy. Same for
      # `:excursion_started`'s class-form construction arguments. A listener
      # never mutates, retains, logs, or forwards what it reads there (ADR-0011).
      def enact
        refuse_transact!
        entry = admitted_entry
        return elide(entry) if already_left?(entry)

        watch = action_watch
        hand_to_enactor(entry, watch)
        record(entry)
        notify_enacted(watch)
        nil
      end

      # What makes one entry under an effect's name distinct (ADR-0006). A declared
      # `unique_by:` is either a **callable** returning the discriminator —
      # applied to the same payload the action receives — or sugar for a
      # subscript into that payload: an Integer indexes the positional args,
      # anything else keys the keyword ones. `nil` means "this effect is
      # addressed by name alone", which is also the answer for a payload-less
      # question about a per-entry effect ("did this happen at all?"). Each
      # keyword the payload carries is held to its `given:` annotation before
      # `unique_by:` reads it, so asking whether it was handed over refuses a
      # value handing it over would. A question may name only the keywords its
      # address needs, so required keywords are the handover's to check.
      def discriminator
        unique_by = declaration.unique_by
        return nil unless unique_by
        return nil if @args.empty? && @kwargs.empty?

        assert_annotations(declaration.given)
        scalar(discriminate(unique_by))
      end

      private

      # The checks every crossing of a declared effect meets before it leaves:
      # the charter, a payload derived when the call site supplied none, the
      # payload's shape, and the address it leaves under.
      def admitted_entry
        declarations.assert_declared_enactment(declaration.name)
        @kwargs = derived_payload if @args.empty? && @kwargs.empty?
        assert_payload
        discriminator
      end

      def action = @action || default_action

      # A watch on the action only while somebody watches actions (ADR-0041);
      # otherwise `ActionWatch::Unwatched`, which hands the enactor the action
      # itself.
      def action_watch
        @journey.journey_watching_actions? ? ActionWatch.new(@journey) : ActionWatch::Unwatched
      end

      # What the enactor answers: nothing an enactment reads, a transact's
      # answer.
      def hand_to_enactor(entry, watch)
        self.class.deliver(@journey.journey_enactor, declaration.address(entry), @args, @kwargs,
                           watch.around(action))
      end

      # A watched handover says what its action wrote, as names: `touched:`,
      # and `unpictured:` when the journey could not be pictured, are on the
      # event only when something watched for it.
      def notify_enacted(watch)
        @journey.journey_notify(:effect_enacted, effect: @key, args: @args, kwargs: @kwargs, **watch.payload)
      end

      # A transact's answer is read, so enacting it would drop the very thing
      # it was declared to return (ADR-0041).
      def refuse_transact!
        return unless declaration.transact?

        raise StageError, "#{refusal}: #{@key.inspect} is a transact, whose answer is read; " \
                          "call #{@key}(…) and read what it answers"
      end

      def declarations = @journey.journey_declarations

      # What this journey's class declared about this effect, or a blank
      # declaration standing in for a name enacted by symbol without one.
      def declaration = @declaration ||= declarations.handed_over_enactment(@key, by: @journey.class)

      # A stage takes no arguments, but an enactment's payload is normally the
      # call site's — and dropping it would cost exactly what ADR-0005 asked for, a
      # manifest that asserts *scope* rather than nothing. So a declaration may
      # say how to derive its own payload from the journey (ADR-0006):
      #
      #   docket payload: -> { { account_id: @account_id } }
      #   stage enact def abandon_runs!(account_id:)
      #
      # Only for a call that supplied nothing: an explicit payload at the call
      # site is never second-guessed.
      def derived_payload
        payload = declaration.payload
        payload ? @journey.instance_exec(&payload) : {}
      end

      # What a declaration licenses, checked where the effect fires (ADR-0006). A
      # `PassthroughEnactor` runs the action only for a name it lets, so without this
      # an intercepted spec would pass over a payload production would reject.
      def assert_payload
        assert_required_keywords(declaration.signature)
        assert_annotations(declaration.given)
      end

      def assert_required_keywords(signature)
        return unless signature

        missing = signature.filter_map {|kind, name| name if kind == :keyreq } - @kwargs.keys
        return if missing.empty?

        raise StageError,
              "#{refusal}: payload is missing required keyword(s) #{missing.inspect}"
      end

      # The floor for value-appropriateness is deliberately as low as it goes:
      # anything that responds to `===`. Each annotation resolves through
      # `Archetype.for` (ADR-0024), as every type a declaration names does, so
      # Classes, Regexps, Ranges, lambdas, `[Klass]`, and Archetypes are all
      # admissible with nothing invented for them. The refusal names the
      # annotation as it was written.
      def assert_annotations(annotations)
        return unless annotations

        annotations.each do |name, written|
          next unless @kwargs.key?(name)

          value = @kwargs[name]
          next if Archetype.for(written) === value

          raise StageError,
                "#{refusal}: payload #{name.inspect} is #{value.class}, which " \
                "#{written.inspect} does not admit"
        end
      end

      # :reek:ManualDispatch — a callable and a subscript are the two declared forms.
      def discriminate(unique_by)
        return unique_by.call(*@args, **@kwargs) if unique_by.respond_to?(:call)
        return @args[unique_by] if unique_by.is_a?(Integer)

        @kwargs[unique_by]
      end

      # A discriminator rides the Snapshot into a JSON column, so it must be
      # trivially serializable — no codec, no registry lookup, no version story
      # of its own (ADR-0006). That rule and the register's no-payloads privacy line
      # converge, which is why `unique_by: :item` is refused where
      # `unique_by: :item_id` is fine: the alternative is quietly persisting
      # the whole item, its full content and all. The admitted types are an
      # address instance's, since the discriminator is the Effect's instance.
      # :reek:FeatureEnvy — the value's own type is exactly what the rule is about.
      def scalar(value)
        return value if Address::INSTANCE_TYPES.any? {|type| value.is_a?(type) }

        raise StageError,
              "#{refusal}: unique_by produced #{value.class} — a discriminator " \
              "must be a String, Integer, or Symbol; name the identifier explicitly " \
              "(unique_by: ->(item:) { item.id })"
      end

      def already_left?(entry) = entry ? ledger.entry?(@key, entry) : false

      # ADR-0006: `unique_by:` enforces rather than only recording — a guard that
      # depends on every author remembering it is the guard we already have and
      # already lose. What keeps the skip from being the silent surprise this
      # layer exists to prevent is that the elision is an event in its own right,
      # so "nothing happened, on purpose" is never invisible.
      def elide(entry)
        @journey.journey_notify(:effect_elided, effect: @key, discriminator: entry)
        nil
      end

      def record(entry)
        return ledger.record_entry(@key, entry, at: now) if entry

        ledger.record(@key, at: now)
      end

      def ledger = @journey.journey_enacted

      # The ledger's times are plain ISO-8601 strings so the register stays
      # JSON-round-trippable with no codec and no version story of its own
      # (ADR-0006's discriminator rule, applied to the "when" as well as the "what").
      def now = Journey.now.utc.iso8601

      # The action ladder (ADR-0006 under the ADR-0007 convention): an explicit block at
      # the call site wins (the caller's own `@action ||`), then the block the
      # declaration carried, then the raw bang method. No visibility probe is
      # needed — the mediated name is `name` and the raw one is `name!`, so a
      # generated method can never be mistaken for the action.
      # :reek:ManualDispatch — the raw method's presence is what the ladder asks.
      def default_action
        declared = declaration.action
        return declared_action(declared) if declared

        raw = :"#{@key}!"
        unless @journey.respond_to?(raw, true)
          raise StageError, "#{refusal}: no #{raw} — write the implementation or pass a block"
        end

        @journey.method(raw)
      end

      # A declared block closes over the class body, so it is evaluated in
      # instance context the same way a macro `need`'s default block is.
      def declared_action(block)
        journey = @journey
        ->(*args, **kwargs) { journey.instance_exec(*args, **kwargs, &block) }
      end

      def refusal = "enact #{@key.inspect} for #{@journey.class}"
    end
  end
end
