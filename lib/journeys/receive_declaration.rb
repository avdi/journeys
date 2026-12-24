# frozen_string_literal: true

module Journeys
  module Journey
    # What a `receive` declaration *is* (ADR-0019): the name it is keyed on,
    # the pattern the mail it claims must match (`ANY_MAIL` when none was
    # named), and the handler block of the block form (nil when the handler is
    # the `name!` method the declaration sits over).
    #
    # A value rather than a Hash, so a reader asking for a field nothing
    # declared fails loudly instead of answering nil. Re-declaring a name
    # builds a new value with `with`; the freeze is shallow.
    ReceiveDeclaration = Data.define(:name, :matching, :handler) do
      def initialize(name:, matching: ANY_MAIL, handler: nil)
        super(name: name.to_sym, matching:, handler:)
      end

      # :reek:NilCheck — nil is how a receive over a `name!` method reads.
      # The handler is a block, or the `name!` method the macro sits over.
      def handler? = !handler.nil?
    end
  end
end
