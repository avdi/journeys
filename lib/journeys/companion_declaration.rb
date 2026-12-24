# frozen_string_literal: true

module Journeys
  module Journey
    # What a `companion` declaration *is* (ADR-0037): the name it is keyed on,
    # whether it may go unanswered, the default block that answers when the
    # outfit does not, and the `CompanionSurface` of the calls the journey
    # makes on it (ADR-0044).
    #
    # A value rather than a Hash, so a reader asking for a field nothing
    # declared fails loudly instead of answering nil. The freeze is shallow:
    # `block` is held as given.
    CompanionDeclaration = Data.define(:name, :optional, :block, :surface) do
      # :reek:BooleanParameter — `optional` is a recorded fact the constructor
      # defaults, not a flag that steers what it does.
      def initialize(name:, surface:, optional: false, block: nil)
        super(name: name.to_sym, optional:, block:, surface:)
      end
    end
  end
end
