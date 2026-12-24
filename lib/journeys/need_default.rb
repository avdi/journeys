# frozen_string_literal: true

module Journeys
  module Journey
    # A need's default run for one address: the inline block, the declared
    # block, or the raw `name!` method. The default serves every instance,
    # and receives the one asked only when it takes a positional parameter
    # (ADR-0038). A default that requires one has nothing to receive from a
    # bare ask, so that ask is refused.
    class NeedDefault
      def initialize(callable, address:, label:)
        @callable = callable
        @address = address
        @label = label
        @arity = DefaultArity.of(callable)
      end

      # A block runs in the journey's own context; a raw method is already
      # bound to it.
      def call(journey)
        refuse_bare_ask_of_instanced_default!
        if @callable.is_a?(Proc)
          journey.instance_exec(*arguments, &@callable)
        else
          @callable.call(*arguments)
        end
      end

      private

      def arguments = @arity.takes_instance? ? Array(@address.instance) : []

      def refuse_bare_ask_of_instanced_default!
        return if @address.instance || !@arity.requires_instance?

        quoted_name = @address.name.inspect
        raise StageError, "need #{quoted_name} on #{@label}: " \
                          "its default takes an instance; ask need(#{quoted_name}, id)"
      end
    end
  end
end
