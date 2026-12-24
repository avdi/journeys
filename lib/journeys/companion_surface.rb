# frozen_string_literal: true

module Journeys
  module Journey
    # The entry points a journey touches on one companion, by what they do to
    # the world (ADR-0044): `queries` ask a question, `commands` change
    # something one way, `transactions` change something and answer a receipt. Lists name
    # methods only; they declare no needs and no enactments, so each of those
    # still traces to a declaration of its own kind.
    #
    # A surface with no entry point is open: nothing polices the companion.
    # Once it names one, the surface is closed and the test bench's guard
    # refuses every other method.
    class CompanionSurface < Data.define(:queries, :commands, :transactions)
      CATEGORIES = %i[queries commands transactions].freeze

      # `declare(:name, queries: %i[find], commands: %i[store])`
      def self.declare(name, queries: [], commands: [], transactions: [])
        surface = new(queries: symbols(name, :queries, queries), commands: symbols(name, :commands, commands),
                      transactions: symbols(name, :transactions, transactions))
        surface.refuse_double_filing!(name)
        surface
      end

      private_class_method def self.symbols(name, category, methods)
        listed = Array(methods)
        unless listed.all?(Symbol)
          raise ArgumentError,
                "companion #{name.inspect} #{category}: names methods as symbols, got #{listed.inspect}"
        end

        listed.freeze
      end

      def declared? = CATEGORIES.any? { !public_send(_1).empty? }

      def open? = !declared?

      # The list that files `method`, or nil when none does.
      def category_of(method) = CATEGORIES.find { public_send(_1).include?(method.to_sym) }

      def refuse_double_filing!(name)
        filed_twice = CATEGORIES.flat_map { public_send(_1) }.tally.select { _2 > 1 }.keys
        return if filed_twice.empty?

        raise ArgumentError,
              "companion #{name.inspect}: #{filed_twice.inspect} filed under more than one of " \
              "queries:/commands:/transactions:; an entry point is one kind of thing"
      end
    end
  end
end
