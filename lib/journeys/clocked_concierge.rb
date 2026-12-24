# frozen_string_literal: true

module Journeys
  module Journey
    # A test concierge judges every wake by a clock it is handed rather than
    # one it owns (ADR-0040), so a bench's scouts and its standing outfit can
    # hold one clock between them and `elapse` moves them all at once.
    module ClockedConcierge
      attr_reader :clock

      def now = clock.now

      def advance(seconds = nil, to: nil) = clock.advance(seconds, to:)
    end
  end
end
