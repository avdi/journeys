# frozen_string_literal: true

module Journeys
  module Journey
    class Sweep
      # What one journey class declares itself to be: every stage on its
      # itinerary including the system ones, the companions it declares
      # (inventory only; no finding reads them), the reads each stage
      # resolves, and the edges it hands work over.
      #
      # **Reads are observed.** A need is asked by whichever stage reads it,
      # and an inline `need(:x) { … }` in a stage body is not declared
      # anywhere at all, so the only record of either is the suite watching
      # one resolve. Each belongs to the stage that resolves it, which is
      # where the bench has to open the seam.
      #
      # **Default sources** are a need running another need's block, keyed to
      # the need that declares it: inventory only. `NeedDefaults` follows the
      # chain to its last link; one ending at a need the class does not
      # declare, in a cycle, or at a need with no block of its own names no
      # source.
      Chart = Data.define(:journey_class, :itinerary, :companions,
                          :reads, :enactments, :excursions, :default_sources) do
        def self.of(journey_class, inline_reads: [])
          new(journey_class:,
              itinerary: itinerary_of(journey_class),
              companions: journey_class.journey_companions.keys,
              reads: reads_of(inline_reads),
              enactments: journey_class.journey_enactments.keys,
              excursions: journey_class.journey_excursions.keys,
              default_sources: default_sources_of(journey_class))
        end

        # The plan as a class states it, without building one: a journey needs
        # its constructor's arguments to exist, and the sweep has none to give.
        private_class_method def self.itinerary_of(journey_class)
          [:embark, *journey_class.journey_itinerary_stages, :arrive]
        end

        private_class_method def self.reads_of(inline_reads)
          inline_reads
            .map {|read| [read.stage, read.name] }
            .group_by(&:first)
            .transform_values {|pairs| pairs.map(&:last).uniq }
        end

        # A sharer is credited only when its source has a block of its own
        # to prove.
        private_class_method def self.default_sources_of(journey_class)
          defaults = journey_class.journey_declarations.need_defaults
          journey_class.journey_needs.each_key.filter_map {|name|
            source = defaults.block_source_of(name)
            [name, source] if source
          }.to_h
        end
      end
    end
  end
end
