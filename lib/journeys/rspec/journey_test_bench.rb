# frozen_string_literal: true

require_relative "journey_test_bench_qualifiers"
require_relative "journey_test_bench_group_travelogs"
require_relative "journey_test_bench_groups"
require_relative "journey_test_bench_findings"
require_relative "journey_test_bench_matchers"

# The RSpec-facing layer of the test bench (split by concern: `_groups`,
# `_findings`, `_matchers`, `_qualifiers`, `_group_travelogs`, `_fakes`): sugar over `Journey::TestBench`
# (`lib/journey/test_bench/`) for `type: :journey` groups. On top of the
# plain-Ruby harness underneath, it adds group-level declarations (`provide`,
# `accompany`, `given`, `travelog`, `trip`, `passthrough`, `subject`), example-level verbs
# (`retrace`, `walk`, and in a travelog body `given` and `start`, among others),
# generated whole-trip examples, and the matchers that read a scout's journal
# — the vocabulary a spec author actually writes against.
#
# An application supplies its own standing answers, per-example setup, and
# telemetry reader through `JourneyTestBenchSupport.configure`/`.before_each`/
# `.telemetry_events` — see those below — before the first `type: :journey`
# example runs.
#
# The `RSpec.configure` block at the bottom of this file installs the one kit
# every `type: :journey` example relies on — `current_bench.standing_outfit`,
# via `Journey.outfitted` — before the example runs; `TestBench#outfit` then
# derives a scout's own kit from that same ambient outfit once a scout actually
# starts driving, deep inside the example body.
module JourneyTestBenchSupport
  # An application declares its standing answers once, at load time: needs
  # through `register`, companions through `companion`.
  #
  #   JourneyTestBenchSupport.configure do |bench|
  #     bench.register(:note_repository) { MyApp::Fakes::NoteRepository.new }
  #     bench.companion(:transcriber) { MyApp::Fakes::Transcriber.new }
  #   end
  #
  # These are the answers every `type: :journey` group gets for free; a
  # group's own `provide` or `accompany` shadows them. `configure` may run
  # more than once — each call adds to the same registries, the same way
  # multiple `RSpec.configure` blocks layer onto one config. A name belongs
  # to one registry: registering it as both a need and a companion is
  # refused, since a bare reader could not say which answer it wants.
  def self.configure
    yield Standing.new(registry:, companion_registry:)
    @configured = true
  end

  # What `configure` yields: the two standing registries, one verb each.
  # The needs registry's other readers answer as they did when `configure`
  # yielded the registry itself.
  class Standing
    def initialize(registry:, companion_registry:)
      @registry = registry
      @companion_registry = companion_registry
    end

    delegate :answers?, :resolve, :child, to: :@registry

    def register(name, &)
      refuse_second_registry(name, @companion_registry, taken_as: "companion", wanted_as: "need")
      @registry.register(name, &)
    end

    def companion(name, &)
      refuse_second_registry(name, @registry, taken_as: "need", wanted_as: "companion")
      @companion_registry.register(name, &)
    end

    private

    def refuse_second_registry(name, other, taken_as:, wanted_as:)
      return unless other.answers?(name)

      raise ArgumentError,
            ":#{name} is already a standing #{taken_as}; it cannot also be a standing #{wanted_as}"
    end
  end

  # The per-example setup an application needs done before a `type: :journey`
  # example builds its own kit — a host global a fake stands in for
  # (telemetry, say) that must already be reset before the example's own
  # `before` blocks and its `provide`s run. Declared separately from
  # `configure`: a standing answer is data a need resolves against, on
  # demand; this is an imperative step that must happen, every time, whether
  # or not anything ends up needing it.
  #
  #   JourneyTestBenchSupport.before_each { MyApp.telemetry = MyApp::Fakes::TelemetryAdapter.new }
  def self.before_each(&block) = before_each_hooks << block

  # @private — run by this file's own `RSpec.configure` block, once per
  # `type: :journey` example.
  def self.run_before_each_hooks = before_each_hooks.each(&:call)

  # An application declares, once, how `have_emitted` reads back what a
  # journey's own `emit` sent — a framework file cannot name where an
  # application keeps its telemetry, the same reason `configure`/
  # `before_each` exist instead of a constant this file would otherwise name
  # directly:
  #
  #   JourneyTestBenchSupport.telemetry_events(envelope: MyApp::Telemetry::ENVELOPE_KEYS) do |name|
  #     MyApp.telemetry.events_named(name)
  #   end
  #
  # `envelope:` names the attributes the application's own `emit` adds to
  # every event, which `have_emitted(...).with` leaves out of its exact
  # comparison unless the expectation names them.
  def self.telemetry_events(envelope: [], &reader)
    @telemetry_envelope = envelope
    @telemetry_events_reader = reader
  end

  # @private — what `HaveEmittedMatcher#with` leaves out.
  def self.telemetry_envelope = @telemetry_envelope || []

  # @private — `HaveEmittedMatcher`'s own read.
  def self.telemetry_events_named(name)
    unless @telemetry_events_reader
      raise "JourneyTestBenchSupport.telemetry_events was never called. An application using " \
            "have_emitted must declare how to read its own telemetry events once, at load time " \
            "(see this file's header)."
    end

    @telemetry_events_reader.call(name)
  end

  # The standing answers every file's own registry (a group-level `provide`)
  # shadows. One process-wide instance — `Registry#resolve` memoizes per
  # **scout** and per asked address, not per registry, so sharing this root
  # across every file never leaks a fake between examples. Raises rather
  # than handing back an empty registry: an application that never called
  # `.configure` should fail here, plainly, not several stages deep into
  # whichever example first needs a standing answer that was never declared.
  def self.base_registry
    assert_configured!
    registry
  end

  # The standing companions every group's `accompany` shadows; process-wide
  # for the same reason, and raising for the same reason.
  def self.base_companion_registry
    assert_configured!
    companion_registry
  end

  private_class_method def self.assert_configured!
    return if @configured

    raise "JourneyTestBenchSupport.configure was never called. An application running " \
          "type: :journey specs must declare its standing answers once, at load time " \
          "(see this file's header) — required early enough in spec/rails_helper.rb " \
          "that it runs before any type: :journey example."
  end

  private_class_method def self.registry = @registry ||= Journeys::Journey::TestBench::Registry.new

  private_class_method def self.companion_registry
    @companion_registry ||= Journeys::Journey::TestBench::Registry.new
  end

  private_class_method def self.before_each_hooks = @before_each_hooks ||= []

  # The args a travelog body's block receives, by its own arity: none,
  # the journey, or the journey and the scout. The journey is nil while a
  # bodied root has yet to start: `Retrace` starts it lazily, on the body's
  # first verb that needs one.
  def self.body_args(body, run, scout)
    case body.arity.abs
    when 0 then []
    when 1 then [run]
    else [run, scout]
    end
  end

  # Where the bench reports what it walked. `journey_sweep.rb` installs
  # `JourneySweep` at suite start; with nothing installed yet (e.g. a single
  # file run in isolation before that hook fires — shouldn't happen under
  # normal `rspec` invocation, but costs nothing to guard) the bench reports
  # to nobody.
  NULL_SWEEP = Module.new do
    def self.record_trial(**) = nil
    def self.record_default_walk(_klass) = nil
    def self.record_seam(**) = nil
  end

  def self.sweep = @sweep || NULL_SWEEP

  def self.sweep=(sweep)
    @sweep = sweep
  end
