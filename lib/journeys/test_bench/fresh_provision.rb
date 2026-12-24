# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # A provision that cannot answer the ask that reached it, raised out of
      # the drive at the ask. In the `StageError` family, so no stage's retry
      # rescues it.
      class ProvisionRefused < StageError; end

      # `provide_fresh(:x) { … }` (ADR-0040): a generator run at every fresh
      # ask of a name and never memoized, so each ask is answered anew. Like
      # a declared default (ADR-0038, `DefaultArity`), the generator receives
      # the minted instance only when it takes a positional parameter; it
      # never receives the journey. A `Ticks` is a generator too.
      #
      # A need not asked fresh is asked once per address, so a generator for
      # it would answer a question never asked twice. It is refused where
      # the journey class declares it so (`Arguments`), and at an ask whose
      # address no minter named (`Need#minted?`), whatever its instance.
      class FreshProvision
        # Every refusal `provide_fresh` meets, each naming its fix.
        module Refusals
          def self.parameters
            "a provide_fresh block takes the minted instance or nothing, never a keyword: {|n| … } or { … }"
          end

          def self.without_block(name)
            "provide_fresh(#{name.inspect}) takes a block, run at each fresh ask; " \
              "for one value, #{provide_one(name)}"
          end

          def self.pairs(name)
            "provide_fresh takes a name and a block, not pairs; for one value, #{provide_one(name)}"
          end

          def self.instance(need)
            quoted = need.name.inspect
            "provide_fresh(#{need.reported}) answers every fresh ask of #{quoted}; " \
              "pin one with provide(#{quoted}, #{need.instance.inspect}) { … }"
          end

          def self.once_per_address(name, journey_class)
            quoted = name.inspect
            "#{quoted} on #{Journey.class_label(journey_class)} is asked once per address; " \
              "provide one value: provide(#{quoted}) { t }"
          end

          def self.not_minted(need)
            quoted = need.name.inspect
            "#{need.reported} was asked once per address, not need_fresh(#{quoted}); " \
              "provide_fresh(#{quoted}) answers fresh asks only — " \
              "provide one value: #{need.reported_call(:provide)} { … }"
          end

          def self.answered_nil(name)
            quoted = name.inspect
            "provide_fresh(#{quoted}) answered nil; a provision cannot be nil — " \
              "answer a value, or passthrough(#{quoted})"
          end

          private_class_method def self.provide_one(name) = "provide(#{name.inspect}) { … }"
        end

        # What `provide_fresh` was told, about a journey class: one name and
        # a generator for it.
        class Arguments
          def initialize(address, pairs, generator, journey_class:)
            @address = address
            @pairs = pairs
            @generator = generator
            @journey_class = journey_class
          end

          # The name provided, once none of the refusals applies.
          def need
            refuse_pairs!
            need = Need.coerce(*@address)
            refuse_instance!(need)
            name = need.name
            refuse_missing_generator!(name)
            refuse_asked_once!(name)
            need
          end

          private

          def refuse_pairs!
            raise ArgumentError, Refusals.pairs(@pairs.each_key.first) if @pairs.any?
          end

          def refuse_instance!(need)
            raise ArgumentError, Refusals.instance(need) if need.instance
          end

          def refuse_missing_generator!(name)
            raise ArgumentError, Refusals.without_block(name) unless @generator
          end

          def refuse_asked_once!(name)
            raise ArgumentError, Refusals.once_per_address(name, @journey_class) if asked_once?(name)
          end

          def asked_once?(name)
            declared = Journey.declared_needs(@journey_class)[name]
            declared ? !declared.fresh : false
          end
        end

        def self.need_for(address, pairs, generator, journey_class:)
          Arguments.new(address, pairs, generator, journey_class:).need
        end

        # How a generator is called with its arguments, unless a provision
        # says otherwise.
        CALL = ->(generator, arguments) { generator.call(*arguments) }

        # `run` calls the generator with its arguments; a group-level
        # provision runs it in the asking example instead. The arity is read
        # from the generator either way.
        def initialize(generator, run: CALL)
          @generator = generator.to_proc
          @arity = DefaultArity.of(@generator)
          @run = run
          raise ArgumentError, Refusals.parameters if takes_more_than_the_instance?
        end

        # Reads the address alone: a provision is handed the scout's journey,
        # which no fresh ask needs.
        def answer(address, **)
          need = Need.coerce(address)
          refuse_unminted!(need)
          value = @run.call(@generator, @arity.takes_instance? ? [need.instance] : [])
          refuse_nil!(need.name, value)
          value
        end

        private

        def takes_more_than_the_instance? = @arity.takes_keywords? || @arity.named_positional_count > 1

        # :reek:UtilityFunction — the address alone says whether it was minted.
        def refuse_unminted!(need)
          raise ProvisionRefused, Refusals.not_minted(need) unless need.minted?
        end

        # :reek:NilCheck :reek:UtilityFunction — nil is the one answer a
        # provisioner cannot hand on: the journey reads it as unprovided.
        def refuse_nil!(name, value)
          raise ProvisionRefused, Refusals.answered_nil(name) if value.nil?
        end
      end
    end
  end
end
