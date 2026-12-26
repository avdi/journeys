# frozen_string_literal: true

require_relative "journey_test_bench_group_travelogs"

# The group-level declarations. `provide`, `given` and `travelog`/`trip` each
# accumulate onto the group, looking up the superclass chain the same way
# RSpec's own group nesting does: a nested group's `provide` shadows what an
# ancestor group declared, and its `given` merges over an ancestor's. A
# travelog is visible, like a `let`, in the group that declares it and the
# groups nested in it, where a nested group's own travelog of that name
# shadows it.
module JourneyTestBenchGroups
  # How a refusal says what an enclosing group did with a name.
  BOUND_WITH = { provide: "provides", accompany: "accompanies" }.freeze

  # Where a group-level block that asked for an argument should look instead.
  PARAMETER_HINTS = {
    provide: "a provision computed against the journey belongs in the example or in a travelog body",
    given: "it runs in each example, so a let it reads is in reach by name"
  }.freeze

  # How a group-level `provide_fresh` calls its block: in the asking
  # example, handed what the block asks for. A fresh ask is only ever asked
  # while an example runs, so `RSpec.current_example` is there to read.
  RUN_IN_EXAMPLE = lambda do |generator, arguments|
    RSpec.current_example.example_group_instance.instance_exec(*arguments, &generator)
  end

  GIVEN_TAKES_A_BLOCK = "given at group level takes a block: given { { key: value } }, " \
                        "run in each example as a let is"

  # The group's own `subject` is a journey of its own building, which a
  # `given` would build again beside it.
  def self.subject_beside_given(call)
    "#{call}: this group declares subject, and given builds the subject; keep one of " \
      "them, or build the journey with start { … } in a travelog"
  end

  # `subject { }`, `subject(:name) { }` and `let(:subject)` each define
  # `subject` on the group that declares it; RSpec's implicit subject is
  # defined on none of them. A group's `given` defines one too, which is no
  # explicit subject until something redefines it.
  def self.explicit_subject?(group)
    group.ancestors.grep(Class).take_while { _1 < RSpec::Core::ExampleGroup }.any? do |ancestor|
      ancestor.method_defined?(:subject, false) &&
        ancestor.instance_method(:subject) != ancestor.try(:journey_bench_given_subject)
    end
  end

  # What one group has claimed: the verb it bound each name with, the
  # addresses it provides by instance, its `given` block, and the `subject`
  # that `given` defined. An instanced provide binds its name to `provide`
  # too, so an enclosing or nested `accompany` of it is refused.
  class GroupDeclarations
    def initialize
      @bindings = {}
      @addresses = Set.new
      @named = Set.new
      @fresh = Set.new
    end

    attr_reader :given_block, :given_subject

    def binds?(name) = @bindings.key?(name)

    def binding_of(name) = @bindings[name]

    def claim_name!(verb, name)
      refuse_provided_twice!(verb, name) if @fresh.include?(name)
      @named << name
      @bindings[name] = verb
    end

    # A name-level `provide_fresh`, whose registry entry would replace this
    # group's other name-level answer for the name, or be replaced by one.
    def claim_fresh!(name)
      refuse_provided_twice!(:provide_fresh, name) if @named.include?(name) || @fresh.include?(name)
      @fresh << name
      @bindings[name] = :provide
    end

    def claim_address!(need)
      refuse_claimed_address!(need)
      @addresses << need
      @bindings[need.name] ||= :provide
    end

    def claim_given!(block)
      refuse_second_given!
      @given_block = block
    end

    # The `subject` method this group's `given` defined; the first one recorded stays.
    def record_given_subject(subject_method)
      return if @given_subject

      @given_subject = subject_method
    end

    private

    def refuse_provided_twice!(verb, name)
      quoted = name.inspect
      raise ArgumentError, "#{verb}(#{quoted}): this group already provides #{quoted}; keep one"
    end

    # The registry would silently replace this group's earlier entry.
    def refuse_claimed_address!(need)
      return unless @addresses.include?(need)

      raise ArgumentError, "#{need.reported_call(:provide)} is already provided by this group"
    end

    def refuse_second_given!
      return unless @given_block

      raise ArgumentError, "given is already declared by this group; put every default in its one block"
    end
  end

  # This group's own registry layer — created once, on first group-scope
  # `provide`.
  def journey_bench_registry
    @journey_bench_registry ||= journey_bench_parent_registry.child
  end

  # One verb, three scopes: at group level, `provide(:name) { … }`
  # or `provide(name: value, …)` is `let(name) { … }` plus this group's
  # registry answering `:name` with that same memoized value. The one
  # declaration covers both readers — the example's bare `name` and the
  # journey's own need — so a nested context's `let(:name)` override is what
  # the registry answers with too. Answers at ladder rung 4 (`:registry`):
  # outranked by an example's or a travelog's own `provide`, outranking the
  # need's own default. Lazy — nothing is journaled until a need actually
  # reads it, so an example in the group that never reaches the need is not
  # a `:provision_unread` finding.
  #
  # `provide(:name, id) { … }` answers that one instance (ADR-0038), ahead of
  # this layer's `:name`. No `let` can be named for an instance, so it
  # defines none: its block runs in the example that reads it, once per
  # example. Its instance is a literal; an id held by a `let` doesn't exist
  # yet when the group body loads, so it is provided in a `before`.
  #
  # No journey is passed to a group-scope block, by construction: at
  # group-declaration time no journey exists. A pairs value is built once,
  # when the group body loads, and shared by every example in the group —
  # prefer the block form for anything with identity or state.
  def provide(*address, **pairs, &block)
    if address.empty?
      needs = journey_bench_pair_needs(pairs)
      journey_bench_refuse_pairs_with_block!(needs.first) if block
      return journey_bench_stand_pairs(needs, pairs.values)
    end

    need = Journeys::Journey::Need.coerce(*address)
    journey_bench_refuse_address_with_pairs! if pairs.any?
    journey_bench_refuse_unanswered_provide!(need) unless block
    need.instance ? journey_bench_stand_instance(need, &block) : journey_bench_stand(need.name, &block)
  end

  # `provide_fresh(:name) { … }` at group level (ADR-0040): this group's
  # registry layer answers every fresh ask of `:name` by running the block
  # in the asking example, as a group's `provide` block runs, but anew at
  # each ask rather than once as a `let` is. It defines no `let`. The block
  # receives the minted instance when it takes a positional parameter, as
  # an example's does. An example's or a travelog's own provision outranks
  # it, and a nested group's provision of the name shadows it.
  def provide_fresh(*address, **pairs, &generator)
    fresh = Journeys::Journey::TestBench::FreshProvision
    need = fresh.need_for(address, pairs, generator, journey_class: described_class)
    name = need.name
    journey_bench_refuse_harness_name!(:provide_fresh, name)
    journey_bench_refuse_other_binding!(:provide, name, call: journey_bench_call(:provide_fresh, name))
    journey_bench_refuse_declared!(:provide_fresh, name, as: :journey_companions)
    journey_bench_declarations.claim_fresh!(name)
    journey_bench_ensure_generated!(:default)
    journey_bench_registry.register_provision(need, fresh.new(generator, run: RUN_IN_EXAMPLE))
    name
  end

  # `accompany` is `provide`'s twin for companions (ADR-0037), in the same
  # three scopes: at group level, `accompany(:name) { … }` or
  # `accompany(name: value, …)` is `let(name) { … }` plus this group's
  # companion registry answering `:name` with that same memoized value, so
  # the example's bare `name` is the fake the journey travels with.
  # Outranked by an example's or a travelog's own `accompany`, outranking the
  # application's standing companions. Lazy, as a group's `provide` is: an
  # example that never reads the companion is no `:accompany_unread`.
  def accompany(*names, **pairs, &block)
    Journeys::Journey::TestBench::Accompaniment.from(names, pairs, block).map do |accompaniment|
      journey_bench_accompaniment(accompaniment)
    end
  end

  # `given { { recipient: name } }`: this group's constructor defaults, read
  # in each example that builds a journey from them, at most once, as a `let`
  # is, and merged over an enclosing group's. The subject is the journey they
  # build. A travelog body's `given` and a retrace call's `given:` merge over
  # them. It never stands beside an explicit `subject`, in this group or any
  # group it nests in or encloses: refused here when that `subject` came
  # first, and in each example when it came after.
  def given(**pairs, &block)
    raise ArgumentError, GIVEN_TAKES_A_BLOCK if pairs.any? || !block

    journey_bench_refuse_block_with_parameters!(block, verb: :given)
    journey_bench_refuse_explicit_subject!
    journey_bench_declarations.claim_given!(block)
    subject { journey_bench_group_given_journey }
    journey_bench_declarations.record_given_subject(instance_method(:subject))
    before { journey_bench_refuse_subject_beside_given!("given { … }") }

    journey_bench_ensure_generated!(:default)
  end

  # `travelog :name do … end` — a bodied root, walked to `:finished`.
  # `travelog :name, ends_at: :stage do … end` — a bodied root ending at a stage.
  # `travelog :name, from: :parent, at: :point do … end` — a branch: replays
  #   :parent to :point (a stage, or a checkpoint :parent lays down), then
  #   runs its own body from there.
  # `travelog :name, at: :stage, snapshot: { … }` — a literal starting state
  #   no scout reaches; a root that ends where it parks, so it takes no
  #   `from:`, `ends_at:` or body.
  # Declaring one generates its whole-trip example in this group unless one
  # is already there (`travelog :default`, declared on the class's own layer
  # by the first group describing the class, replaces the implicit one;
  # both are `:default`, so only one generated example exists).
  # :reek:ControlParameter — `snapshot:` is what tells the two forms apart.
  def travelog(name, from: nil, at: nil, ends_at: nil, snapshot: nil, &body)
    if snapshot
      journey_bench_refuse_snapshot_without_at!(name) unless at
      journey_bench_refuse_snapshot_extras!(name, from:, ends_at:, body:)
    end
    journey_bench_ensure_generated!(:default)
    if snapshot.nil?
      journey_bench_travelogs.layer_declaring(name)
        .declare(name, from:, at:, ends_at:, &(journey_bench_wrap_body(body) if body))
    else
      declare_snapshot_travelog(name, at:, snapshot:)
    end
    journey_bench_ensure_generated!(name)
    name.to_sym
  end

  # `trip :name do |run| ... end` replaces the generated example's assertion.
  # Stored by name and read back at **example run time** (`GroupTravelogs#trip_for`,
  # called from inside the generated example's own body), so a `trip`
  # written anywhere in the file — before or after its `travelog` — is seen:
  # the whole file loads before any example runs. It applies to the travelog
  # `:name` its group sees, never to a nested group's own `:name`.
  def trip(name, &block) = journey_bench_travelogs.record_trip(name, block)

  # The group macro. `passthrough :name do ... end` (kind looked up on the
  # journey class for the failure message) or `passthrough need: :name do
  # ... end` (kind named); either tags every example inside with
  # `passthrough:`/`integration:` metadata, read back by the example-level
  # `retrace` sugar to open the seam at drive time.
  def passthrough(*short, need: nil, enact: nil, excursion: nil, &body)
    journey_bench_ensure_generated!(:default)
    name = journey_bench_passthrough_name(short, need:, enact:, excursion:)
    journey_bench_refuse_second_passthrough!
    describe("passthrough #{name.inspect}", passthrough: name, integration: name, &body)
  end

  # This group's own companion registry layer, created on first group-scope
  # `accompany`.
  def journey_bench_companion_registry
    @journey_bench_companion_registry ||= journey_bench_parent_companion_registry.child
  end

  # @private — the verb, `:provide` or `:accompany`, that this group or the
  # nearest enclosing group bound the name with, or nil. Both verbs define a
  # `let`, so a nested group binding the name with the other verb would
  # answer that verb's registry from the enclosing group's value.
  def journey_bench_binding_of(name)
    key = name.to_sym
    declarations = journey_bench_declarations
    return declarations.binding_of(key) if declarations.binds?(key)

    journey_bench_enclosing_group&.journey_bench_binding_of(key)
  end

  # @private
  def journey_bench_ensure_generated!(name)
    key = name.to_sym
    journey_bench_define_generated_example(key) if journey_bench_travelogs.claim_generated(key)
  end

  # @private — this group's travelogs, over the enclosing bench group's.
  def journey_bench_travelogs
    @journey_bench_travelogs ||= GroupTravelogs.new(
      group: self, enclosing: journey_bench_enclosing_group&.journey_bench_travelogs
    )
  end

  # @private — the group this one nests in, when it is a bench group too;
  # nil for a top-level group, and for one nested in a group without the bench.
  def journey_bench_enclosing_group = (superclass if superclass.is_a?(JourneyTestBenchGroups))

  # @private — this group's `given` blocks and every enclosing group's,
  # outermost first.
  def journey_bench_given_blocks
    own = journey_bench_declarations.given_block
    inherited = journey_bench_enclosing_group&.journey_bench_given_blocks || []
    [*inherited, *own]
  end

  # @private — the `subject` this group's `given` defined, or nil.
  def journey_bench_given_subject = journey_bench_declarations.given_subject

  private

  # A name-level group `provide`: a `let`, and this group's registry
  # answering the name through it.
  def journey_bench_stand(name, &factory)
    journey_bench_refuse_block_with_parameters!(factory)
    journey_bench_refuse_binding!(:provide, name)
    journey_bench_refuse_declared!(:provide, name, as: :journey_companions)
    journey_bench_bind(:provide, name, journey_bench_registry, &factory)
  end

  # A group-scope `provide(:name, id) { … }`. It defines no `let`, so a
  # same-group `let(:name)` beside it is fine; the registry answers the
  # address through `journey_bench_instanced_provision` in the example that
  # asks.
  def journey_bench_stand_instance(need, &factory)
    call = need.reported_call(:provide)
    name = need.name
    journey_bench_refuse_block_with_parameters!(factory)
    journey_bench_refuse_other_binding!(:provide, name, call:)
    journey_bench_refuse_declared!(:provide, name, as: :journey_companions, call:)
    journey_bench_declarations.claim_address!(need)
    journey_bench_answer(journey_bench_registry, need) { journey_bench_instanced_provision(need, factory) }
    need
  end

  def journey_bench_refuse_block_with_parameters!(factory, verb: :provide)
    return if factory.arity.zero?

    raise ArgumentError, "a group-level #{verb} block takes no arguments; #{PARAMETER_HINTS.fetch(verb)}"
  end

  def journey_bench_refuse_explicit_subject!
    return unless JourneyTestBenchGroups.explicit_subject?(self)

    raise ArgumentError, JourneyTestBenchGroups.subject_beside_given("given { … }")
  end

  # A pair names every instance of its key, so a key written as an address
  # is refused.
  def journey_bench_pair_needs(pairs)
    if pairs.empty?
      raise ArgumentError, "provide at group level takes a name, an address, or pairs (got no arguments)"
    end

    pairs.keys.map {|key| journey_bench_pair_need(key) }
  end

  def journey_bench_stand_pairs(needs, values)
    needs.zip(values).map {|need, value| journey_bench_stand(need.name) { value } }
  end

  # :reek:FeatureEnvy — a refusal is worded from the address it refuses.
  def journey_bench_pair_need(key)
    need = Journeys::Journey::Need.coerce(key.to_s)
    return need unless need.instance

    raise ArgumentError, "a provide pair names every instance of its key; " \
                         "provide one instance with #{need.reported_call(:provide)} { … }"
  end

  # :reek:FeatureEnvy — a refusal is worded from the address it refuses.
  def journey_bench_refuse_pairs_with_block!(need)
    call = need.reported_call(:provide)
    raise ArgumentError, "provide at group level takes pairs or a block, not both: " \
                         "#{call} { … } or provide(#{need.name}: value)"
  end

  def journey_bench_refuse_address_with_pairs!
    raise ArgumentError, "provide(…) at group level takes a name, an address, or pairs, not both; " \
                         "give each its own provide"
  end

  # :reek:FeatureEnvy — a refusal is worded from the address it refuses.
  def journey_bench_refuse_unanswered_provide!(need)
    call = need.reported_call(:provide)
    block_form = "#{call} { … }"
    hint = if need.instance then "a block: #{block_form}"
           else "a block or a value: #{block_form} or provide(#{need.name}: value)"
           end
    raise ArgumentError, "#{call} at group level takes #{hint}"
  end

  # The group-scope `accompany` of one name, its arguments already checked.
  def journey_bench_accompaniment(accompaniment)
    name = accompaniment.key
    journey_bench_refuse_binding!(:accompany, name)
    journey_bench_refuse_declared!(:accompany, name, as: :journey_needs)
    journey_bench_bind(:accompany, name, journey_bench_companion_registry, &accompaniment.factory)
  end

  # What every name-level group `provide` and `accompany` shares, once its
  # verb's own refusals have passed: define the `let`, and have the verb's
  # registry layer answer `:name` through that same memoized method.
  def journey_bench_bind(verb, name, registry, &)
    key = name.to_sym
    journey_bench_declarations.claim_name!(verb, key)
    let(key, &)
    journey_bench_answer(registry, key) { __send__(key) }
    key
  end

  # Ensure the generated `:default` example exists, and have `registry`
  # answer `key` with `answer`, run in the example that asks.
  def journey_bench_answer(registry, key, &answer)
    journey_bench_ensure_generated!(:default)
    registry.register(key) { RSpec.current_example.example_group_instance.instance_exec(&answer) }
  end

  def journey_bench_declarations = @journey_bench_declarations ||= GroupDeclarations.new

  # A declaration named like one of the harness's own example verbs
  # (`clock`, `journal`, `elapse`, `post`, …) would define a `let` hiding it.
  # `:clock` says what the spec's clock is for, since a time need is the
  # likeliest thing to be named that.
  def journey_bench_refuse_harness_name!(verb, name)
    key = name.to_sym
    return unless JourneyTestBench.method_defined?(key)

    call = journey_bench_call(verb, key)
    if key == :clock
      raise ArgumentError, "#{call}: :clock is the spec's clock; name it for what it is, e.g. :time_checked"
    end

    raise ArgumentError,
          "#{call}: #{key.inspect} is a name the harness itself defines; name it for what it is"
  end

  # `let` would silently replace a same-group `let`/`def` of the same name, and
  # a leftover pass-through (`provide(:x) { x }`) would then recurse through
  # the memo wrapper to SystemStackError — so refuse at declaration instead.
  # `(false)` looks only at this group's own methods: an ancestor's `let` is a
  # legitimate thing to shadow. An enclosing group's `provide` or `accompany`
  # of the name under the other verb is not: the nested `let` would answer
  # the other verb's registry too.
  def journey_bench_refuse_binding!(verb, name)
    journey_bench_refuse_harness_name!(verb, name)
    journey_bench_refuse_own_definition!(verb, name)
    journey_bench_refuse_other_binding!(verb, name)
  end

  def journey_bench_refuse_own_definition!(verb, name)
    own = instance_methods(false) + private_instance_methods(false)
    return unless own.include?(name.to_sym)

    raise ArgumentError,
          "#{verb}(#{name.inspect}) defines `#{name}` itself; remove this group's own `let`/`def #{name}`"
  end

  # :reek:NilCheck — no enclosing group bound the name.
  # :reek:ControlParameter — an enclosing group binding the name with this
  # same verb is the one binding that is no conflict.
  def journey_bench_refuse_other_binding!(verb, name, call: journey_bench_call(verb, name))
    other = journey_bench_binding_of(name)
    return if other.nil? || other == verb

    raise ArgumentError, "#{call}: an enclosing group #{BOUND_WITH.fetch(other)} #{name.inspect}; " \
                         "a name is provided or accompanied, never both"
  end

  # The name-level call a refusal names: `provide(:x)`, `accompany(:x)`.
  def journey_bench_call(verb, name) = "#{verb}(#{name.to_sym.inspect})"

  # A need is provided and a companion accompanied (ADR-0037), so a group
  # binding the described class's need with `accompany`, or its companion
  # with `provide`, would answer a registry its journey never reads.
  # :reek:ManualDispatch — a class that is no journey declares nothing.
  def journey_bench_refuse_declared!(verb, name, as:, call: journey_bench_call(verb, name))
    key = name.to_sym
    return unless described_class.respond_to?(as) && described_class.public_send(as).key?(key)

    kind, fix = as == :journey_needs ? %w[need provide] : %w[companion accompany]
    raise ArgumentError, "#{call}: #{key.inspect} is a #{kind} of #{described_class}; #{fix} it"
  end

  # A travelog body is written lexically inside the group, so a plain Proc
  # keeps the group **class** as its receiver — RSpec's own guard refuses
  # `traverse`/`provide`/etc. called that way. `Retrace#run_link` calls the
  # body with the scout and nothing else, so the harness re-homes it: a body
  # only ever runs during a retrace, inside the example driving it, and runs
  # `instance_exec`'d in that example's instance — which is what makes the
  # `let`s and helpers of the example retracing it the cast.
  def journey_bench_wrap_body(body)
    lambda do |scout|
      RSpec.current_example.example_group_instance.__send__(:journey_bench_run_travelog_body, scout, body)
    end
  end

  def journey_bench_refuse_snapshot_without_at!(name)
    raise ArgumentError,
          "travelog #{name.inspect} declares snapshot: without at:; name the stage the literal " \
          "starting state parks on"
  end

  # A snapshot travelog is a literal starting state: it parks at `at:` and
  # ends there, so from:, ends_at: and a body have nowhere to go.
  def journey_bench_refuse_snapshot_extras!(name, from:, ends_at:, body:)
    return unless from || ends_at || body

    raise ArgumentError,
          "travelog #{name.inspect}: a snapshot travelog is a root that parks where it stands; " \
          "it takes no from:, ends_at: or body"
  end

  def journey_bench_parent_registry
    journey_bench_enclosing_group&.journey_bench_registry || JourneyTestBenchSupport.base_registry
  end

  def journey_bench_parent_companion_registry
    journey_bench_enclosing_group&.journey_bench_companion_registry ||
      JourneyTestBenchSupport.base_companion_registry
  end

  # :reek:FeatureEnvy — unwrapping the snapshot form's own channels
  # (`attributes:`/`error:`/`failed:` alongside the member pairs) is the job.
  def declare_snapshot_travelog(name, at:, snapshot:)
    attributes = snapshot[:attributes] || {}
    error = snapshot[:error]
    failed = snapshot[:failed] || false
    members = snapshot.except(:attributes, :error, :failed)
    journey_bench_travelogs.layer_declaring(name)
      .declare_snapshot(name, at:, members:, attributes:, error:, failed:)
  end

  # Findings raised inside a generated example report through the sweep and
  # never fail it — the generated example's own contract is the
  # `Retrace` chain reaching where the story said it would; `trip`, when
  # given, runs after that as the example's own assertion.
  # rubocop:disable RSpec/NoExpectationExample -- the `Retrace` contract
  # check inside `retrace` is the assertion; a `trip` adds its own.
  # Integrated (ADR-0030): this is the one generated example that stands in
  # for ADR-0028's "bare retrace proves the whole pipeline stands up end to
  # end" case — a smoke test of the whole default travelog, distinct from
  # whatever hand-written, deliberately isolated examples share its group
  # (a `passthrough :name` block's own tests still call `retrace` themselves,
  # unaffected by this one's posture).
  def journey_bench_define_generated_example(name)
    it("retraces #{name.inspect} to its end", :generated, travelog: name) do
      run = retrace(travelog: name, integrated: true)
      trip = self.class.journey_bench_travelogs.trip_for(name)
      instance_exec(run, current_scout, &trip) if trip
    end
  end
  # rubocop:enable RSpec/NoExpectationExample

  # :reek:FeatureEnvy — reading the caller's own short/named spelling apart
  # is the whole job.
  # :reek:ControlParameter — `need:`/`enact:`/`excursion:` are the same
  # keyword said three ways, for the failure message's wording only.
  def journey_bench_passthrough_name(short, need:, enact:, excursion:)
    named = need || enact || excursion
    return named.to_sym if named
    raise ArgumentError, "`passthrough` takes exactly one of a bare name, need:, enact: or excursion:" unless
      short.size == 1

    short.first.to_sym
  end

  def journey_bench_refuse_second_passthrough!
    open = metadata[:passthrough]
    return unless open

    raise ArgumentError, "one seam at a time; #{open.inspect} is already open in this group"
  end
end