end

# The example-level verbs, plus the sugar readers (`journal`,
# `current_scout`, a bare reader per registry name); the failure appendix and
# findings posture live in `JourneyTestBenchFindings`.
# Every verb here is receiverless inside a travelog body too, since a body
# runs `instance_exec`'d in the example.
# :reek:TooManyMethods — one method per verb this module declares, plus the
# sugar readers and the machinery that threads them onto `current_scout`.
module JourneyTestBench
  include JourneyTestBenchFindings

  GIVEN_OUTSIDE_A_BODY = "given in an example is spelled " \
                         "retrace(given: { … }) or walk(:stage, given: { … }); " \
                         "a bare given belongs in a travelog body"

  # One `TestBench` per example, the group's registry layer composed over
  # the example's own `TestBench::Provisions` fallback, and the group's
  # companion registry layer beside it. `:default` is the
  # one travelog name every file's `retrace(:default, ...)` may say without
  # declaring it; the class's own travelog layer answers it, declared or
  # not, so it needs no vivifying here.
  def current_bench
    @current_bench ||= Journeys::Journey::TestBench.new(
      registry: journey_bench_group_registry,
      companions: journey_bench_group_companion_registry,
      provisions: Journeys::Journey::TestBench::Provisions.new(journey: -> { subject }),
      accompaniments: Journeys::Journey::TestBench::Accompaniments.new,
      posture: journey_bench_posture
    )
  end

  # `:strict`, unless the example or its group is tagged with another posture
  # (`posture: :development`), for a spec about how a posture reports.
  def journey_bench_posture = RSpec.current_example.metadata.fetch(:posture, :strict)

  # The scout the example's verbs act on. Lazily created on first touch — a
  # bare reader access before any `retrace` (`note_repository.store(...)`,
  # for example) still resolves through the scout that `retrace` goes
  # on to drive, because `Registry#resolve` memoizes by scout identity and
  # this is that scout.
  #
  # Inside a travelog body (`journey_bench_run_travelog_body` below),
  # `@journey_bench_active_scout` overrides this — the scout `Retrace` is
  # driving that body against — so every receiverless verb still reaches the
  # right object.
  def current_scout = @journey_bench_active_scout || (@current_scout ||= journey_bench_new_scout)

  delegate :journal, to: :current_scout

  # The journal of a scout this example retraced, by the journey it left
  # standing — reachable after a second `retrace` replaces `current_scout`.
  def scout_of(journey) = journey_bench_scouts_by_journey.fetch(journey.object_id)

  # Non-raising counterpart the matchers below use to fall back cleanly for
  # a journey no scout of this example ever retraced.
  def journey_bench_scout_for(journey) = journey_bench_scouts_by_journey[journey.object_id]

  # A travelog body's own `start` builds the journey itself, so it is
  # refused once a `given` holds keywords for the build it replaces.
  def start(journey = nil, &)
    journey_bench_refuse_start_beside_given!(current_scout)
    current_scout.start(journey, &)
  end

  # `given key: value` in a travelog body: constructor keywords for the
  # journey this body's walk builds, merged over the body's earlier ones and
  # under the retrace call's own `given:`. Only before the walk starts.
  def given(**pairs)
    scout = @journey_bench_active_scout or raise ArgumentError, GIVEN_OUTSIDE_A_BODY
    # Input refusals come before context refusals, so a malformed given is
    # named as malformed even where its context would refuse it too; #take
    # vets again at its own boundary.
    Journeys::Journey::TestBench::Givens.vet(pairs, journey_class: described_class, call: "given")
    journey_bench_refuse_subject_beside_given!("given")
    journey_bench_refuse_given_once_walking!(scout, pairs.keys)
    journey_bench_givens_for(scout).take(pairs, source: :travelog)
    nil
  end

  # Writes onto both the scout `retrace` is about to drive (or already has)
  # and the bench's own standing `Provisions`, so an example that
  # never calls `retrace` — a bare traversal, or a `before` block that runs
  # ahead of any scout — still resolves exactly as a scout's own would.
  def provide(*address, **pairs, &)
    current_bench.provisions.provide(*address, **pairs, &)
    current_scout.provide(*address, **pairs, &)
  end

  # `provide_fresh(:x) { … }` (ADR-0040): a block run at every fresh ask of
  # `:x`, handed the minted instance when it takes a positional parameter,
  # written onto the same two places `provide` writes. Refused for a need
  # the described class asks once per address.
  def provide_fresh(*address, **pairs, &generator)
    fresh = Journeys::Journey::TestBench::FreshProvision
    need = fresh.need_for(address, pairs, generator, journey_class: described_class)
    provision = fresh.new(generator)
    current_scout.provide_fresh(need, provision)
    current_bench.provisions.provide_fresh(need, provision)
  end

  # `provide_fresh(:x, &ticks(from: t, every: 300))` answers t, t + 300,
  # t + 600, … one tick per fresh ask.
  def ticks(from:, every:) = Journeys::Journey::TestBench::Ticks.new(from:, every:)

  # `provide`'s twin for companions, written onto the same two places: the
  # scout's own companions, at the example's or the travelog body's rung,
  # and the bench's accompaniments a bare traversal reads. An example's
  # `accompany` belongs to the scout it was written on, so a second `retrace`
  # starts without it.
  def accompany(*names, **pairs, &)
    current_bench.accompaniments.accompany(*names, **pairs, &)
    current_scout.accompany(*names, **pairs, &)
  end

  # `passthrough :name` called in an example body, before `retrace`: opens
  # the seam and journals an **additional**, `untagged: true` crossing on top
  # of the scout's own plain one — the static spellings (metadata, the group
  # macro) never journal this, since they are already visible to `--tag`.
  def passthrough(*names)
    opened = current_scout.passthrough(*names)
    opened.each do |name|
      current_scout.journal.record(kind: :passthrough, key: name, payload: { untagged: true })
    end
    opened
  end

  # `to:` defaults to `nil` here, not `current_scout.journey.journey_handle`
  # directly: that read would run before `Scout#post` gets a chance to lazily
  # start a bodied root's journey, and `Scout#post` already falls back to the
  # same `journey_handle` itself once a journey is certain to exist.
  def post(mail, to: nil) = current_scout.post(mail, to:)

  # The example's one clock (ADR-0040): the bench's, which every scout's
  # concierge and the standing outfit's judge wakes by. It starts at
  # `VirtualClock::EPOCH`; `elapse` is the one verb that moves it, before any
  # `retrace` as readily as after.
  delegate :clock, to: :current_bench

  def elapse(seconds = nil, to: nil) = clock.advance(seconds, to:)

  # The block passes through as itself, so a default label names the
  # example's own line.
  def meanwhile(label = nil, &) = current_scout.meanwhile(label, &)

  def traverse(to: nil, through: nil) = current_scout.traverse(to:, through:)

  delegate :continue, to: :current_scout

  delegate :checkpoint, to: :current_scout

  # Cans an excursion "answered without driving" — which, depending on
  # the excursion's own form, is one of two different mechanisms underneath:
  # a bare/class-form excursion (a synthesized address) is answered through
  # `for_excursion`/`can`; a **named** one (`excurse(:name) { … }`, the
  # sketch's own example) is sugar for `need(:name) { … }` and is answered
  # like any other need — through `provide` — never reaching `for_excursion`
  # at all (`Excursion#named_form`). This sugar writes both, so canning one
  # verb works regardless of which form the target excursion happens to use.
  def excurse(address, &)
    current_scout.can(address, &)
    current_scout.provide(address, &)
  end

  # Arms a fault on the scout `retrace` handed back, or, in a travelog body,
  # on the scout the replay is driving; see chapter 16's `fail_at`.
  # `*instance` keeps a nil instance apart from none, so `Address.coerce` refuses it.
  # `after: :body` faults the stage `name` at its exit.
  # :reek:BooleanParameter — `once:`/`after_effect:` are the verb's vocabulary.
  # :reek:LongParameterList — one keyword per option the verb takes.
  def fail_at(name, *instance, with:, once: false, after_effect: false, after: nil)
    journey_bench_assert_fault_after_retrace!(name, *instance)
    current_scout.fail_at(name, *instance, with:, once:, after_effect:, after:)
  end

  # The reloaded journey is a new object, registered with its scout the way
  # `retrace` registers the journey it hands back, so `scout_of` and every
  # matcher read it.
  def reload
    current_scout.reload.tap { journey_bench_remember_scout!(current_scout) }
  end

  # `Scout#crash_in`, whose `resume` is this `reload`: the journey it finds is
  # registered with its scout, for `scout_of` and every matcher.
  def crash_in(stage, after: nil) = current_scout.crash_in(stage, after:, resumer: method(:reload))

  # `retrace(to: nil, travelog: nil, reloaded: false, integrated: false, given: nil)`:
  #
  #   retrace                              # the whole :default travelog
  #   retrace to: :download                # :default, stopped at a stage
  #   retrace to: :two_contested           # :default, stopped at a checkpoint it lays down
  #   retrace travelog: :a_merge           # a named travelog, whole
  #   retrace travelog: :a_merge, to: :ready_to_apply
  #
  # `travelog:` names which travelog is in play (`:default` when absent).
  # `to:` is a declared travelog's name (walk it to its end), a stage, or a
  # checkpoint the travelog in play lays down; a name that is none of these
  # is found out by walking: the retrace fails once the walk ends without
  # it, naming the class's stages. Left absent, `to:` walks the travelog in
  # play to its end. A checkpoint another travelog lays down is reached by
  # naming that travelog through `travelog:` (ADR-0030).
  #
  # - `integrated: true` (ADR-0030) runs the replay itself against real
  #   collaborators. The scout this hands back is always isolated regardless
  #   — continuing integrated past the target is its own later
  #   `current_scout.integrate!`.
  # - `given: { key: value }` builds the journey from those constructor
  #   keywords, merged over what the travelog body gave. With no `given`
  #   from the call or the body, the walk starts `subject`.
  #
  # Every static `passthrough:`/`integration:` tag on the current example is
  # opened on the scout before it drives. A second `retrace` in one example
  # replaces `current_scout`; the replaced scout's journal stays reachable
  # through `scout_of`.
  # :reek:BooleanParameter :reek:ControlParameter — `to:`/`reloaded:`/
  # `integrated:` name what the sugar should do once the scout stands at its
  # target, the same shape `TestBench#retrace` itself takes.
  def retrace(to: nil, travelog: nil, reloaded: false, integrated: false, given: nil)
    scout = journey_bench_scout_for_retrace
    replay = Journeys::Journey::TestBench::Retrace.new(
      scout:, travelogs: journey_bench_group_travelogs, target: to, travelog:,
      subject: -> { journey_bench_journey_for(scout) }
    )
    if given.nil?
      journey_bench_drive_retrace(scout, replay, integrated:)
    else
      journey_bench_with_call_given!(scout, given, replay:) do
        journey_bench_drive_retrace(scout, replay, integrated:)
      end
    end
    scout.isolate!
    scout.reload if reloaded
    journey_bench_remember_scout!(scout)
    scout.journey
  end

  # Runs exactly `stage` — `retrace(to: stage, ...)`, then one
  # `continue(expect:)` — and returns the journey. See chapter 16's `walk`.
  # :reek:BooleanParameter — `integrated:`/`reloaded:` forward to `retrace`.
  def walk(stage, travelog: nil, expect: nil, integrated: false, reloaded: false, given: nil)
    stage = journey_bench_walkable_stage(stage)
    journey_bench_assert_no_travelog_named!(stage)
    retrace(to: stage, travelog:, integrated:, reloaded:, given:)
    current_scout.continue(expect:)
  end

  # A registry-backed reader for any name the file's own layers, an ancestor
  # group's, or the spec-support base layers answer — every group-scope
  # `provide` and `accompany` and every standing answer, each a reader over
  # whatever rung answered. Resolved through `current_scout`'s own identity,
  # so the object an example configures is the one the journey goes on to
  # read.
  # :reek:ManualDispatch — a registry name is exactly what nothing else here
  # already answers to.
  def method_missing(name, *args, **kwargs, &block)
    registry = journey_bench_reader_registry(name)
    return super unless args.empty? && kwargs.empty? && !block && registry

    registry.resolve(name, current_scout)
  end

  # :reek:BooleanParameter — `include_private` is `respond_to_missing?`'s own
  # signature (`Kernel#respond_to?`'s second argument).
  def respond_to_missing?(name, include_private = false)
    !journey_bench_reader_registry(name).nil? || super
  end

  private

  # Some suites tag `type: :journey` on the individual `it` rather than on
  # the enclosing `describe` — `config.extend JourneyTestBenchGroups,
  # type: :journey` only ever reaches a *group* carrying that metadata
  # itself, so a group that only tags individual examples this way never
  # gets `journey_bench_registry`. Such a group also never called a
  # group-scope `provide`/`travelog`/`passthrough` (those are class-body
  # macros, unreachable without the extend), so it has no group-specific
  # layer to add — falling straight to the spec-support base layer is
  # exactly what `journey_bench_parent_registry` would produce for it
  # anyway.
  def journey_bench_group_registry
    group = self.class
    return group.journey_bench_registry if group.is_a?(JourneyTestBenchGroups)

    JourneyTestBenchSupport.base_registry
  end

  # The travelogs this example's group sees: its own, and every enclosing
  # group's, over the class's own.
  def journey_bench_group_travelogs
    group = self.class
    return group.journey_bench_travelogs.layer(described_class) if group.is_a?(JourneyTestBenchGroups)

    Journeys::Journey::TestBench::Travelogs.for(described_class)
  end

  def journey_bench_group_companion_registry
    group = self.class
    return group.journey_bench_companion_registry if group.is_a?(JourneyTestBenchGroups)

    JourneyTestBenchSupport.base_companion_registry
  end

  # The registry a bare reader resolves through. A name both answer is read
  # as a companion only where the described class declares it one, since
  # the standing registries share names while a journey's names migrate.
  def journey_bench_reader_registry(name)
    needs = current_bench.registry
    companions = current_bench.companion_registry
    needed = needs.answers?(name)
    return companions if companions.answers?(name) && (journey_bench_companion?(name) || !needed)

    needs if needed
  end

  # :reek:ManualDispatch — a described class that is no journey declares no
  # companions.
  def journey_bench_companion?(name)
    described_class.respond_to?(:journey_companions) && described_class.journey_companions.key?(name.to_sym)
  end

  def journey_bench_new_scout
    scout = Journeys::Journey::TestBench::Scout.new(bench: current_bench, journey_class: described_class)
    journey_bench_scouts << scout
    scout
  end

  # A group-scope `provide(:name, id) { … }`'s value, computed in this
  # example so its block reads the example's `let`s, and kept for the
  # example, as a `let` would be: every scout here gets the one value.
  def journey_bench_instanced_provision(need, factory)
    provisions = @journey_bench_instanced_provisions ||= {}
    provisions.fetch(need) { provisions[need] = instance_exec(&factory) }
  end

  # `journey_bench_wrap_body` calls back into this for every travelog body —
  # the block may take zero, one (`|run|`) or two (`|run, scout|`)
  # parameters; `run` is `scout.journey`, nil until a bodied root has started.
  def journey_bench_run_travelog_body(scout, body)
    previous = @journey_bench_active_scout
    @journey_bench_active_scout = scout
    instance_exec(*JourneyTestBenchSupport.body_args(body, scout.journey, scout), &body)
  ensure
    @journey_bench_active_scout = previous
  end

  # One `Givens` per scout, by identity.
  def journey_bench_givens = @journey_bench_givens ||= {}.compare_by_identity

  def journey_bench_givens_for(scout)
    journey_bench_givens[scout] ||= Journeys::Journey::TestBench::Givens.new(
      journey_class: described_class,
      defaults: -> { journey_bench_group_given }
    )
  end

  # The subject a group's `given` defines.
  def journey_bench_group_given_journey = described_class.new(**journey_bench_group_given)

  # The defaults of this example's group's `given` blocks and its enclosing
  # groups', the scope `let` resolves through: each block run in this
  # example and the nearer merged over the outer, kept for the example as a
  # `let` would be.
  def journey_bench_group_given
    return @journey_bench_group_given if defined?(@journey_bench_group_given)

    @journey_bench_group_given = journey_bench_refusing_given_reentry { journey_bench_read_group_given }
  end

  # A block that reads `subject` asks for the journey it is building.
  def journey_bench_refusing_given_reentry
    reading = @journey_bench_reading_group_given
    raise ArgumentError, "given { … } reads subject, which it builds" if reading

    @journey_bench_reading_group_given = true
    yield
  ensure
    @journey_bench_reading_group_given = reading
  end

  # A group tagged `type: :journey` only on its examples never got
  # `JourneyTestBenchGroups`, so it declares no `given`.
  def journey_bench_read_group_given
    group = self.class
    return {} unless group.is_a?(JourneyTestBenchGroups)

    group.journey_bench_given_blocks.reduce({}) {|defaults, block|
      defaults.merge(journey_bench_vetted_defaults(block))
    }
  end

  def journey_bench_vetted_defaults(block)
    pairs = instance_exec(&block)
    Journeys::Journey::TestBench::Givens.vet_nonempty(
      pairs, journey_class: described_class, call: "given { … }"
    )
    pairs
  end

  # The journey a scout's walk starts: built from its givens when a travelog
  # body or the retrace call gave any, else the example's `subject`.
  def journey_bench_journey_for(scout)
    givens = journey_bench_givens[scout]
    givens&.overridden? ? givens.build : subject
  end

  def journey_bench_drive_retrace(scout, replay, integrated:)
    scout.integrate! if integrated
    journey_bench_open_tagged_passthroughs!(scout)
    replay.call
  end

  def journey_bench_with_call_given!(scout, given, replay:)
    journey_bench_givens_for(scout).with(given, source: :example) do
      journey_bench_refuse_subject_beside_given!("retrace(given:)")
      journey_bench_refuse_given_to_snapshot!(replay)
      yield
    end
  end

  # A snapshot root parks a journey of its own, so a given would reach no
  # build. Refused before the walk, from the travelog `Retrace` would walk.
  def journey_bench_refuse_given_to_snapshot!(replay)
    root = replay.root_travelog
    if root.snapshot
      refusal = "retrace(given: …) would build nothing: travelog #{root.name.inspect} parks a snapshot, " \
                "which supplies its own journey"
      raise ArgumentError, refusal
    end
  end

  # A walk has begun once its journey has started or it has reached a
  # checkpoint: what it walked so far was walked without these keywords.
  def journey_bench_refuse_given_once_walking!(scout, keys)
    return unless scout.started? || scout.journal.crossings(kind: :checkpoint).any?

    keys = keys.map(&:inspect).join(", ")
    refusal = "given must come before the walk starts; given (#{keys}) came after the walk " \
              "had already started"
    raise ArgumentError, refusal
  end

  def journey_bench_refuse_start_beside_given!(scout)
    givens = journey_bench_givens[scout]
    if givens&.overridden?
      keys = givens.overridden_keys.map(&:inspect).join(", ")
      journey_class_name = Journeys::Journey.class_label(described_class)
      refusal = "start builds #{journey_class_name}'s journey itself, " \
                "so given (#{keys}) has nothing to merge into; drop the given or the start"
      raise ArgumentError, refusal
    end
  end

  def journey_bench_refuse_subject_beside_given!(call)
    return unless JourneyTestBenchGroups.explicit_subject?(self.class)

    raise ArgumentError, JourneyTestBenchGroups.subject_beside_given(call)
  end

  # The first `retrace` reuses `current_scout` if nothing has driven it yet —
  # which is how a bare registry reader touched before any `retrace`
  # (`note_repository.store(...)`, called before `retrace`) shares identity
  # with the scout the journey is about to run under. Every later `retrace`
  # replaces it with a fresh scout.
  def journey_bench_scout_for_retrace
    return current_scout unless current_scout.journey

    journey_bench_new_scout
  end

  # The stage `walk` names, as a symbol. Read from the class, never
  # `current_scout` or `subject`, so a refused `walk` leaves the lazily
  # created scout for the next verb to reuse. A checkpoint is no stage:
  # `continue` after reaching one would run whichever stage the cursor stands
  # on, not the one `walk` was named.
  def journey_bench_walkable_stage(name)
    stage = name.try(:to_sym)
    stages = described_class.journey_declarations.declared_stage_names
    unless stages.include?(stage)
      raise ArgumentError,
            "walk runs one stage; #{name.inspect} is not a stage of #{described_class} " \
            "(it declares #{stages.inspect}). To stop at a checkpoint or a " \
            "travelog's end, retrace(travelog:, to:) and then continue"
    end

    stage
  end

  # `retrace(to:)` resolves a travelog in sight ahead of a stage of the same
  # name, so `walk` would run that whole travelog instead. Reads the
  # travelogs this example's group sees, never `current_scout`, for the same
  # reason as above.
  def journey_bench_assert_no_travelog_named!(stage)
    return unless journey_bench_group_travelogs.declared?(stage)

    stage_label = stage.inspect
    raise ArgumentError,
          "walk(#{stage_label}): travelog #{stage_label} shares its name with a stage of " \
          "#{described_class}, and a travelog name wins over a stage name; rename the travelog"
  end

  def journey_bench_scouts = @journey_bench_scouts ||= []

  # A fault armed before `retrace` would fire during the replay, on the way
  # to the target rather than in the story under test.
  def journey_bench_assert_fault_after_retrace!(name, *instance)
    return if @journey_bench_active_scout || current_scout.started?

    address = Journeys::Journey::Address.coerce(name, *instance)
    raise ArgumentError, "#{address.reported_call(:fail_at)} arms the scout retrace hands back; call it " \
                         "after retrace — armed before, it would fire on the way to the target"
  end

  # Keyed on `object_id`, not the journey itself: a durable journey hashes on
  # its `id`, and the id arrives only once its first write lodges the run —
  # a key computed before that write would no longer find its entry once the
  # run is lodged. `object_id` is stable for the object's whole lifetime,
  # lodged or not.
  def journey_bench_scouts_by_journey = @journey_bench_scouts_by_journey ||= {}

  def journey_bench_remember_scout!(scout)
    @current_scout = scout
    journey_bench_scouts_by_journey[scout.journey.object_id] = scout
  end

  def journey_bench_open_tagged_passthroughs!(scout)
    Array(journey_bench_tagged_passthrough_names).each {|name| scout.passthrough(name) }
  end

  # :reek:NilCheck — no static tag at all means no seam to open; a genuine,
  # distinct case alongside the hash/array/bare-symbol spellings.
  def journey_bench_tagged_passthrough_names
    tag = RSpec.current_example&.metadata&.fetch(:passthrough, nil)
    case tag
    when nil then []
    when Hash then [tag.fetch(:need) { tag.fetch(:enact) { tag.fetch(:excursion) } }]
    when Array then tag
    else [tag]
    end
  end

