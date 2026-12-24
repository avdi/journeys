# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # What an unfired instanced fault's finding adds when its name was
      # handed over as an enactment: how those handovers were addressed, so
      # the example can script the instance that was crossed. Empty for a
      # bare fault, and for a name no handover crossed.
      #
      # Instances print through `Address#reported`, so a String one is
      # described by its length.
      class HandoverHint
        LISTED_INSTANCES = 3

        def initialize(finding, journal)
          @finding = finding
          @journal = journal
        end

        def to_s
          return "" unless @finding.instance && handed_over.any?

          "; #{@finding.key.inspect} was handed over #{how_addressed}"
        end

        private

        def handed_over = @handed_over ||= @journal.enacted(@finding.key).map(&:exact_key).uniq

        def instanced = @instanced ||= handed_over.select(&:instance)

        def how_addressed = instanced.empty? ? "by name only, with no instance" : "as #{listed}#{unlisted}"

        def listed = instanced.first(LISTED_INSTANCES).map(&:reported).join(", ")

        def unlisted
          count = instanced.size - LISTED_INSTANCES
          count.positive? ? " and #{count} more" : ""
        end
      end
    end
  end
end
