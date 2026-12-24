# frozen_string_literal: true

require "journeys/test_bench/provision_table"
require "journeys/test_bench/provided"
require "journeys/test_bench/ticks"
require "journeys/test_bench/fresh_provision"
require "journeys/test_bench/provide_arguments"
require "journeys/test_bench/givens"
require "journeys/test_bench/registry"
require "journeys/test_bench/provision_memos"
require "journeys/test_bench/provisions"
require "journeys/test_bench/composite_registry"
require "journeys/test_bench/accompaniment"
require "journeys/test_bench/accompaniments"
require "journeys/test_bench/companions"
require "journeys/test_bench/stand_in"
require "journeys/test_bench/crossing_query"
require "journeys/test_bench/journal"
require "journeys/test_bench/findings"
require "journeys/test_bench/handover_hint"
require "journeys/test_bench/provisioner"
require "journeys/test_bench/enactor"
require "journeys/test_bench/travelog"
require "journeys/test_bench/expectation"
require "journeys/test_bench/faults"
require "journeys/test_bench/faults/vetting"
require "journeys/test_bench/store_faults"
require "journeys/test_bench/crash"
require "journeys/test_bench/crash_point"
require "journeys/test_bench/stage_hook"
require "journeys/test_bench/crash_hook"
require "journeys/test_bench/crash_site"
require "journeys/test_bench/sequential_minter"
require "journeys/test_bench/whereabouts"
require "journeys/test_bench/scout"
require "journeys/test_bench/retrace"

module Journeys
  module Journey
    # A starting state is earned by walking: the bench is the test
    # outfit a journey class's stories are told against — a ladder
    # provisioner, an intercepting enactor, a fresh courier, the bench's
    # virtual clock, a journal listener, strict diagnostics — derived from the
    # ambient outfit, never built from nothing (ADR-0013).
    #
    # The journal and the scout are listeners like any other, so they carry the
    # isolation every observer has (ADR-0011): a defect in one is reported
    # through the quarantine funnel rather than failing the drive it was
    # recording. The bench wears production's semantics here on purpose — a
    # harness whose instruments are exempt is evidence about a harness — so a
    # crossing that never arrived is chased through the report rather than
    # through a backtrace at the raise.
    #
    # Pure Ruby; no RSpec, no Rails constant named at load time (ADR-0023).
    # Usable from a REPL:
    #
    #   bench = Journey::TestBench.new(registry: registry)
    #   scout = bench.retrace(OrderCheckout, to: :two_contested,
    #                         subject: -> { OrderCheckout.new(account_id: "u") },
    #                         passthrough: [:completion])
    #   scout.continue
    #   scout.journal.crossings(kind: :need)
    class TestBench
      # `companions:` is the registry chain a scout's companions fall back
      # to, kept apart from the needs' `registry:`, so one name may be a need
      # of one journey and a companion of another. `clock:` is the one clock
      # every scout and the standing outfit judge wakes by (ADR-0040).
      # :reek:LongParameterList — one keyword per layer a bench answers from.
      def initialize(registry:, companions: Registry.new, provisions: Provisions.new,
                     accompaniments: Accompaniments.new, posture: :strict, clock: VirtualClock.new)
        @clock = clock
        @provisions = provisions
        @registry = CompositeRegistry.new(registry, provisions)
        @companion_registry = companions
        @accompaniments = accompaniments
        @posture = posture
      end

      attr_reader :registry, :provisions, :companion_registry, :accompaniments, :clock

      # The class's own layer: this pure-Ruby API is class-keyed, so it never
      # finds a travelog declared on a child layer (`Travelogs#child`). The
      # RSpec sugar retraces through its group's layer instead
      # (`journey_bench_group_travelogs`).
      def travelogs(journey_class) = Travelogs.for(journey_class)

      # Builds the `Scout`, applies `provisions` as the scout's own (example-
      # source) overrides, opens the named seams, and runs `Retrace#call`
      # over the class's own layer (`#travelogs`).
      # `reloaded: true` reloads the target from its row once reached —
      # durable journeys only.
      # `travelog:` names which travelog is in play, defaulting to
      # `:default`; `to:` names where in it to stop — a stage of the class,
      # or a checkpoint the travelog in play lays down — left absent to
      # walk it to its end. Naming a declared travelog through `to:` instead
      # (`to: :a_merge`) also works and walks it to its end, but conflicts
      # (checked, not silently arbitrated) if `travelog:` was also given and
      # disagrees.
      # `integrated: true` (ADR-0030) governs the replay only — the journey's
      # needs and enactments run for real on the way to `to:`. Every scout
      # starts isolated and `retrace` always hands one back isolated too,
      # regardless of the replay's own posture; staying integrated past the
      # target is its own later, visible `scout.integrate!`.
      # :reek:LongParameterList — one keyword per thing a retrace may be
      # told.
      # :reek:BooleanParameter :reek:ControlParameter — `reloaded:`/
      # `integrated:` name what the scout should do.
      # :reek:FeatureEnvy — assembling the scout from its own kit is the job.
      def retrace(journey_class, subject:, to: nil, travelog: nil, provisions: {}, passthrough: [],
                  reloaded: false, integrated: false)
        scout = Scout.new(bench: self, journey_class:)
        scout.integrate! if integrated
        scout.passthrough(*passthrough)
        provisions.each {|key, value| scout.provisioner.provide(key, value, source: :example) }
        Retrace.new(scout:, travelogs: travelogs(journey_class), target: to, subject:, travelog:).call
        scout.isolate!
        scout.reload if reloaded
        scout
      end

      # The derived outfit a scout drives under: the ambient outfit's
      # own choices, with the scout's kit standing in for the seams a bench
      # exists to intercept. Never built from nothing (ADR-0013) — under
      # RSpec the ambient outfit is this same bench's own `standing_outfit`,
      # which is what keeps `provide` written outside a travelog working.
      # The minter is the scout's own sequential one, so a fresh ask's
      # number is the scout's to count: a resume, which derives this outfit
      # again from the same scout, carries on counting.
      # :reek:FeatureEnvy — deriving from a scout's own kit is the job.
      def outfit(scout)
        ambient = Journey.ambient_outfit
        ambient.with(provisioner: scout.provisioner, companions: scout.companions, enactor: scout.enactor,
                     courier: scout.courier, concierge: scout.concierge, minter: scout.minter,
                     listeners: ambient.listeners + [scout.journal, scout],
                     diagnostics: @posture)
      end

      # The outfit every journey on this bench wears until a scout dresses it:
      # provisions that raise for anything unprovided, accompaniments that
      # raise for anything unaccompanied, an enactor that intercepts
      # everything and answers a transact from those provisions, the bench's
      # clock, a sequential minter of its own, this bench's own diagnostic
      # posture. The harness asks for it once per example, so a bare
      # traversal's fresh asks count from 1 in each example. Never built from
      # nothing (ADR-0013) — derived from the given ambient outfit, defaulting
      # to the process's own.
      def standing_outfit(ambient = Journey.ambient_outfit)
        ambient.with(provisioner: @provisions, companions: @accompaniments,
                     enactor: PassthroughEnactor.new(answers: @provisions),
                     concierge: TestConcierge.new(clock: @clock), minter: SequentialMinter.new,
                     diagnostics: @posture)
      end
    end
  end
end