end

RSpec.configure do |config|
  config.include JourneyTestBenchMatchers::Emission
  config.extend JourneyTestBenchGroups, type: :journey
  config.include JourneyTestBench, type: :journey
  config.include JourneyTestBenchMatchers, type: :journey

  # The kit every `type: :journey` example relies on: raise-on-
  # unprovided provisions, an intercepting enactor, the bench's clock (which
  # the framework's stamps read too), and the harness's own diagnostic
  # posture (ADR-0011) — a spec is exactly where an opinion about the
  # machinery should stop the world rather than warn. Asked for once per
  # example, so its sequential minter counts from 1 in each.
  config.around(type: :journey) do |example|
    Journeys::Journey.clocked(current_bench.clock.method(:now)) do
      Journeys::Journey.outfitted(current_bench.standing_outfit) { example.run }
    end
  end

  # The static spellings (`it "...", passthrough: :name`) additionally
  # tag `integration:`, the same as the group macro, so `--tag integration`
  # sees every spelling but the in-body one — untagged on purpose, and not
  # advisable to rely on for finding it.
  config.define_derived_metadata(type: :journey) do |metadata|
    tag = metadata[:passthrough]
    metadata[:integration] = tag.is_a?(Hash) ? tag.values.first : tag if tag && !metadata.key?(:integration)
  end

  # An application's own `before_each` declarations (see this file's
  # header) — the telemetry reset a fake stands in for is the live example:
  # a file's own `before { Podhost.telemetry = my_fake }`, set directly
  # rather than through this hook, runs after this one and is meant to win.
  config.before(type: :journey) { JourneyTestBenchSupport.run_before_each_hooks }

  # The passthrough guarantee and the findings posture run only once the
  # example's own body is known to have passed, so neither ever replaces a
  # genuine assertion failure. Either can still raise here, though — a
  # finding is exactly a `Diagnostics.complain(mode: :raise)` — and the
  # appendix belongs on whichever exception is the one that actually failed
  # this example, wherever it came from: the example body itself, or this
  # hook's own later checks.
  config.after(type: :journey) do |example|
    if example.exception
      journey_bench_append_failure_appendix!(example.exception)
    else
      begin
        journey_bench_run_passthrough_guarantee!
        journey_bench_run_findings_posture!(example)
        journey_bench_report_to_sweep!(example)
      rescue StandardError, Journeys::Journey::StageError => e
        # A finding is `Diagnostics.complain(mode: :raise)` — a `Complaint`,
        # in the `StageError` family (never `StandardError`) so no business
        # `rescue` mistakes it for the business going wrong; this rescue is
        # the harness's own, not a stage's, so both families belong here.
        journey_bench_append_failure_appendix!(e)
        raise
      end
    end
  end
end
