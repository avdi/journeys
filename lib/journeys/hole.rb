# frozen_string_literal: true

module Journeys
  module Journey
    # Where the running code stands relative to a companion's guard (ADR-0044).
    # The body of a need's default is a `:query` hole, and the body of an
    # `enact` or `transact` action is a `:command` hole; inside one, chaining
    # off a companion call is free. The marker is fiber-local, so it follows
    # helpers a static cop cannot, and a journey on another fiber stands
    # outside every hole until its own begins.
    module Hole
      KEY = :journeys_hole
      KINDS = %i[query command].freeze

      module_function

      def current = Thread.current[KEY]

      def within(kind, &)
        unless KINDS.include?(kind)
          raise ArgumentError, "unknown hole #{kind.inspect}; known are #{KINDS.inspect}"
        end

        outer = current
        Thread.current[KEY] = kind
        restoring(outer, &)
      end

      # A stage body stands outside every hole, even when an inline child
      # journey runs inside its parent's.
      def outside(&)
        outer = current
        Thread.current[KEY] = nil
        restoring(outer, &)
      end

      private_class_method def self.restoring(outer)
        yield
      ensure
        Thread.current[KEY] = outer
      end
    end
  end
end
