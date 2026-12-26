# frozen_string_literal: true

module Journeys
  module Journey
    class Sweep
      # One thing the atlas cannot account for: a stage no trial walked, an
      # edge whose production default nobody let run, a class nobody walked
      # end to end, a stage every trial only ever hand-waved past, or a
      # passthrough opened without the static tag that would have made it
      # visible to `--tag integration`. Or one thing it accounts for
      # elsewhere: a read of a need running another need's default block,
      # which names that block's `source`.
      #
      # `strict?`/`tallied_as` are one fact, not two: every kind but
      # `:untagged` and `:shared_default` counts toward the tally and refuses
      # a strict run. Those two are reported and never enforced: `:untagged`
      # is a hint worth reading, `:shared_default` inventory, and neither is
      # a gap in the accounting.
      Finding = Data.define(:journey_class, :stage, :kind, :name, :source) do
        # rubocop:disable Lint/ConstantDefinitionInBlock -- these belong to
        # Finding itself, not to a method; Data.define's block is a class
        # body, the same shape the rest of this file's constants keep.
        TALLIED_AS = { unshaken: :stage, unrehearsed: :stage, unopened_read: :edge,
                       unopened_enactment: :edge, unopened_excursion: :edge,
                       hand_waved: :edge, missing_walk: :walk,
                       untagged: nil, shared_default: nil }.freeze

        # The English noun a `:sentence`/skeleton uses for each of the
        # "never passed through" kinds — distinct from the internal kind
        # name so the report reads `read :x`, not `unopened_read :x`.
        NOUNS = { unopened_read: "read", unopened_enactment: "enactment",
                  unopened_excursion: "excursion" }.freeze
        # rubocop:enable Lint/ConstantDefinitionInBlock

        def initialize(journey_class:, kind:, stage: nil, name: nil, source: nil) = super

        def tallied_as = TALLIED_AS.fetch(kind)

        # :reek:NilCheck — `tallied_as` answering `nil` is exactly the
        # uncounted kinds; nothing richer than a nil check tells them apart.
        def strict? = !tallied_as.nil?

        # A finding about the whole class rather than one stage stands at
        # `(whole)`, which is the column the report reads.
        def label = stage ? stage.inspect : "(whole)"

        # :reek:DuplicateMethodCall — `name.inspect` said once per branch
        # that names it; each says its own sentence.
        def sentence
          case kind
          when :unshaken     then "no trial walked this stage"
          when :unrehearsed  then "no trial outside a passthrough group"
          when :missing_walk then "the :default walk did not reach its end"
          when :hand_waved   then "every trial met a stand-in or archetype for #{name.inspect}"
          when :untagged     then "passed #{name.inspect} through in an example body; " \
                                  "tag it passthrough: #{name.inspect}"
          when :shared_default then "reads #{name.inspect} through #{source.inspect}'s default, " \
                                    "proven where #{source.inspect} is declared"
          else "#{NOUNS.fetch(kind)} #{name.inspect} never passed through"
          end
        end
      end
    end
  end
end
