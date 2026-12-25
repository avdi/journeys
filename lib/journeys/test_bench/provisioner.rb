# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # The bench's provisioner: the ordered rungs a need answers
      # through under the bench, and the parallel, narrower ladder an
      # excursion answers through (`for_excursion`).
      #
      # `for_need(need)` journals which rung answered every ask, under the
      # asked address — the direct half of the journal's record, because
      # only the provisioner knows which rung it is standing on when it
      # answers. Within each source an address's own provision answers
      # before its name's (`ProvisionTable`); a nearer source's name-level
      # provision still beats a farther source's instanced one.
      #
      # :reek:TooManyMethods — one rung per method, the provisioner protocol,
      # and the excursion/passthrough/provide surface.
      class Provisioner
        # A transact a provision answered: the answer, the rung, and the
        # provision's own address and source, so the journal can say which
        # was read.
        # `answer` is called by the enactor once the handover is filed, so a
        # provision that raises is journaled as the read it was.
        TransactAnswered = Data.define(:answer, :rung, :provision, :source) do
          def value = answer.call
        end

        # The scout's own provision sources a transact reads, nearest first,
        # and the rung each journals; the standing registry is read after them.
        TRANSACT_RUNGS = { example: :provided, travelog: :travelog }.freeze

        def initialize(scout:)
          @scout = scout
          @journal = scout.journal
          @passthrough = Set.new
          @provisions = { example: ProvisionTable.new, travelog: ProvisionTable.new }
          @cannings = {}
        end

        def for_need(need)
          strike(need)
          return via_passthrough(need) if passed_through?(need)
          example = provided(:example, need) and return resolve_provision(need, example, rung: :provided)
          travelog = provided(:travelog, need) and return resolve_provision(need, travelog, rung: :travelog)
          return via_registry(need) if @scout.registry.answers?(need)
          return via_default(need) if @scout.integrated?
          return via_archetype(need) if archetype_answers?(need)

          via_stand_in(need)
        end

        def [](key) = for_need(Need.coerce(key))

        # A transact's narrower ladder (ADR-0041): its answer rides the ledger,
        # so it is stated or it is real, never invented — no archetype, no
        # stand-in. `UNSET` means run the effect; otherwise the answer comes
        # back with the rung and the provision that gave it, for the enactor to
        # journal. The fault strikes are the enactor's, as for any handover.
        def for_transact(effect)
          return UNSET if passes_through?(effect.name)

          answered = provision_answering(effect)
          return answered if answered
          return UNSET if @scout.integrated?

          raise UnmetNeed, unmet_transact(effect)
        end

        # An excursion with nothing said about it drives: it never reaches
        # the registry, archetype, or stand-in rungs. A canned crossing still
        # journals the child's construction arguments, exactly as a driven
        # one does, so `have_excursed(...).with` reads either.
        def for_excursion(key, args: nil, kwargs: nil)
          name = key.to_sym
          return UNSET if passes_through?(name)
          return UNSET unless @cannings.key?(name)

          value = @cannings.fetch(name).call
          @journal.record(kind: :excursion, key: name, rung: :canned,
                          payload: { child: value, args:, kwargs: })
          value
        end

        def provide(key, value_or_callable, source:)
          store(key, Provided.new(value_or_callable), source:)
        end

        # A name's `FreshProvision` (ADR-0040), journaled `fresh: true` so
        # the journal tells a generator from a provision of one answer.
        def provide_fresh(key, provision, source:) = store(key, provision, source:, fresh: true)

        def provide_all(entries, source:) = entries.each {|entry| provide(*entry.for_scout, source:) }

        def can(address, callable) = @cannings[address.to_sym] = callable

        def passthrough(*names) = @passthrough.merge(names.map(&:to_sym))

        def passes_through?(name) = @passthrough.include?(name.to_sym)

        private

        # The answer the nearest provision gives a transact's address: the
        # example's, then the travelog's, then the standing registry's.
        def provision_answering(effect)
          TRANSACT_RUNGS.each do |source, rung|
            match = provided(source, effect) or next
            answer = -> { match.value.answer(effect, journey: @scout.journey) }
            return TransactAnswered.new(answer:, rung:, provision: match.address, source:)
          end
          registry_answering(effect)
        end

        def registry_answering(effect)
          registry = @scout.registry
          return unless registry.answers?(effect)

          answer = -> { registry.resolve(effect, @scout) }
          TransactAnswered.new(answer:, rung: :registry, provision: effect, source: :registry)
        end

        def unmet_transact(effect)
          "unprovided transact #{effect.reported} for #{Journey.class_label(@scout.journey_class)} — " \
            "provide its answer, or pass it through"
        end

        def faults = @scout.faults

        # Every provision answers `answer(address, journey:)`: a `Provided`
        # value or callable, or a `FreshProvision`. The journal records the
        # source it is stored at, and anything `marks` adds.
        def store(address, provision, source:, **marks)
          need = Need.coerce(address)
          @provisions.fetch(source).store(need, provision)
          @journal.record(kind: :provision, key: need, payload: { source:, **marks })
        end

        # A scripted fault strikes by the asked address; passthrough and the
        # archetype are keyed by name, so each serves every instance alike.
        def strike(need) = faults.strike(need, at: :need)

        def passed_through?(need) = passes_through?(need.name)

        def provided(source, need) = @provisions.fetch(source).match(need)

        def via_passthrough(need)
          @journal.record(kind: :need, key: need, rung: :passthrough)
          UNSET
        end

        # The crossing names the entry that answered, so the journal can tell
        # which provision an ask read.
        # A provision that raises was read all the same, so its crossing is
        # journaled on the way out, naming the class that escaped.
        def resolve_provision(need, match, rung:)
          provision = match.address
          value = answer_of(match, need) do |escaped|
            @journal.record(kind: :need, key: need, rung:, payload: { provision:, escaped: })
          end
          @journal.record(kind: :need, key: need, rung:, payload: { value:, provision: })
          value
        end

        def answer_of(match, need)
          match.value.answer(need, journey: @scout.journey)
        rescue StandardError => escaped
          yield escaped.class
          raise
        end

        def via_registry(need)
          value = @scout.registry.resolve(need, @scout)
          @journal.record(kind: :need, key: need, rung: :registry, payload: { value: })
          value
        end

        def via_default(need)
          @journal.record(kind: :need, key: need, rung: :default)
          UNSET
        end

        def via_archetype(need)
          archetype = Archetype.for(declared_as(need))
          value = archetype.is_a?(Archetype::Array) ? [] : archetype.example
          @journal.record(kind: :need, key: need, rung: :archetype, payload: { value: })
          value
        end

        def via_stand_in(need)
          @journal.record(kind: :need, key: need, rung: :stand_in, payload: declined_archetype(need))
          StandIn.new(need, journal: @journal)
        end

        # `journey_needs[key]` is only ever populated by the class macro
        # (ADR-0005): an inline `need(:x, as:)` is invisible until it runs,
        # which is why rung 5 cannot see an inline archetype on the first
        # scout — accepted, not a bug to chase. The same unreachability
        # shows up a second way on an integrated scout (ADR-0030): rung 4
        # (`via_default`) answers `UNSET` before rung 5 is ever asked, so a
        # macro need resolved at `:embark` under `retrace(integrated:
        # true)` never reaches the archetype either — the same "an
        # integrated scout defers to the default" rule stated once more, not
        # a second gap.
        def archetype_answers?(need) = archetype_exemplifies?(declared_as(need))

        # :reek:NilCheck — an undeclared archetype is no archetype, not one.
        def archetype_exemplifies?(declared) = !declared.nil? && !process_time?(declared)

        # A `Time` archetype's example is the process's own clock, which an
        # isolated spec never reads (ADR-0040, ADR-0028's amendment): the rung
        # declines it, and the stand-in's crossing records what it declined so
        # the finding can say how to state the need.
        def process_time?(declared) = declared.is_a?(Class) && declared <= Time

        def declined_archetype(need)
          declared = declared_as(need)
          process_time?(declared) ? { declined: declared } : {}
        end

        def declared_as(need) = @scout.journey.class.journey_needs[need.name]&.as
      end
    end
  end
end
