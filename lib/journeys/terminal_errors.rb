# frozen_string_literal: true

module Journeys
  module Journey
    # The declared answer to "does this raised error end the run, and what does
    # it end it *as*?"
    #
    # The framework never *infers* failure from an exception (ADR-0003) — but a class
    # may declare, once, which exceptions its business considers irrevocable,
    # instead of remembering it at every `raise` site. Matchers are asked in
    # declaration order and need only respond to `===`, so an exception class, a
    # module, a Proc, or anything else Ruby's own `rescue` would accept all work
    # the same way.
    #
    # Each matcher carries the reason the run ends with, so terminality is a
    # *translation* rather than a classification. Without it the reason is
    # whatever object happened to be raised — a message a raise site can change
    # under a reader who matches on it, and for a Proc or a Module, a matcher
    # whose shape no raised object carries at all. Declared, the matcher's shape
    # stops mattering.
    # :reek:TooManyMethods — the nested value types' methods are counted here.
    class TerminalErrors
      # A matcher and what a run that meets it ends as.
      Declaration = Data.define(:matcher, :reason) do
        # Whether every error `matcher_in_question` matches is one this matcher
        # matches too. Only Ruby's own `Module#===` (is a kind of) makes that
        # answerable from `<=`; a Module or Class defining its own `===` is
        # reached for errors `<=` does not predict.
        def covers?(matcher_in_question)
          plain_module?(matcher) && plain_module?(matcher_in_question) &&
            (matcher_in_question <= matcher) == true
        end

        # Answering to another reason for errors this one is asked about first,
        # which leaves `later` nothing to end a run as.
        def shadows?(later) = reason != later.reason && covers?(later.matcher)

        private

        def plain_module?(candidate) = candidate.is_a?(Module) && candidate.method(:===).owner == Module
      end

      # A declaration refused for the one it collides with, and why.
      Conflict = Data.define(:declaration, :conflicting) do
        def explanation
          "#{declaration.matcher.inspect} is already declared terminal as " \
            "#{conflicting.reason.inspect}#{via}; it cannot also end a run " \
            "as #{declaration.reason.inspect}. #{remedy}"
        end

        private

        def identical? = conflicting.matcher == declaration.matcher

        def covering = conflicting.matcher.inspect

        def via = (", through #{covering}, which covers it" unless identical?)

        def remedy
          return "One matcher answers to one reason." if identical?

          "A narrower matcher must be declared before #{covering}; if #{covering} " \
            "was inherited (from a parent class or an included module, `PersistedRun` say), " \
            "this class cannot give it another reason."
        end
      end

      def initialize(declarations = []) = @declarations = declarations

      # No validation of the matcher, deliberately: everything in Ruby answers
      # `===`, so a guard there could only reject the matchers this is meant to
      # accept. A matcher that can never match anything (`fail_on :typo`) is a
      # dead declaration, which is the diagnostic layer's job to notice
      # (ADR-0011). The *reason* is guarded, because one matcher answering to
      # two reasons makes the run's ending depend on declaration order.
      #
      # It also refuses a Module or Class matcher an earlier declaration already
      # covers (is a subclass of, or includes) under another reason: the earlier
      # one is asked first, so the later could never be reached. The reverse
      # order is allowed — the narrower matcher wins for its own errors and the
      # broader catches the rest — and so is nesting under the same reason. Any
      # matcher whose reach cannot be compared (a lambda, or a Module defining
      # its own `===`) is accepted.
      #
      # A nil or false reason is refused: `reason_for` answering it reads as
      # "nothing declared", so the matched error would snag instead of ending
      # the run.
      def add(matcher, reason:)
        unless reason
          raise StageError, "fail_on #{matcher.inspect}: reason: #{reason.inspect} cannot end a run; " \
                            "name the reason the run ends as"
        end

        declaration = Declaration.new(matcher:, reason:)
        identical = declaration_of(matcher)
        return self if identical&.reason == reason

        conflicting = identical || @declarations.find {|earlier| earlier.shadows?(declaration) }
        raise ArgumentError, Conflict.new(declaration, conflicting).explanation if conflicting

        @declarations << declaration
        self
      end

      def ===(error) = @declarations.any? {|declaration| declaration.matcher === error }

      # What a run meeting `error` ends as, or nil where nothing declared it
      # terminal — which is the same question `===` answers, carrying the answer.
      def reason_for(error) = @declarations.find {|declaration| declaration.matcher === error }&.reason

      # The matchers alone, which is what a host's contract spec pins.
      def to_a = @declarations.map(&:matcher)

      def reasons = @declarations.map(&:reason).uniq

      def declarations = @declarations.dup

      def empty? = @declarations.empty?

      private

      def declaration_of(matcher) = @declarations.find {|declaration| declaration.matcher == matcher }

      def initialize_copy(other)
        super
        @declarations = other.declarations
      end
    end
  end
end
