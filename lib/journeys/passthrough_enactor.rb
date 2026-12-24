# frozen_string_literal: true

module Journeys
  module Journey
    # One crossing, as the manifest records it (ADR-0006): the effect's name,
    # its instance (the `unique_by:` discriminator as the ledger keys it, nil
    # for a handover by name alone) and the filed payload.
    Enactment = Data.define(:name, :instance, :args, :kwargs) do
      def initialize(name:, args:, kwargs:, instance: nil) = super
    end

    # The test harness's enactor: every handover is written to the manifest
    # under the Effect `Handover` hands it (`for_effect`), and a
    # **passthrough** name additionally runs its action, so the effect is
    # delivered and the ledger writes on return exactly as production does.
    # With nothing passed through, nothing runs — which is the whole
    # interception the harness wants, said as the empty case of one rule.
    # A transact (`for_transact`) is answered rather than intercepted: passed
    # through, it runs; otherwise `answers:` states its answer, or it raises.
    #
    # **A journey files as itself; everything else is copied.** A journey is a
    # process with identity: copying one would take its children register,
    # postbox and conveyance by reference, and — for a row-backed journey —
    # drop the id a charge is keyed on. So a journey in a payload is always a
    # reference and the manifest holds it as one. Data is copied instead,
    # because a manifest is a record of the handover rather than a window onto
    # a stage that keeps writing to what it handed over. Anything wanting
    # identity without being a journey does not belong in a payload at all;
    # `Handover` already refuses `unique_by: :item` and asks for `:item_id`.
    #
    # The copy is one dup deep past a Hash, Array or Set, which isolates a
    # payload's own mutable state exactly where its class says how — a frozen
    # `Data` leaf needs no copy, and an item that owns sources copies them in
    # its own `initialize_dup`.
    #
    # :reek:DataClump — (effect, args, kwargs, action) is the enactor
    # protocol's own call, handed on whole.
    class PassthroughEnactor
      attr_reader :manifest, :delivered

      # `answers:` is where a transact a spec did not pass through takes its
      # answer from: anything answering `answers?(effect)` and `[effect]`, as a
      # bench's standing provisions do.
      def initialize(passthrough: [], answers: nil)
        @passthrough = passthrough.to_set(&:to_sym)
        @answers = answers
        @manifest = []
        @delivered = []
      end

      def passes_through?(name) = @passthrough.include?(name.to_sym)

      # The by-name protocol, filing the handover under its bare Effect.
      # `Handover` always hands this enactor the Effect through `for_effect`,
      # so only a caller holding nothing but a name arrives here, and today
      # that is the enactor's own specs.
      def call(name, args, kwargs, action) = for_effect(Effect.coerce(name.to_sym), args, kwargs, action)

      def for_effect(effect, args, kwargs, action)
        file(effect, args, kwargs)
        return nil unless passes_through?(effect.name)

        run(effect, args, kwargs, action)
      end

      # A transact (ADR-0041) is filed like any handover. Passed through, it
      # runs; otherwise its answer is stated in `answers:`, since an answer
      # the ledger records is never invented.
      def for_transact(effect, args, kwargs, action)
        passed = passes_through?(effect.name)
        unless passed || @answers&.answers?(effect)
          raise UnmetNeed, "unprovided transact #{effect.reported} — provide its answer, or pass it through"
        end

        file(effect, args, kwargs)
        passed ? run(effect, args, kwargs, action) : @answers[effect]
      end

      private

      def file(effect, args, kwargs)
        filed_args = filed(args)
        filed_kwargs = filed(kwargs)
        @manifest << Enactment.new(name: effect.name, instance: effect.instance, args: filed_args,
                                   kwargs: filed_kwargs)
      end

      def run(effect, args, kwargs, action)
        @delivered << effect.name
        Hole.within(:command) { action.call(*args, **kwargs) }
      end

      # :reek:DuplicateMethodCall — one recursion, spelt once per shape.
      # :reek:FeatureEnvy — filing is inherently about the value filed.
      def filed(value)
        case value
        when Journey then value
        when Hash    then value.transform_values {|member| filed(member) }
        when Set     then value.to_set {|member| filed(member) }
        when Array   then value.map {|member| filed(member) }
        else              value.dup
        end
      end
    end
  end
end
