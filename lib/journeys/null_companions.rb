# frozen_string_literal: true

module Journeys
  module Journey
    # The production companions: they answer nothing, so every companion runs
    # its own declared block (ADR-0037). `UNSET` is Journey's private
    # "unanswered" sentinel, reachable here by lexical nesting.
    class NullCompanions
      def [](_name) = UNSET
    end
  end
end
