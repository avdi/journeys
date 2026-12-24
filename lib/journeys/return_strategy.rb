# frozen_string_literal: true

module Journeys
  module Journey
    # `on_error: :return` — trouble as the call's value, so a stage body reads
    # the good and the bad path in one `case … in` instead of splitting its flow
    # across a `rescue` (ADR-0014).
    module ReturnStrategy
      def self.call(subject) = subject
    end
  end
end
