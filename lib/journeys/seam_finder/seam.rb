# frozen_string_literal: true

module Journeys
  module Journey
    module SeamFinder
      # Why a window can't move as it stands, and the names that say where.
      Blocker = Data.define(:kind, :names) do
        def to_s = "    #{kind.to_s.tr("_", " ").ljust(16)}#{names.join(" ")}"
      end

      # A window of consecutive stages, and what it would take to move it into
      # a child journey: what goes in (instance variables an earlier stage
      # wrote, and the fields it reads), what comes out (instance variables a
      # later stage reads), what stays inside, what it reaches, and what
      # blocks the move.
      #
      # `window` is a range of indexes into `stages`; `reaches` holds every
      # stage's `StageReading::Reach`, so the stages outside the window can be
      # read against it.
      Seam = Data.define(:journey_class, :stages, :window, :reaches) do
        def inside = stages[window]

        def inputs = (ivars(read_inside - written_inside) | (read_inside & written_before)).sort + fields_read

        def product = ivars(written_inside & read_after).sort

        def local = ivars(written_inside - read_after - written_outside).sort

        def reached = gathered(inside, :reached).sort

        # In the order a reader fixes them: where the window leads out, what
        # of the parent's record it writes, how it ends the run, and what the
        # finder could not see into.
        def blockers
          {
            diversion_out:  gathered(inside, :diversions) - inside,
            field_write:    gathered(inside, :field_writes),
            ending:         gathered(inside, :endings),
            self_escape:    gathered(inside, :escapes),
            shared_write:   gathered(inside, :writes) & gathered(outside, :writes),
            dynamic_access: gathered(inside, :dynamic)
          }.reject { _2.empty? }.map { Blocker.new(kind: _1, names: _2.sort) }
        end

        # No blocker, and one product or none: more than one product usually
        # means the window is drawn in the wrong place.
        def candidate? = blockers.empty? && product.size <= 1

        def to_s = Report.new(self).to_s

        private

        def before = stages[0...window.begin]

        def after = stages[(window.end + 1)..]

        def outside = before + after

        def read_inside = gathered(inside, :reads)

        def written_inside = gathered(inside, :all_writes)

        def written_before = gathered(before, :all_writes)

        def written_outside = gathered(outside, :all_writes)

        def read_after = gathered(after, :reads)

        def fields_read = read_inside.reject { ivar?(_1) }.sort

        def gathered(names, fact) = names.map { reaches.fetch(_1).public_send(fact) }.reduce([], :|)

        def ivars(names) = names.select { ivar?(_1) }

        def ivar?(name) = name.start_with?("@")
      end

      # The plain-text report the `journeys:seams` task prints.
      class Report
        NONE = "—"
        private_constant :NONE

        def initialize(seam) = @seam = seam

        def to_s = [heading, *lines, *blocker_lines].join("\n")

        private

        def heading
          stages = @seam.inside
          "#{@seam.journey_class} #{stages.first}..#{stages.last}"
        end

        def lines
          { inputs: @seam.inputs, product: @seam.product, local: @seam.local, reaches: @seam.reached }
            .map {|label, names| line(label, names) }
        end

        def blocker_lines
          blockers = @seam.blockers.map(&:to_s)
          blockers.empty? ? ["  blockers    none"] : ["  blockers", *blockers]
        end

        def line(label, names) = "  #{label.to_s.ljust(12)}#{names.empty? ? NONE : names.join(" ")}"
      end
    end
  end
end
