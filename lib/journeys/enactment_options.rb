# frozen_string_literal: true

module Journeys
  module Journey
    # The options one `enact` or `transact` declaration was written with, read
    # under the words its author chose. Two of its slots have two spellings
    # each: an action's keyword inputs are `given:`, or `from:`, and a
    # transact's receipt type is `as:`, or `to:`. Whichever was written is the
    # word every refusal about that slot uses, as `docket` and `options` do.
    #
    # It arrives as the docket's options merged with the inline ones, so a
    # slot spelled both ways across the two is the same mistake as one spelled
    # both ways inline, and is refused where the declaration is written.
    class EnactmentOptions
      SPELLINGS = { given: %i[given from], as: %i[as to] }.freeze
      MEMBERS = %i[unique_by guaranteed payload].freeze
      KNOWN = {
        enact:    [*MEMBERS, *SPELLINGS[:given]].freeze,
        transact: [*MEMBERS, *SPELLINGS.values.flatten].freeze
      }.freeze

      def initialize(options, word:, key:, owner:)
        @options = options
        @word = word
        @key = key
        @owner = owner
        refuse_answer_on_enact!
        SPELLINGS.each_value {|spellings| refuse_both_spellings!(spellings) }
        refuse_unknown!
      end

      # What this declaration changes on the one before it: only the members
      # it was written with, so a re-declaration keeps whatever it leaves out.
      # A transact always carries a receipt type, its own or the earlier one's.
      def declaration_members(earlier)
        members = @options.slice(*MEMBERS)
        inputs = written(:given)
        members[:given] = @options[inputs] if inputs
        members[:answer] = answer_over(earlier) if @word == :transact
        members
      end

      # The inputs a declaration holds are judged against the action it now
      # wraps, at class load, so a key naming no parameter raises where the
      # mistake is rather than where the effect fires. They annotate keyword
      # inputs only (ADR-0006), so an annotation is a Hash of input name to
      # matcher; a bare Array would read as `[Klass]`, which already means an
      # array of Klass for one input. A positional input stays legal and goes
      # unannotated; the signature check at the handover still covers it.
      # :reek:NilCheck — an unannotated declaration is the common case.
      def check_inputs!(declaration)
        inputs = declaration.given
        return if inputs.nil?

        refuse_unhashed_inputs!(inputs)
        refuse_unknown_inputs!(inputs.keys, declaration.signature)
      end

      private

      def written(slot) = SPELLINGS.fetch(slot).find {|spelling| @options.key?(spelling) }

      def label = "#{@word} #{@key.inspect}"

      # Inputs an earlier declaration supplied have no word on this page, so a
      # refusal about them says the canonical one.
      def inputs_label = "#{label}: #{written(:given) || :given}: "

      def answer_over(earlier) = answer || earlier.answer || refuse_missing_answer!

      # The receipt type this declaration names, or nil when it names none.
      def answer
        spelling = written(:as)
        TransactAnswer.for(@options[spelling], name: @key, spelling:) if spelling
      end

      def refuse_missing_answer!
        raise ArgumentError, "#{@word} #{@key.inspect} for #{Journey.class_label(@owner)}: as: (or to:) " \
                             "is required — the answer is the receipt of an attempt, so say its type"
      end

      def refuse_unhashed_inputs!(inputs)
        return if inputs.is_a?(Hash)

        raise ArgumentError, "#{inputs_label}annotates keyword inputs, so it takes a Hash of parameter " \
                             "name => `===`-responder (got #{inputs.class})"
      end

      def refuse_answer_on_enact!
        spelling = written(:as)
        return unless @word == :enact && spelling

        raise ArgumentError, "#{label}: #{spelling}: names a transact's answer, and an enact has none; " \
                             "declare its keyword inputs with given:, or declare a transact to read an answer"
      end

      def refuse_both_spellings!(spellings)
        return unless spellings.all? {|spelling| @options.key?(spelling) }

        first, second = spellings
        raise ArgumentError, "#{label}: #{first}: and #{second}: are two spellings of one option; write one"
      end

      def refuse_unknown!
        known = KNOWN.fetch(@word)
        unknown = @options.keys - known
        return if unknown.empty?

        raise ArgumentError,
              "#{label}: unknown option(s) #{unknown.inspect}; known options are #{known.inspect}"
      end

      # :reek:FeatureEnvy — reads the action's signature to judge the keys.
      def refuse_unknown_inputs!(keys, signature)
        return if signature.any? {|kind, _name| kind == :keyrest }

        declared = signature.filter_map {|kind, name| name if KEYWORD_PARAMETERS.include?(kind) }
        unknown = keys - declared
        return if unknown.empty?

        raise ArgumentError, "#{inputs_label}key(s) #{unknown.inspect} name no keyword parameter of the " \
                             "action (it takes #{declared.inspect})"
      end
    end
  end
end
