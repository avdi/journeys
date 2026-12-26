# frozen_string_literal: true

module Journeys
  module Journey
    class Sweep
      # Reading a record back from a JSON file and reading one the suite just
      # built are the same job: keys and names arrive as either Strings or
      # Symbols and leave in one shape.
      module Taking
        module_function

        def fields(source) = source.to_h.transform_keys(&:to_sym)

        def names(source) = Array(source).map(&:to_sym)
      end

      # One shut-mode stage commit of a bench walk — a trial is only
      # recorded once the walk stopped rehearsing and started telling its
      # story. `passthrough` is the seams open when the stage committed;
      # `hand_waved` is the needs that stage met with a stand-in or an
      # archetype rather than a real answer; `generated` marks a trial driven
      # by the harness's own auto-generated `:default` example rather than
      # an author's own.
      Trial = Data.define(:journey_class, :stage, :passthrough, :outcome, :generated, :hand_waved) do
        def self.from(source)
          taken = Taking.fields(source)
          new(journey_class: taken[:journey_class].to_s,
              stage: taken[:stage]&.to_sym,
              passthrough: Taking.names(taken[:passthrough]),
              outcome: taken[:outcome]&.to_sym,
              generated: !!taken[:generated],
              hand_waved: Taking.names(taken[:hand_waved]))
        end
      end

      # An edge seen crossing somewhere: an inline read resolved in a stage
      # body, an effect handed over, or a child driven by an excursion.
      # Nothing declares any of the three, so a suite watching them happen
      # is the only place the sweep can learn they exist and which stage
      # owns them.
      Crossing = Data.define(:journey_class, :stage, :name) do
        def self.from(source)
          taken = Taking.fields(source)
          new(journey_class: taken[:journey_class].to_s,
              stage: taken[:stage]&.to_sym, name: taken[:name]&.to_sym)
        end
      end

      # A finding the journal already computes, reported from every
      # example — not only the generated ones — so the sweep sees a warn-
      # level finding (`archetype_answered`, `untagged_passthrough`) that a
      # human-written example didn't fail on, alongside the ones a
      # generated example's own findings posture never raises at all.
      Seam = Data.define(:journey_class, :stage, :kind, :name, :generated) do
        def self.from(source)
          taken = Taking.fields(source)
          new(journey_class: taken[:journey_class].to_s,
              stage: taken[:stage]&.to_sym, kind: taken[:kind]&.to_sym,
              name: taken[:name]&.to_sym, generated: !!taken[:generated])
        end
      end

      # What a suite walked, said in class names, stage names and member
      # keys — never a value, because this is what gets written to a file.
      Record = Data.define(:trials, :full_walks, :inline_reads, :enacted, :excursed, :untested_seams) do
        def self.none
          new(trials: [], full_walks: [], inline_reads: [], enacted: [], excursed: [], untested_seams: [])
        end

        def self.from(source)
          return source if source.is_a?(self)

          taken = Taking.fields(source)
          new(trials: Array(taken[:trials]).map {|trial| Trial.from(trial) },
              full_walks: Array(taken[:full_walks]).map(&:to_s),
              inline_reads: crossings(taken[:inline_reads]),
              enacted: crossings(taken[:enacted]),
              excursed: crossings(taken[:excursed]),
              untested_seams: seams(taken[:untested_seams]))
        end

        private_class_method def self.crossings(source)
          Array(source).map {|crossing| Crossing.from(crossing) }
        end

        private_class_method def self.seams(source) = Array(source).map {|seam| Seam.from(seam) }

        def trials_of(klass) = filtered(trials, klass)

        def fully_walked?(klass) = full_walks.include?(klass.to_s)

        def inline_reads_of(klass) = filtered(inline_reads, klass)

        def enacted_in(klass) = filtered(enacted, klass)

        def excursed_in(klass) = filtered(excursed, klass)

        def untested_seams_of(klass) = filtered(untested_seams, klass)

        # Whether this run recorded anything at all for this class — the
        # narrower question a partial run needs answered before it charts a
        # class, since "nothing walked" and "nothing here even ran" are not
        # the same finding, and only a whole-suite run can tell them apart
        # any other way.
        def touched?(klass)
          named = klass.to_s
          full_walks.include?(named) || [trials, inline_reads, enacted, excursed, untested_seams]
            .any? {|list| list.any? {|item| item.journey_class == named } }
        end

        private

        def filtered(list, klass)
          named = klass.to_s
          list.select {|item| item.journey_class == named }
        end
      end
    end
  end
end
