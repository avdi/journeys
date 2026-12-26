# frozen_string_literal: true

module Journeys
  module Journey
    class Sweep
      # One class's chart, diffed against what the suite walked. Every
      # question it asks is answerable from names alone, which is what lets
      # the whole accounting run from a file written weeks ago.
      #
      # An edge nobody passed through is reported at the stage the suite saw
      # it cross — the stage that would have to open the seam. An edge the
      # suite never saw cross at all has no stage to name and is reported
      # against the class.
      # :reek:TooManyMethods — one method per kind of finding, and one
      # question per kind of thing a walk can answer; naming fewer would only
      # ask a reader to unpick two diffs from one method.
      class Accounting
        def initialize(chart:, record:)
          @chart = chart
          @record = record
          @trials = record.trials_of(chart.journey_class)
          @shared_reads, @unshared_reads = unproven_reads.partition {|_stage, name| shared_default?(name) }
        end

        def findings
          unshaken_stages + unrehearsed_stages + unopened_reads + unopened_enactments + unopened_excursions +
            hand_waved + untagged + missing_walk + shared_defaults
        end

        private

        def unshaken_stages
          walked = @trials.map(&:stage)
          (@chart.itinerary - walked).map {|stage| found(:unshaken, stage:) }
        end

        # A stage whose every trial had a seam open has no account of its own
        # logic — only of the defaults behind it. A trial with nothing passed
        # through is the one that answers "what does this stage do", and a
        # stage that has never had one is not verified, however many
        # passthrough groups stand under it.
        def unrehearsed_stages
          rehearsed = @trials.select {|trial| trial.passthrough.empty? }.map(&:stage)
          (@chart.itinerary & @trials.map(&:stage)).uniq
            .reject {|stage| rehearsed.include?(stage) }
            .map {|stage| found(:unrehearsed, stage:) }
        end

        def unopened_reads
          @unshared_reads.map {|stage, name| found(:unopened_read, stage:, name:) }
        end

        # A sharer has no block of its own to prove (ADR-0040 §3); its
        # source's block is proven where it is declared, so the read is
        # inventory rather than a gap.
        def shared_defaults
          @shared_reads.map {|stage, name| found(:shared_default, stage:, name:, source: source_of(name)) }
        end

        # Every read no trial at its stage passed through, as `[stage, name]`.
        def unproven_reads
          @chart.reads.flat_map {|stage, names|
            names.reject {|name| passed_through_at?(stage, name) }.map {|name| [stage, name] }
          }
        end

        def shared_default?(name) = @chart.default_sources.key?(name)

        def source_of(name) = @chart.default_sources.fetch(name)

        def unopened_enactments
          @chart.enactments
            .reject {|name| passed_through?(name) }
            .map {|name| found(:unopened_enactment, stage: enacted_at(name), name:) }
        end

        def unopened_excursions
          @chart.excursions
            .reject {|name| passed_through?(name) }
            .map {|name| found(:unopened_excursion, stage: excursed_at(name), name:) }
        end

        # A stage whose every trial met a stand-in or archetype for the same
        # need has never had its own real answer exercised — the
        # intersection (not union) of each trial's own hand-waved needs,
        # since one trial answering a need for real is enough to clear it.
        def hand_waved
          trials_by_stage.flat_map {|stage, trials_here|
            trials_here.map(&:hand_waved).inject(:&).to_a.map {|name| found(:hand_waved, stage:, name:) }
          }
        end

        # Not strict: a hint that an integration example opened its
        # seam in the body rather than the static tag `--tag integration`
        # can see, never a gap in the accounting.
        def untagged
          @record.untested_seams_of(@chart.journey_class)
            .select {|seam| seam.kind == :untagged_passthrough }
            .map {|seam| [seam.stage, seam.name] }.uniq
            .map {|stage, name| found(:untagged, stage:, name:) }
        end

        def missing_walk
          return [] if @record.fully_walked?(@chart.journey_class)

          [found(:missing_walk)]
        end

        def trials_by_stage = @trials.group_by(&:stage)

        def trials_at(stage) = @trials.select {|trial| trial.stage == stage }

        def passed_through_at?(stage, name)
          trials_at(stage).any? {|trial| trial.passthrough.include?(name) }
        end

        def passed_through?(name) = @trials.any? {|trial| trial.passthrough.include?(name) }

        def enacted_at(name)
          @record.enacted_in(@chart.journey_class).find {|crossing| crossing.name == name }&.stage
        end

        def excursed_at(name)
          @record.excursed_in(@chart.journey_class).find {|crossing| crossing.name == name }&.stage
        end

        def found(kind, stage: nil, name: nil, source: nil)
          Finding.new(journey_class: @chart.journey_class, kind:, stage:, name:, source:)
        end
      end
    end
  end
end
