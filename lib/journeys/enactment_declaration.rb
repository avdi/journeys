# frozen_string_literal: true

module Journeys
  module Journey
    # What an `enact` declaration *is* (ADR-0006): the name it is keyed on, the
    # action a block form carried, the options that annotate it — `given`
    # holds its keyword inputs' annotations — and the signature read off
    # whichever action it captured.
    #
    # Re-declaration accumulates, so every member but the name may be absent:
    # each `enact` builds the next value from the last with `with`, and the
    # blank one, `EnactmentDeclaration.new(name:)`, is also the answer for a
    # name enacted without a declaration. The name is held to the address
    # grammar (ADR-0038), as an Effect's is. `guaranteed` defaults to nil, so an
    # undeclared guarantee stays distinguishable from an explicit
    # `guaranteed: false` as declarations accumulate. The freeze is shallow: a
    # member such as `given` or `unique_by:` is held as written, not deep-frozen.
    #
    # A `transact` (ADR-0041) is declared here too, so it is listed with the
    # enactments wherever they are queried: its `answer` is the `TransactAnswer`
    # its `as:` (or `to:`) named, beside whatever inputs it declares.
    EnactmentDeclaration = Data.define(:name, :action, :unique_by, :guaranteed, :given, :payload, :signature,
                                       :answer) do
      # :reek:LongParameterList — one keyword per declared option.
      def initialize(name:, action: nil, unique_by: nil, guaranteed: nil,
                     given: nil, payload: nil, signature: nil, answer: nil)
        super(name: Effect.new(name:).name, action:, unique_by:, guaranteed:, given:, payload:, signature:,
              answer:)
      end

      # :reek:NilCheck — an enactment declares no answer.
      def transact? = !answer.nil?

      # The macro that declares this name, for a refusal to say.
      def word = transact? ? :transact : :enact

      # One returns nothing and the other is read, so a re-declaration under
      # the other word is refused where it is written.
      def refuse_other_word!(other_word, owner:)
        return if other_word == word

        written = name.inspect
        raise ArgumentError, "#{other_word} #{written} on #{Journey.class_label(owner)}: " \
                             "#{written} is already declared with #{word}; a name is one or the other"
      end

      # The blank declaration standing in for an undeclared name a handover
      # by an instance of `by` enacts. A name outside the grammar is a
      # programming error at the call site, never a snag to retry, and the
      # refusal describes the name rather than echoing it.
      def self.handed_over(name, by:)
        new(name:)
      rescue ArgumentError
        raise StageError, "enact for #{Journey.class_label(by)}: #{Address.withheld(name)} " \
                          "is no enactment name; a name is lowercase snake_case, like :store_canonical_item"
      end

      # This effect, or one instance of it.
      def address(instance = nil) = Effect.new(name:, instance:)
    end
  end
end
