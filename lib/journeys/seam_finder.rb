# frozen_string_literal: true

require "journeys/seam_finder/source"
require "journeys/seam_finder/stage_reading"
require "journeys/seam_finder/seam"

module Journeys
  module Journey
    # Advice on whether a run of consecutive stages is a chapter worth moving
    # into an excursion of its own (docs/guide/advanced/13-decomposition.md), read off the
    # journey's source without driving it. Never lint: a long journey may be
    # long (ADR-0036).
    #
    #   SeamFinder.seam(EpisodeImport, :fetch_artwork, :charge_for_summary)
    #   SeamFinder.candidates(EpisodeImport)  # windows of 2–6 stages with no blocker
    module SeamFinder
      WINDOW_LENGTHS = (2..6)

      module_function

      def seam(journey_class, first, last)
        stages = journey_class.journey_itinerary_stages
        from, to = [first, last].map { stage_index(stages, _1, journey_class) }
        Seam.new(journey_class:, stages:, window: from..to, reaches: reaches_of(journey_class, stages))
      end

      # Every window with no blocker and at most one product, fewest inputs
      # first and, among those, longest first.
      def candidates(journey_class, lengths: WINDOW_LENGTHS)
        stages = journey_class.journey_itinerary_stages
        reaches = reaches_of(journey_class, stages)
        windows(stages.size, lengths)
          .map { Seam.new(journey_class:, stages:, window: _1, reaches:) }
          .select(&:candidate?)
          .sort_by { [_1.inputs.size, -_1.window.size] }
      end

      def reaches_of(journey_class, stages)
        source = Source.new(journey_class)
        stages.index_with { StageReading.of(source, _1) }
      end

      def windows(count, lengths)
        lengths.flat_map {|length| (0..(count - length)).map { _1..(_1 + length - 1) } }
      end

      def stage_index(stages, stage, journey_class)
        stages.index(stage.to_sym) or
          raise ArgumentError,
                "#{journey_class} has no stage #{stage.inspect}; its stages are #{stages.join(", ")}"
      end
    end
  end
end
