# frozen_string_literal: true

module Journeys
  module Journey
    # A declared companion as the test bench hands it to a journey (ADR-0044):
    # the first hop of every send is checked against the companion's surface,
    # and what the real companion answers comes back untouched. Past the
    # first hop nothing is checked: the body of a need default or an
    # `enact`/`transact` action is a hole, and a relation a read returns is
    # the hole's to use.
    #
    # A `BasicObject`, so the only names it answers itself are `inspect` and
    # the identity ones; everything else is a send to the companion and is
    # judged.
    class CompanionGuard < BasicObject
      def initialize(name:, target:, surface:)
        @name = name
        @target = target
        @surface = surface
      end

      def inspect = "#<companion #{@name.inspect} guarded by its declared surface>"

      # rubocop:disable Style/MissingRespondToMissing -- a BasicObject has no respond_to? to complete
      def method_missing(method, ...)
        refusal = Refusal.verdict(@name, @surface, method, ::Journeys::Journey::Hole.current)
        ::Kernel.raise ::Journeys::Journey::UndeclaredCompanionUse, refusal if refusal

        @target.__send__(method, ...)
      end
      # rubocop:enable Style/MissingRespondToMissing

      # Why a send is refused, or nil when it is admitted.
      # :reek:DataClump — (companion name, method) is every message's subject.
      module Refusal
        module_function

        def verdict(name, surface, method, hole)
          category = surface.category_of(method)
          return not_declared(name, method) unless category
          return nil if category == :queries ? hole : hole == :command

          outside(name, method, category, hole)
        end

        def not_declared(name, method)
          "companion #{name.inspect}: #{method.inspect} is in none of its queries:/commands:/transactions: " \
            "lists; file it under the kind of thing it does, or give the companion a named method " \
            "that does the one thing wanted (ADR-0044)"
        end

        def outside(name, method, category, hole)
          where = WHERE.fetch(hole)
          "companion #{name.inspect}: #{category} entry point #{method.inspect} called #{where}; " \
            "#{FIX.fetch(category)} (ADR-0044)"
        end

        WHERE = { nil => "outside any hole", query: "inside a need default",
                  command: "inside an enact or transact action" }.freeze

        FIX = {
          queries: "a query is called from a `need` default",
          commands: "a command is called from an `enact` or `transact` action",
          transactions: "a transaction is called from a `transact` action"
        }.freeze
      end
    end
  end
end
