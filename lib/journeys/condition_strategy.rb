# frozen_string_literal: true

module Journeys
  module Journey
    # What a child's trouble means to the journey that sent it (ADR-0014).
    #
    # A strategy is anything answering `call(trouble)`, which is what makes a
    # block at the call site one of them: `excurse(MakeSandwich) {|trouble| … }`
    # and `on_error: :return` are the anonymous and named spellings of a single
    # slot. A Symbol resolves the way every named thing here does — the registry
    # first, then the framework's own naming convention, so what this framework
    # ships needs no registration to be reachable (ADR-0015).
    module ConditionStrategy
      def self.registry = @registry ||= {}

      def self.register(name, strategy) = registry[name.to_sym] = strategy

      # Anything callable passes through untouched: a call-site block is already
      # a strategy, and so is whatever an application registered by hand.
      def self.resolve(strategy)
        return strategy unless strategy.is_a?(Symbol)

        registry[strategy] || Journey.by_name(strategy, :Strategy) ||
          raise(UnknownConditionStrategy, "unknown condition strategy #{strategy.inspect}")
      end

      # `on_error:` and a handler block are one slot in two spellings, named and
      # anonymous, so both together is an argument error rather than a precedence
      # rule to remember. Below the call site the ladder is the journey's own.
      # :reek:ControlParameter — the two spellings of one slot are the point.
      def self.for(on_error:, handler:, journey:)
        raise ArgumentError, "takes `on_error:` or a handler block, not both" if handler && on_error

        resolve(handler || on_error || journey.journey_on_error)
      end
    end
  end
end
