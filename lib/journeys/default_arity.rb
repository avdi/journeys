# frozen_string_literal: true

module Journeys
  module Journey
    # Whether a need's default asks for the instance (ADR-0038): any
    # positional parameter does. A block is read as a lambda would read it,
    # so `{ |id| }` and `{ _1 }` require the instance rather than quietly
    # taking nil, and `{ |id = nil| }` or `{ |*ids| }` take it when there is
    # one. A raw `name!` method is read through its own parameters. A
    # `&:sym` proc reads as requiring the instance, its receiver; no need
    # default is written that way.
    class DefaultArity
      POSITIONAL = %i[req opt rest].freeze
      NAMED_POSITIONAL = %i[req opt].freeze
      KEYWORD = %i[keyreq key keyrest].freeze

      def self.of(callable)
        new(callable.is_a?(Proc) ? callable.parameters(lambda: true) : callable.parameters)
      end

      def initialize(parameters) = @parameters = parameters

      def takes_instance? = positional_count.positive?

      def requires_instance? = @parameters.any? {|kind, _name| kind == :req }

      def positional_count = count_of(POSITIONAL)

      # A splat is left out: it asks for nothing it would go without.
      def named_positional_count = count_of(NAMED_POSITIONAL)

      def takes_keywords? = @parameters.any? {|kind, _name| KEYWORD.include?(kind) }

      private

      def count_of(kinds) = @parameters.count {|kind, _name| kinds.include?(kind) }
    end
  end
end
