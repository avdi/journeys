# frozen_string_literal: true

module Journeys
  module Journey
    class Sweep
      # The findings as something to read: one block per class that has any,
      # the tally, and a spec skeleton for every strict finding — so the
      # answer to a report is a paste rather than a translation.
      #
      # The tally and the clean line share a slot. A report with nothing
      # strict left in it closes by saying so, whether or not `:untagged`
      # lines are still standing above: an untagged passthrough is a hint
      # about the example, not a gap in the accounting.
      # :reek:TooManyMethods — one small intention-revealing fragment per
      # facet of the report's shape, by design (the same justification
      # as the other report classes).
      # :reek:TooManyConstants — one constant per fixed fragment of the
      # report's own text (a heading, a clean line, two skeleton templates),
      # never a magic string repeated in the methods that use them.
      class Report
        HEADING = "== Journey sweep =="
        CLEAN = "Every stage, edge, and walk accounted for."
        LABEL_WIDTH = 29
        BUCKETS = { stage: "stage", edge: "edge", walk: "walk" }.freeze
        BASIC = ['it "…" do', "  expect(walk(STAGE)).to …", "end"].freeze
        # If a `type: :journey` group for this class already exists, this
        # skeleton fixes nothing pasted on top of it: a bare `traverse!`/
        # `traverse` records no trial regardless of whether it sits inside an
        # explicit `travelog :default` or the implicit one every class
        # already has. What is missing is a `walk(stage)` example per stage
        # — see the skeleton above each stage's own finding — not a second
        # copy of the group.
        MISSING_WALK_CAVEAT =
          "# If a type: :journey group already exists here, rewrite its bare traverse!/traverse\n" \
          "# calls as walk(:stage) examples instead — a new travelog :default alone records no trial.\n" \
          "# Otherwise:"
        MISSING_WALK = [
          "RSpec.describe JOURNEY_CLASS, type: :journey do",
          "  subject(:SUBJECT_NAME) { … }",
          "",
          "  travelog :default do",
          "    traverse",
          "  end",
          "end"
        ].freeze

        def initialize(findings:) = @findings = findings

        def to_s = "#{lines.join("\n")}\n"

        def tally
          strict = @findings.select(&:strict?)
          return CLEAN if strict.empty?

          "#{counted(strict, :stage)}, #{counted(strict, :edge)}, #{counted(strict, :walk)} unaccounted for."
        end

        private

        # The heading is what tells a reader this block is the sweep's own
        # report rather than one more RSpec group printed straight under the
        # last example — the empty-findings case gets it too, so "clean"
        # reads as a verdict on purpose, not a stray line nobody labeled.
        def lines
          return [HEADING, CLEAN] if @findings.empty?

          [HEADING, *spaced([blocks, [tally], skeletons])]
        end

        def blocks
          spaced(@findings.group_by(&:journey_class)
                          .map {|journey_class, found| block(journey_class, found) })
        end

        def block(journey_class, found)
          [Journey.class_label(journey_class), *found.map {|finding| entry(finding) }]
        end

        # :reek:FeatureEnvy — a line is a finding said in columns; the
        # columns are the report's and the words are the finding's.
        def entry(finding) = "  #{padded(finding.label)}#{finding.sentence}"

        def padded(label)
          label.length < LABEL_WIDTH ? label.ljust(LABEL_WIDTH) : "#{label} "
        end

        def counted(strict, bucket)
          total = strict.count {|finding| finding.tallied_as == bucket }
          "#{total} #{BUCKETS.fetch(bucket)}#{"s" unless total == 1}"
        end

        def skeletons
          spaced(@findings.select(&:strict?).map {|finding| skeleton(finding) })
        end

        def skeleton(finding)
          case finding.kind
          when :missing_walk then missing_walk_skeleton(finding)
          when :hand_waved    then hand_waved_skeleton(finding)
          when :unshaken, :unrehearsed then basic_skeleton(finding)
          else passthrough_skeleton(finding)
          end
        end

        def basic_skeleton(finding)
          BASIC.map {|line| line.sub("STAGE", finding.stage.inspect) }
        end

        def passthrough_skeleton(finding)
          ["passthrough #{finding.name.inspect} do", *indented(basic_skeleton(finding)), "end"]
        end

        def hand_waved_skeleton(finding) = ["provide(#{finding.name.inspect}) { … }"]

        def missing_walk_skeleton(finding)
          skeleton = MISSING_WALK.map {|line|
            line.sub("JOURNEY_CLASS", Journey.class_label(finding.journey_class))
              .sub("SUBJECT_NAME", subject_name(finding))
          }
          [MISSING_WALK_CAVEAT, *skeleton]
        end

        # The whole demodulized name, not a shortening: a class whose own
        # name reads as a bare English word once its modules are stripped
        # (`Billing::Charge`'s `charge`) would otherwise read as a verb.
        def subject_name(finding)
          Journey.underscore(Journey.demodulize(Journey.class_label(finding.journey_class)))
        end

        def indented(lines) = lines.map {|line| "  #{line}" }

        # Sections and blocks are separated by one blank line and never
        # bracketed by one, which is what keeps an absent section from
        # leaving a gap.
        def spaced(parts)
          parts.reject(&:empty?).inject {|all, part| all + [""] + part } || []
        end
      end
    end
  end
end
