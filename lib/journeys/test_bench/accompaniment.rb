# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # One `accompany` answer: a factory block called with no arguments, or
      # a value returned as given, a `Method` or any other callable included.
      # A companion is a collaborator, so nothing computed from the journey
      # answers one. Neither form may be nil, since an outfit's nil means
      # unanswered and would hand the read to the production default.
      class Accompaniment
        ABSENT = "an optional companion cannot be made absent here; nil means unanswered"
        BLOCK_ARGUMENTS = "an accompany block takes no arguments; a companion is a collaborator, " \
                          "never computed from the journey"

        # `accompany(:name) { … }` or `accompany(name: value, …)`, the one
        # place every scope's `accompany` checks its arguments.
        def self.from(names, pairs, block)
          paired = pairs.any?
          raise ArgumentError, "accompany takes a block or name: value pairs, not both" if block && paired
          return [blocked(names, block)] if block
          return pairs.map {|name, value| valued(name, value) } if names.empty? && paired

          raise ArgumentError, "accompany takes one name and a block, or name: value pairs"
        end

        private_class_method def self.blocked(names, block)
          raise ArgumentError, "accompany(…) { … } accompanies one name; give each its own" unless names.one?
          raise ArgumentError, BLOCK_ARGUMENTS unless block.arity.zero?

          new(names.first, block)
        end

        # :reek:NilCheck — nil is exactly the absent answer refused here.
        private_class_method def self.valued(name, value)
          raise ArgumentError, "accompany(#{name}: nil): #{ABSENT}" if value.nil?

          new(name, -> { value })
        end

        private_class_method :new

        attr_reader :key, :factory

        def initialize(name, factory)
          @key = name.to_sym
          @factory = factory
        end

        def answer = present(factory.call)

        private

        # A factory may still answer nil once it runs, inside a stage, where
        # only a `StageError` reaches the example.
        # :reek:NilCheck
        def present(value)
          return value unless value.nil?

          raise UnmetCompanion, "companion #{key.inspect} answered nil; #{ABSENT}"
        end
      end
    end
  end
end
