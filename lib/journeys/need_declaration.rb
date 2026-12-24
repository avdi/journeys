# frozen_string_literal: true

module Journeys
  module Journey
    # What a `need` declaration *is* (ADR-0005): the name it is keyed on, the
    # default block, the `as:` archetype, whether it was declared in the `@`
    # form that defines no reader, whether every ask is a new question, asked
    # through `need_fresh` (ADR-0038), and the need whose default block it
    # shares (`default_of:`, ADR-0040), in place of a block of its own.
    #
    # A value rather than a Hash, so a reader asking for a field nothing
    # declared fails loudly instead of answering nil. The freeze is shallow:
    # a member such as `as:` or `block` is held as given, not deep-frozen.
    class NeedDeclaration < Data.define(:name, :block, :as, :ivar, :fresh, :shares)
      # The two spellings of the option naming the need whose default block
      # this one runs as its own (ADR-0040).
      SHARED_DEFAULT = %i[default_of same_as].freeze

      # The need `options` name under either spelling, as written.
      def self.shared_default(options) = options.values_at(*SHARED_DEFAULT).compact.first

      # A shared need is named as an address would name it; the `@` form is
      # how a need is declared, never how it is named.
      def self.shared_name(name, shares)
        return unless shares

        if shares.to_s.start_with?("@")
          raise ArgumentError, "need #{name.inspect}: default_of:/same_as: #{shares.inspect} names a need " \
                               "by its bare name; drop the @"
        end
        Need.new(name: shares).name
      end

      # Both spellings given would leave one unread, and an explicit nil
      # names no need.
      def self.refuse_shared_default_conflict!(name, options)
        given = options.slice(*SHARED_DEFAULT)
        need = "need #{name.inspect}:"
        raise ArgumentError, "#{need} default_of: and same_as: are one option; give one" if given.size > 1
        return unless given.value?(nil)

        raise ArgumentError, "#{need} default_of:/same_as: names the need whose default to share; got nil"
      end

      # `need def name!` makes the def the default, so a block or a shared
      # default beside it would leave one of them unread.
      # :reek:ControlParameter — the block is what the def would leave unread.
      def self.refuse_default_beside_def!(name, options, block)
        return unless name.to_s.end_with?("!") && (block || shared_default(options))

        raise ArgumentError, "need #{name.inspect}: the def is the default; drop the block or " \
                             "default_of:, or the bang"
      end

      # :reek:BooleanParameter — `ivar` and `fresh` are recorded facts the
      # constructor defaults, not flags that steer what it does.
      #
      # The name is checked against the address grammar here, so a need no
      # address could name is refused where it was written.
      def initialize(name:, block: nil, as: nil, ivar: false, fresh: false, shares: nil)
        shares = self.class.shared_name(name, shares)
        ivar = ivar.to_s.delete_prefix("@").to_sym if ivar.is_a?(Symbol)
        super(name: Need.new(name:).name, block:, as:, ivar:, fresh:, shares:)
        refuse_non_boolean!(:fresh, fresh)
        refuse_malformed_ivar!
        refuse_ivar_fresh!
        refuse_shared_and_own_default! if shares && block
      end

      # The ivar the need's answer is held in: `@name`, or the `@other` the
      # declaration named with `ivar: :other`.
      def ivar_name = :"@#{ivar.is_a?(Symbol) ? ivar : name}"

      # Whether the macro defines a private reader that asks the need each
      # time it is called: not for the `@` form, which assigns its ivar itself,
      # and not for a fresh need, which is asked through `need_fresh`.
      def reader? = !(ivar || fresh)

      # This need, or one instance of it.
      def address(instance = nil) = Need.new(name:, instance:)

      private

      def refuse_non_boolean!(option, value)
        return if [true, false].include?(value)

        raise ArgumentError, "need #{written}: #{option}: takes true or false (got #{value.inspect})"
      end

      # The `@` form holds its answer in an ivar; a fresh need holds none,
      # since every ask is a new question.
      def refuse_ivar_fresh!
        return unless ivar && fresh

        raise ArgumentError, "need #{written}: a fresh need is asked through need_fresh and keeps no ivar; " \
                             "drop the @ or fresh:"
      end

      # The name as the macro was given it.
      def written = (ivar ? ivar_name : name).inspect

      # `ivar:` is true, false, or the Symbol naming the ivar.
      def refuse_malformed_ivar!
        return if [true, false].include?(ivar) || (ivar.is_a?(Symbol) && ivar.match?(/\A[a-z_]\w*\z/))

        raise ArgumentError, "need #{written}: ivar: takes true, false or the name of an ivar " \
                             "(got #{ivar.inspect})"
      end

      # `default_of:` names the block the need runs, so a block of its own
      # would go unread.
      def refuse_shared_and_own_default!
        shared = shares.inspect
        raise ArgumentError, "need #{written}: default_of:/same_as: #{shared} shares #{shared}'s block; " \
                             "drop the block or the option"
      end
    end
  end
end
