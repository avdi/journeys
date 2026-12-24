# frozen_string_literal: true

module Journeys
  module Journey
    # What an `excursion` declaration *is* (ADR-0012): the class this named way of
    # driving a child drives, the keywords the declaration fixed for it, and —
    # when a body was promoted rather than a class named — the `Promotion` that
    # says how a call's arguments reach that class and how its sole stage reads
    # them back.
    #
    # It is an object rather than a Hash in the registry because the driver the
    # macro generates asks it three questions a Hash would answer by making the
    # journey do the work: what goes positionally, what goes as keywords, and
    # whether this call named the single-occupant slot.
    #
    # :reek:DataClump — (args, kwargs) is what a Ruby call *is*, and every
    # question here is a question about one; naming the pair would name the
    # call twice without adding a thing.
    class ExcursionDeclaration
      attr_reader :target, :fixed, :promotion

      def initialize(target:, fixed: {}, promotion: nil)
        @target = target
        @fixed = fixed
        @promotion = promotion
      end

      # The child is addressed by the **declared** name whichever form declared
      # it, so `provide interpret_item:` reads as the declaration does and
      # `Children` can rejoin on re-entry what a previous entry left parked.
      def drive(journey, key, args, kwargs)
        journey.excurse(@target, *positional(args), address: key, on_error: kwargs[:on_error],
                                 **keywords(args, construction(kwargs), promoter: journey))
      end

      # **Arity decides the slot** (ADR-0012): a call that passes nothing names one
      # child, which is the case that fills `@name` and rejoins on re-entry. A
      # call that passes arguments gets a fresh child each time, because
      # `artwork_check(a)` and `artwork_check(b)` are two children.
      def slot?(args, kwargs) = args.empty? && construction(kwargs).empty?

      private

      # `on_error:` is the owner's declaration about the child's trouble
      # (ADR-0014), never a constructor argument, so it is peeled before anything
      # bound for the child is assembled.
      def construction(kwargs) = kwargs.except(:on_error)

      # The class form forwards what the call site wrote. A promoted body's
      # arguments become constructor keywords instead, because stages are
      # zero-arity and an argument has to land somewhere the sole stage can read.
      def positional(args) = @promotion ? [] : args

      # Fixed keywords are defaults the call site may override, which is the
      # shape `docket`'s "inline options win" already has.
      def keywords(args, kwargs, promoter:)
        merged = @fixed.merge(kwargs)
        return merged unless @promotion

        @promotion.constructor_keywords(args, merged, promoter:)
      end
    end

    # A body promoted into its own one-stage journey (ADR-0012) — the rung between
    # a method and a class, where only the declaration changes and the call site
    # stays put.
    #
    # The body itself never moves: a `def` belongs to the class it was written
    # in, and the block form authors its raw sibling there for the same reason.
    # So the promoted journey holds the arguments and the seams, and calls the
    # body back on the journey that declared it. Isolation from the parent's
    # ivars and helpers arrives one rung later, at `journey { … }`, where the
    # body is genuinely another class's.
    class Promotion
      POSITIONAL_PARAMETERS = %i[req opt].freeze

      attr_reader :raw, :parameters

      def initialize(raw:, parameters:)
        @raw = raw
        @parameters = parameters
      end

      # The constructor keywords are the declared parameter names, which the
      # generated class also declares as snapshot members — so a child of a
      # durable parent survives a boundary instead of quietly losing the
      # resumability a hand-written child would have had.
      def member_names = names_of(PROMOTABLE_PARAMETERS)

      def constructor_keywords(args, kwargs, promoter:)
        kwargs.merge(bound_positionals(args), journey_promoter: promoter)
      end

      def run(promoter, values)
        promoter.__send__(@raw, *positional_of(values), **keywords_of(values))
      end

      private

      def bound_positionals(args) = names_of(POSITIONAL_PARAMETERS).take(args.length).zip(args).to_h

      def positional_of(values) = names_of(POSITIONAL_PARAMETERS).map {|param| values[param] }

      # rubocop:disable Rails/IndexWith -- lib/journey stays free of ActiveSupport
      def keywords_of(values) = names_of(KEYWORD_PARAMETERS).to_h {|param| [param, values[param]] }
      # rubocop:enable Rails/IndexWith

      def names_of(kinds) = @parameters.filter_map {|kind, param| param if kinds.include?(kind) }
    end
  end
end
