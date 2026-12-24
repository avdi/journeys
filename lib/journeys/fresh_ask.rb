# frozen_string_literal: true

module Journeys
  module Journey
    # A journey's fresh asks (ADR-0038): the name each is asked by, the
    # refusals a `need_fresh` ask meets, and the instance the outfit's minter
    # names it by. Every message names the need by its coerced name and never
    # prints an argument or a minted String.
    class FreshAsk
      # `refuse_unaskable` is the journey's refusal of any ask of a name,
      # fresh or not, called with the name before anything is minted.
      def initialize(declarations:, minter:, label:, refuse_unaskable:)
        @declarations = declarations
        @minter = minter
        @label = label
        @refuse_unaskable = refuse_unaskable
      end

      # The address `need_fresh(name, *supplied)` resolves under. Every
      # refusal runs before the mint, so a refused ask consumes no instance.
      def mint_address(name, supplied)
        key = key_for(name)
        refuse_supplied_instance!(key, supplied)
        refuse_need_fresh_of_non_fresh!(key)
        @refuse_unaskable.call(key)
        refuse_minter_without_mint!(key)
        coerce_minted(key, @minter.mint(key))
      end

      private

      # A fresh ask keeps no ivar, so the `@` form is refused rather than
      # stripped. The name is checked first, so the refusal prints only a
      # valid one.
      def key_for(name)
        written = name.to_s
        key = UnaddressableNeed.translate { Need.coerce(written.delete_prefix("@").to_sym) }.name
        return key unless written.start_with?("@")

        raise StageError, "#{asked_on("need_fresh(:@#{key})")}a fresh ask keeps no ivar; " \
                          "assign its answer yourself"
      end

      # The splat exists only to land here: Ruby's own arity error would snag.
      def refuse_supplied_instance!(key, supplied)
        return if supplied.empty?

        raise StageError, "#{asked_on("need_fresh(#{key.inspect}, …)")}" \
                          "a fresh ask's instance is minted; pass none"
      end

      def refuse_need_fresh_of_non_fresh!(key)
        return unless @declarations.declares_need?(key) && !@declarations.fresh_need?(key)

        named = key.inspect
        raise StageError, "#{asked_on(need_fresh_spelling(key))}#{named} is not declared fresh; " \
                          "ask need(#{named}), or declare need(#{named}, fresh: true)"
      end

      # A missing `mint` would raise NoMethodError, a StandardError that snags
      # and is retried to exhaustion; a kit defect has to escape the attempt.
      # :reek:ManualDispatch — answering `mint` is the minter's whole contract.
      def refuse_minter_without_mint!(key)
        return if @minter.respond_to?(:mint)

        raise StageError, "#{asked_on(need_fresh_spelling(key))}the outfit's minter " \
                          "(#{minter_label}) does not answer mint(name); derive an outfit with one"
      end

      # Only the coerce is guarded, so a minter's own exception propagates as
      # it raised it and never gains framework context.
      def coerce_minted(key, minted)
        refused = "the outfit's minter (#{minter_label}) minted no legal instance " \
                  "for #{need_fresh_spelling(key)}: "
        UnaddressableNeed.translate(refused) { Need.minted(key, minted) }
      end

      def asked_on(spelling) = "#{spelling} on #{@label}: "

      def need_fresh_spelling(key) = "need_fresh(#{key.inspect})"

      def minter_label = Journey.class_label(@minter.class)
    end
  end
end
