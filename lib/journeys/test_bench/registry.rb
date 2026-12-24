# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # The bench's standing answers for well-known need names, layered
      # so a nearer layer shadows what a farther one registered — support code
      # lays down the base layer (`:note_repository`, `:transcriber`), a file
      # or a group adds its own on top with `child`.
      #
      # An address resolves in the **nearest** layer that answers it, by its
      # own registration or its name's (`ProvisionTable`), so a nearer
      # name-level registration beats a farther instanced one. That layer
      # memoizes the answer **per scout, per asked address**: a fake asked
      # for twice in one scout is the same object, which is what lets an
      # example say `note_repository.store(...)` and have the journey see it.
      # A minted ask is a new question (ADR-0038), so its answer is never
      # memoized.
      # A layer that delegated to its parent keeps no copy. The memo lives
      # here, keyed by scout identity, rather than on the scout, because a
      # registry — not a scout — is what knows how a name resolved.
      #
      # An entry answers `answer(address, journey:)`, as every bench store's
      # does: a registered block is called with nothing, and a provision
      # (`register_provision`, a group's `provide_fresh`) is handed the asked
      # address and the scout's journey.
      #
      # Companion registries share this class and register plain Symbols,
      # which are held unchecked against the address grammar.
      class Registry
        # A registered block, called for each address its layer resolves.
        Factory = Data.define(:block) do
          def answer(_address, **) = block.call
        end
        private_constant :Factory

        def initialize(parent: nil)
          @parent = parent
          @entries = ProvisionTable.new
          @memo = {}
        end

        def register(key, &factory)
          raise ArgumentError, "register(#{Address.reported(key)}) takes a block" unless factory

          register_provision(key, Factory.new(factory))
        end

        # A new registration drops what this layer memoized for its name.
        def register_provision(key, provision)
          @entries.store(key, provision)
          name, = Address.parts(key)
          @memo.each_value {|cache| cache.delete_if {|(memoized, _instance), _value| memoized == name } }
        end

        def answers?(key) = @entries.answers?(key) || !!@parent&.answers?(key)

        # :reek:DuplicateMethodCall — a minted ask is answered on the spot,
        # any other through the memo.
        def resolve(key, scout)
          entry = @entries.match(key)&.value or return delegated(key, scout)
          answer = -> { entry.answer(key, journey: scout.journey) }
          return answer.call if Address.minted?(key)

          cache = (@memo[scout] ||= {})
          asked = Address.parts(key)
          cache.fetch(asked) { cache[asked] = answer.call }
        end

        def child = Registry.new(parent: self)

        private

        def delegated(key, scout)
          raise ProvisionTable.unanswered(key) unless @parent

          @parent.resolve(key, scout)
        end
      end
    end
  end
end
