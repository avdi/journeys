# frozen_string_literal: true

module Journeys
  module Journey
    # The class-side DSL: every macro a journey class declares itself with. It
    # stays a mixin under ADR-0025 because a macro has to run in the declaring
    # class's own context — what it *declares* is a `Declarations`, what it
    # *authors* is a `Fabricator`, and what is left here is parsing a
    # declaration's arguments and handing them over.
    #
    # Long by nature: it is one method per keyword of the language a journey
    # class is written in, and splitting the surface would only ask a reader to
    # look in two places for one vocabulary.
    # :reek:DataClump — (name, inline) is the argument pair every macro takes;
    # naming it would be a wrapper around a signature the DSL already spells.
    # :reek:TooManyMethods — one method per keyword of the DSL.
    # rubocop:disable Metrics/ModuleLength
    module ClassMethods
      # Every journey class lands on the atlas the moment it takes the DSL.
      # Extending is the one event both paths pass through: a class that
      # includes `Journey` directly, and a class that includes a module which
      # did — the second never re-fires `Journey`'s own inclusion hook, so
      # watching that hook alone would miss every `ActiveModelJourney`. A
      # module on its way to a class is not itself a journey and stays off.
      def self.extended(base)
        return unless base.is_a?(Class)

        Journey.atlas << base
      end

      # A subclass takes the DSL without including `Journey` again, so
      # `self.extended` above never re-fires for it — this is the hook that
      # reaches it anyway. `inherited` chains through `super` down the object
      # model, so a subclass of a subclass lands on the atlas too, one class
      # at a time.
      def inherited(subclass)
        super
        Journey.atlas << subclass
      end

      # Declares this class abstract: its own stages exist to be inherited,
      # not walked — an unimplemented stage, an interface a concrete
      # subclass completes. An abstract journey never charts on its own
      # account; its concrete descendants answer for the itinerary instead
      # (`Sweep::APPLICATION` reads this). Whether a class is abstract is not
      # derivable from its stage bodies or from whether it's ever
      # instantiated, so it is declared, never inferred. Not inherited: a
      # subclass is concrete unless it declares `abstract` again.
      def abstract = @journey_abstract = true

      def journey_abstract? = @journey_abstract || false

      # What this class declared, and the rules about declaring (ADR-0025). The
      # macros below parse a declaration's arguments and define methods; the
      # registries, the charter switches, the docket, and the inherited-by-copy
      # rule live in one collaborator instead of a dozen class ivars.
      def journey_declarations = @journey_declarations ||= Declarations.for(self)

      # What a declaration authors on this class, and the no-clobber rule over
      # every generated name (ADR-0025).
      def journey_fabricator = @journey_fabricator ||= Fabricator.new(klass: self)

      def journey_itinerary_stages = journey_declarations.stages

      def journey_diversions = journey_declarations.diversions

      def journey_needs = journey_declarations.needs

      def journey_companions = journey_declarations.companions

      def journey_enactments = journey_declarations.enactments

      def journey_excursions = journey_declarations.excursions

      def journey_snapshot_members = journey_declarations.snapshot_members

      # Declared-or-nothing, both here and below: a class that declared no
      # preference has to say so, or it would shadow the outfit rung under it.
      def journey_default_conveyance
        @journey_default_conveyance || journey_superclass_value(:journey_default_conveyance)
      end
      attr_writer :journey_default_conveyance

      # How this class reads its children's trouble when a call site named no
      # strategy of its own (ADR-0014) — declared and inherited exactly as the
      # default conveyance is, because a class that requires a particular
      # reading should pin its own rung whatever the app around it prefers.
      def journey_default_on_error
        @journey_default_on_error || journey_superclass_value(:journey_default_on_error)
      end
      attr_writer :journey_default_on_error

      def journey_terminal_errors = journey_declarations.terminal_errors

      # Declares which raised errors end a run instead of parking it, once per
      # class rather than at every `raise` site — and it reaches errors raised
      # somewhere this class cannot put a `fail!`, including inside a child
      # journey it excurses.
      #
      #   fail_on PaymentDeclined, reason: :payment_declined
      #   fail_on QuotaExceeded, ->(err) { err.permanent? }, reason: :quota_spent
      #   fail_on(reason: :unretryable) {|error| !error.retryable? }
      #
      # Any `===`-responder works, so the semantics are Ruby's own exception
      # matching — and a block is one, since `Proc#===` calls the proc, which is
      # what makes the predicate form a matcher like any other rather than a
      # special case. `fail_on StandardError` is inference wearing a
      # declaration's coat — it makes every snag terminal and ends retry as a
      # concept.
      #
      # The reason is what the run ends *as*, and it is required. Left to the
      # raised object, the ending is whatever that object happened to be: a
      # message its raise site can reword under a reader matching on it, and for
      # a Proc or a Module, a matcher whose shape no raised object carries. The
      # framework asks only that a reason exist; which reasons are sayable is
      # the application's to police — an enum of allowed reasons, say, with a
      # lint rule enforcing it.
      #
      # One reason per call, so several matchers ending a run the same way share
      # a line and two endings are two declarations.
      def fail_on(*matchers, reason:, &block)
        matchers.each {|matcher| journey_terminal_errors.add(matcher, reason:) }
        journey_terminal_errors.add(block, reason:) if block
        journey_terminal_errors
      end

      # Queues options for the **next** declaration (ADR-0007), so an annotation
      # can precede the thing it annotates — the ergonomic gap a def-capture
      # line leaves. The precedent is Sorbet's `sig { … }` before `def`.
      #
      #   docket unique_by: :item_id, guaranteed: true
      #   enact def store_canonical_item!(item_id:) = …
      #
      # One-shot and never sticky: queued, consumed by the next declaration,
      # cleared. Two dockets with no declaration between them raise where the
      # typo is. Inline options win over docketed ones. With a block the
      # options are **scoped** rather than queued, which expresses "these all
      # share a property" with no leftover state:
      #
      #   docket guaranteed: true do
      #     enact def confirm_items!(items:) = confirm_items(items)
      #     enact def dismiss_items!(items:)    = dismiss_items(items)
      #   end
      # `options` is an alias, for readers who find `docket` too odd a word to
      # meet on their first journey. Whichever one is written is the one every
      # error about that paperwork uses, so reaching for the plainer name never
      # gets you an error about the stranger one.
      # :reek:ControlParameter — a block scopes the options instead of queuing them.
      def docket(**options, &block)
        return journey_declarations.scope_docket(options, &block) if block

        journey_declarations.queue_docket(options, spelling: :docket)
      end

      def options(**opts, &block)
        return journey_declarations.scope_docket(opts, &block) if block

        journey_declarations.queue_docket(opts, spelling: :options)
      end

      # "That's all of them." A declaration on its own is advisory; the value
      # arrives when the set is known to be complete, and a chartered journey
      # rejects anything undeclared at runtime. The charter is what a journey is
      # held to — distinct from the manifest, which is what a `PassthroughEnactor`
      # observed it do.
      #
      # A bare `charter` takes every axis; an argument narrows it, which is what
      # lets a journey firm up one side at a time (needs are the later
      # commitment, since an inline `need` is a key no macro declared). Opt-in
      # per journey, and inherited, so a chartered family stays chartered over
      # the declarations each subclass adds. An unknown axis raises rather than
      # silently chartering nothing.
      #
      # Placement is a matter of taste: the charter is consulted at drive time,
      # never at the close of the class body, so it reads the same at the top as
      # a mode the declarations belong to, or at the bottom as "that was all of
      # them".
      CHARTER_AXES = %i[enactments needs companions].freeze

      def charter(*axes)
        each_charter_axis(axes) do |axis|
          journey_declarations.public_send(:"charter_#{axis}!")
        end
      end

      def journey_enactments_chartered? = journey_declarations.enactments_chartered?

      def journey_needs_chartered? = journey_declarations.needs_chartered?

      def journey_companions_chartered? = journey_declarations.companions_chartered?

      def journey_chartered?
        journey_enactments_chartered? && journey_needs_chartered? && journey_companions_chartered?
      end

      # Requiring a charter is a separate, inheritable switch, so an intermediary
      # base can demand one of its family without imposing on journeys outside
      # it. The switch remembers *which* class imposed it, because that is the
      # question a reader of the failure has.
      def require_charter(*axes)
        each_charter_axis(axes) do |axis|
          journey_declarations.public_send(:"require_chartered_#{axis}", self)
        end
      end

      # `stage def name … end` / `stage :a, :b` / `stage(:name) { … }` —
      # declaration order builds the implicit itinerary. Returns its argument so
      # it composes as a modifier; the block form has no argument to return and
      # so composes with nothing, which is inherent rather than a restriction.
      def stage(*names, &)
        journey_declarations.reject_queued_docket(:stage)
        journey_register(journey_itinerary_stages, names, &)
      end

      # Jump-only stages, reachable via `stage :name`, never on the
      # itinerary.
      def diversion(*names, &)
        journey_declarations.reject_queued_docket(:diversion)
        journey_register(journey_diversions, names, &)
      end

      # A fact the whole journey reads; collaborators are `companion`s.
      # Registers a need keyed on the bare name. It defines a private reader
      # that asks the instance `need` on every call, unless @-prefixed or
      # `fresh:` (`NeedDeclaration#reader?`). Nothing holds the answer: a stage
      # that wants it again keeps it, in a snapshot member or an ivar it
      # assigns, or through the `@` form, whose ivar is the visible memo.
      #
      # `need def clock! = Time` is the declared form (ADR-0007): the def is the
      # default, the bang is stripped from the key, and the macro adds the
      # mediated `clock` reader the bang makes room for. The def is the
      # need's raw `name!` rung, so it must already be written, exactly as
      # `enact def` requires; a block beside it would shadow it and is refused.
      # Options ride the def line (`need def roll!(...) = ..., fresh: true`),
      # or a `docket` (the documented spelling); `ivar: true` (or `ivar: :other`
      # for a differently named ivar) is `need :@name` for a def, which cannot
      # be spelled `def @name`.
      # :reek:FeatureEnvy — a macro's job is to shape a declaration and hand it
      # over; talking mostly to the declarations is the delegation, not a smell.
      def need(name, **inline, &block)
        declarations = journey_declarations
        options = declarations.consume_docket.merge(inline)
        declarations.validate_need_options!(name, options)
        NeedDeclaration.refuse_shared_default_conflict!(name, options)
        str = name.to_s
        key = journey_declared_key(str.delete_prefix("@"))
        NeedDeclaration.refuse_default_beside_def!(name, options, block)
        journey_need_def(name) if str.end_with?("!") # refuses a bang name whose def is not above
        at_ivar = options.fetch(:ivar, false) || str.start_with?("@")
        declaration = NeedDeclaration.new(name: key, block:, ivar: at_ivar,
                                          shares: NeedDeclaration.shared_default(options),
                                          **options.except(:ivar, *NeedDeclaration::SHARED_DEFAULT))
        declarations.need(declaration)
        journey_fabricator.need_accessor(key) if declaration.reader?
        key
      end

      # A collaborator the journey travels with (ADR-0037), read through a
      # private reader: the outfit's companions answer it, else the block runs,
      # else `UnmetCompanion`. `optional: true` admits nil and adds a `name?`
      # predicate. A bodyless declaration says the outfit must answer it.
      #
      # `queries:`, `commands:` and `transactions:` list the methods the journey
      # touches on it (ADR-0044):
      #
      #   companion :item_repository, queries: %i[find including_drafts], commands: %i[store remove]
      #
      # Lists create no needs and no enactments; each still has a declaration
      # of its own kind. They are what the test bench's guard checks the first
      # hop of every send against. A companion naming none is open, unless
      # the journey charters its companions.
      # :reek:FeatureEnvy — see `need`: the macro shapes and hands over.
      def companion(name, queries: [], commands: [], transactions: [], **inline, &block)
        declarations = journey_declarations
        options = declarations.consume_docket.merge(inline)
        declarations.validate_companion_options!(name, options)
        key = name.to_sym
        optional = options.fetch(:optional, false)
        surface = CompanionSurface.declare(key, queries:, commands:, transactions:)
        declarations.claim_name(key, :companion)
        declarations.refuse_open_companion!(key, surface)
        journey_fabricator.companion_readers(key, optional:)
        declarations.companion(CompanionDeclaration.new(name: key, optional:, block:, surface:))
        key
      end

      # Declares an effect this journey hands over (ADR-0006). Three forms, the
      # same shapes `need` and `excursion` already use:
      #
      #   enact def store_canonical_note!(note:) = note_repository.store(note)
      #   enact(:clear_preference_store) { preference_store.set(:x, nil) }
      #   enact :confirm_items
      #
      # The manifest name is the declared name minus any trailing bang, and it is
      # also the **mediated** entry point the macro generates — so a symbol-keyed
      # call site's typo becomes a NoMethodError Ruby catches instead of an
      # invented manifest entry nothing declared (ADR-0007). The raw `name!` stays
      # callable and off-manifest. One name per enactment: an enactment is named
      # for what it does, so the ledger key and the verb a stage calls are the
      # same word.
      #
      # Declarations accumulate and re-declaration merges, which is `snapshot`'s
      # semantics: the bare form's real job is carrying options that have
      # nowhere graceful to sit on a def-capture line. The entry point is
      # authored and the merge stored only once it passes the checks below, so a
      # refused one leaves the class and the registry as they were.
      #
      # There are no forward promises (ADR-0007): a bare declaration whose action
      # does not exist yet is rejected where it is written, because every other
      # bare form in this DSL is a backward-looking capture.
      #
      # `given:` (or `from:`) annotates the action's keyword inputs, each with
      # any `===`-responder, checked where the effect fires:
      #
      #   docket unique_by: ->(note:) { note.id }, given: { note: ShowNote }
      #   enact def store_canonical_item!(item:) = item_repository.store(item)
      #
      # An enactment answers nothing, so it takes no `as:` or `to:`.
      def enact(name, **inline, &action)
        key = journey_declared_key(name)
        options = journey_enactment_options(key, inline, :enact)
        journey_declare_enactment(key, options, action) { journey_fabricator.enactment_entry_point(key) }
      end

      # Declares an effect whose receipt the journey reads, answered once per
      # address for the life of the run (ADR-0041). The forms are `enact`'s, and
      # so is the bang: the raw `name!` is the effect, and the generated `name`
      # is what a stage calls and reads.
      #
      #   docket unique_by: ->(chunk:) { chunk.first.id }, from: { chunk: Array }, to: Integer
      #   transact def relaunch_chunk!(chunk:) = launcher.launch(chunk).id
      #   transact(:end_by_column, as: Symbol) {|reference:| rows.end_by_column(reference) }
      #
      # `as:` (or `to:`) names the receipt's type and is required. A receipt
      # records an attempt, so `TransactAnswer` admits only an Integer, a
      # Symbol tag, or a small `Data` report, and refuses any other type here.
      # Its inputs are annotated as an `enact`'s are, with `given:` (or
      # `from:`). A transact is listed with the enactments, so a charter, the
      # sweep, and `guaranteed:` treat it as one.
      def transact(name, **inline, &action)
        key = journey_declared_key(name)
        options = journey_enactment_options(key, inline, :transact)
        journey_refuse_staged_transact!(key) if journey_staged?(key)
        journey_declare_enactment(key, options, action) { journey_fabricator.transact_entry_point(key) }
      end

      # `receive def name!(mail) = body` — the declared form (ADR-0019), composing
      # with `stage` under the ADR-0007 convention. The macro registers the appetite,
      # defines the **mediated** bangless `name` that claims matching mail (or
      # parks) and hands it to the raw body, and leaves `name!` callable and
      # off-manifest — so a spec unit-tests the handler by calling it directly
      # with a piece of mail, which is what the bang announces.
      #
      # `receive(:name, matching: X) {|mail| … }` is the block form: it captures
      # the handler body, so it takes a block like every other macro that does
      # (ADR-0007). It authors no method name, which is why it needs no bang.
      #
      # The claim happens inside the generated wrapper rather than during stage
      # resolution, and moving it is not a refactor: an `Attempt` resolves the
      # stage *outside* `catch(:journey_outcome)`, so a park thrown from there
      # escapes the drive rather than parking the journey (ADR-0019).
      #
      # It rides a `docket matching:` line, because a def-capture line has
      # nowhere graceful for options — the gap `docket` was built for (ADR-0007).
      # :reek:FeatureEnvy — see `need` and `enact`: the macro shapes a
      # declaration and hands it to the registry that keeps it.
      def receive(name, **inline, &block)
        declarations = journey_declarations
        options = declarations.consume_docket.merge(inline)
        key = journey_declared_key(name)
        declarations.validate_receive_options!(key, options)
        fresh = !declarations.declares_receive?(key)
        declaration = declarations.receive_declaration(key).with(**options)
        declaration = declaration.with(handler: block) if block
        declarations.receive(declaration)
        journey_fabricator.receive_wrapper(key) if fresh
        journey_require_receive_handler(key) unless declaration.handler?
        key
      end

      # Declares a **named way to drive a child**, and defines the method that
      # does it (ADR-0012). Three forms, one product — every one of them defines
      # the bangless driver `name(…)`, and the call site reads the same through
      # all of them:
      #
      #   excursion :charge_order, ChargeOrder, currency: :usd
      #   excursion def interpret_item!(item) = …
      #   excursion(:interpret_item) {|item| … }
      #
      # The first names a class the child is; the other two capture a body and
      # promote it into a **generated one-stage journey** named on this class
      # (`Checkout::InterpretItem`), so a run that grew a step keeps the
      # call site it already had. `journey { … }` fills the rung between them:
      # several stages, still inline, and it slots where a class already goes.
      #
      # The bang pair is ADR-0007's ordinary one, because the macro declares a
      # driver rather than a maker: `interpret_item!` is the body run inline
      # here, `interpret_item` the same work driven as a child through the
      # excursion chokepoint. Keyword arguments the declaration fixes are
      # defaults the call site may override, the way a `docket`'s are.
      # :reek:ControlParameter — the three forms are what it dispatches on.
      # :reek:LongParameterList — a name, a target, its fixed args, and a body.
      def excursion(name, target = nil, **fixed, &block)
        declarations = journey_declarations
        declarations.reject_queued_docket(:excursion)
        key = journey_declared_key(name)
        entry = journey_excursion_entry(key, target, fixed, block)
        journey_fabricator.excursion_driver(key) unless declarations.declares_excursion?(key)
        declarations.excursion(key, entry)
        key
      end

      # An anonymous journey class, built from a class body (ADR-0012). It needs no
      # new declaration form because it slots where a class already goes —
      # `excursion :interpret_item, journey { … }` on the declared path,
      # `excurse(journey(:item_interpretation) { … })` on the inline one, where
      # the name is what restores the seam an anonymous class would cost.
      #
      # Naming is `const_set` on the declaring class, so the constant is real and
      # inspectable and a stored type resolves on the way back. ADR-0001's "the
      # word Journey never appears in a class name" holds: this is a constructor,
      # not a name.
      # An unnamed one records the body's own source location, which is the only
      # thing in the process that knows where it was written: a `Class` carries
      # no source location of its own, and `Class#to_s` answers with an address.
      def journey(name = nil, &body)
        klass = Journey.blank_journey_class
        klass.class_eval(&body)
        return journey_fabricator.name_child_class(name, klass) if name

        Journey.record_class_origin(klass, body.source_location)
      end

      # snapshot(*names, **options_by_member): bare members are positional
      # symbols (arrays flattened); members carrying capture/restore options
      # are keyword-only (name => options). Naming a member both positionally
      # and by keyword in one call is redundant and rejected. Calls
      # accumulate; re-declaration merges.
      # :reek:FeatureEnvy — macro exists to shape its `names` argument.
      def snapshot(*names, **options_by_member)
        docketed = journey_declarations.consume_docket
        flattened_names = names.flatten
        journey_reject_doubled_members(flattened_names, options_by_member)
        journey_reject_options_as_members(flattened_names, options_by_member)
        member_names = (flattened_names + options_by_member.keys).uniq
        member_names.each do |name|
          option = SnapshotMember.options_from(options_by_member.fetch(name, {}))
          journey_declarations.snapshot_member(name, docketed.merge(option))
        end
        names.length == 1 ? names.first : flattened_names
      end

      # Class-declared snapshot schema version (ADR-0009): `snapshot_version 3`
      # declares it; called with no argument, reads the effective version —
      # this class's own declaration, else whatever the ancestry declared
      # (journey_superclass_value, same inheritance shape as
      # journey_default_conveyance), else 1 when nothing ever declared one.
      # A subclass may bump its own version independently of its superclass.
      def snapshot_version(value = nil)
        @snapshot_version = value if value
        @snapshot_version || journey_superclass_value(:snapshot_version) || 1
      end

      def journey_snapshot_upcasters
        @journey_snapshot_upcasters ||=
          journey_superclass_value(:journey_snapshot_upcasters)&.dup || {}
      end

      # snapshot_upcast(from: 1, to: 2) { |members| ... } — registers a
      # single-step upgrade transform over a captured members Hash (Symbol
      # keys), migrating version `from` to `to`. `to` must be exactly one
      # version above `from`: restore chains consecutive steps (1→2→3)
      # automatically when every intermediate step is registered, raising
      # SnapshotVersionMismatch the instant a step is missing.
      def snapshot_upcast(from:, to:, &)
        unless to == from + 1
          raise ArgumentError,
                "snapshot_upcast to: (#{to.inspect}) must be exactly one version above " \
                "from: (#{from.inspect})"
        end
        journey_declarations.upcaster(from:, to:, &)
      end

      # Chains registered single-step upcasters from `from` up to this
      # class's current snapshot_version, threading the members Hash through
      # each in turn. Equal versions are a no-op; a `from` newer than the
      # class's current version, or any missing step in the chain, raises the
      # named mismatch error — restore never silently guesses at an
      # incompatible or unbridgeable shape.
      # :reek:DuplicateMethodCall — both raises build the same named error;
      # extracting it would obscure which guard triggered which value.
      # A version stamps what the members *mean*, so with no members there is
      # nothing to misinterpret and nothing to upcast — an upcaster handed an
      # empty hash could only manufacture data. Without this, bumping
      # `snapshot_version` (the documented ADR-0009 workflow) would make every
      # already-finished row — which cleared its members at arrive, keeping
      # only the stamp — unloadable until someone wrote an upcaster for data
      # that isn't there. Both restore paths call this method, so the version
      # check runs once rather than once per path.
      def journey_upcast_snapshot_members(members, from:)
        expected = snapshot_version
        return members if from == expected || members.empty?
        raise SnapshotVersionMismatch.new(klass: self, found: from, expected:) if from > expected

        (from...expected).reduce(members) do |data, version|
          upcaster = journey_declarations.upcaster_between(version, version + 1)
          raise SnapshotVersionMismatch.new(klass: self, found: from, expected:) unless upcaster

          upcaster.call(data)
        end
      end

      # Builds a fresh instance from a Snapshot without running #initialize
      # (journeys have arbitrary required constructor args; restored state
      # replaces what initialize would have set).
      def from_snapshot(snap) = allocate.journey_restore_snapshot(snap)

      # A journey standing at a named point of its itinerary, as a `Waypoint`
      # describes it: cursor on the stage, log holding the prefix behind it, the
      # declared members restored. The public restore contract does the work, so
      # a parked journey is one that could genuinely have walked there.
      #
      # A durable journey overrides this to park through a real row instead,
      # which is the concretization ADR-0023 leaves to the host — the framework
      # only says what parking means.
      # :reek:FeatureEnvy — assembling the waypoint's state is the whole job.
      def journey_park(waypoint, stage)
        empty = Snapshot.new(cursor: stage, log: [], error: nil, failed: false, members: {})
        log = waypoint.log_through(from_snapshot(empty).itinerary, stage)
        from_snapshot(Snapshot.new(cursor: stage, log:, error: waypoint.error,
                                   failed: waypoint.failed, members: waypoint.members))
      end

      # The member-protocol twin of from_snapshot: accepts the plain hash
      # #to_journey_snapshot produced.
      # :reek:FeatureEnvy
      def from_journey_snapshot(data)
        data = data.transform_keys(&:to_s)
        from_snapshot(Snapshot.new(
          cursor:    data["cursor"]&.to_sym,
          log:       Array(data["log"]),
          error:     data["reason"] ? data["error"].to_sym : data["error"],
          failed:    data.fetch("failed", false),
          members:   (data["members"] || {}).transform_keys(&:to_sym),
          version:   data.fetch("version", 1),
          enacted: EnactedLedger.from_data(data["enacted"]),
          wait:   Wait.from_data(data["wait"])
        ))
      end

      # The stored rows its runs are reached through, the column write that
      # ends one nothing can load, and the erasure of an owner's runs: a
      # durable class whose haven keeps rows answers each (`Durable`), and
      # every other class raises `StoreError`.
      def journey_rows = journey_no_run_table

      # :reek:UnusedParameters — the signature is `Durable`'s; there is no row here to write.
      def journey_end_unloadable(_id, reason:, untouched_since: nil) = journey_no_run_table

      # :reek:UnusedParameters — the signature is `Durable`'s; there is no row here to write.
      def journey_erase(owner:, at:) = journey_no_run_table

      private

      def journey_no_run_table
        raise StoreError, "#{Journey.class_label(self)} has no run table"
      end

      # No axes means every axis, so a caller who does not care about the
      # distinction never has to learn it.
      #
      # :reek:FeatureEnvy — the axes are the subject; the class contributes only
      # CHARTER_AXES, which is what makes an unknown one nameable.
      def each_charter_axis(axes, &)
        chosen = axes.empty? ? CHARTER_AXES : axes.map(&:to_sym)
        known = CHARTER_AXES
        unknown = chosen - known
        unless unknown.empty?
          raise ArgumentError,
                "unknown charter axis/axes #{unknown.inspect}; known axes are #{known.inspect}"
        end

        chosen.each(&)
      end

      # :reek:FeatureEnvy — guards the macro's two argument channels.
      def journey_reject_doubled_members(names, options_by_member)
        doubled = names.map(&:to_sym) & options_by_member.keys
        return if doubled.empty?

        raise ArgumentError,
              "snapshot member #{doubled.first.inspect} named positionally and by " \
              "keyword; declare option-bearing members by keyword only"
      end

      # `snapshot :label, class: Label` reads as an option on `label` and declares
      # a member named `class` instead, so the mistake is refused where it is written.
      def journey_reject_options_as_members(names, options_by_member)
        misplaced = options_by_member.select {|name, option| SnapshotMember::OPTIONS.include?(name) && !option.is_a?(Hash) }
        return if misplaced.empty?

        member = names.first || :member
        raise ArgumentError,
              "snapshot: #{misplaced.keys.inspect} are options of a member, not members; " \
              "write `snapshot #{member}: { #{misplaced.map {|name, option| "#{name}: #{option.inspect}" }.join(', ')} }`"
      end

      # :reek:ManualDispatch — a plain Ruby `respond_to?` check in place of
      # ActiveSupport's `try` (ADR-0023).
      def journey_superclass_value(reader)
        superclass.public_send(reader) if superclass.respond_to?(reader)
      end

      # :reek:FeatureEnvy — shared macro body for both `stage` and `diversion`,
      # shaped around their `list`/`names` arguments by design.
      #
      # A trailing bang is stripped, so a stage declared over a mediated form
      # (`stage enact def abandon_runs!`) is registered — and logged, and
      # addressed by `to:`/`through:` — under the name the reader sees, in
      # either declaration order. What such a stage *runs* is the mediated
      # method an `Attempt` resolves, never the bang the author wrote to
      # mark the raw one.
      def journey_register(list, names, &block)
        flattened = names.flatten.map {|name| name.to_s.delete_suffix("!").to_sym }
        journey_fabricator.stage_body(flattened, &block) if block
        flattened.each do |name|
          journey_refuse_transact_stage(name)
          next if list.include?(name)

          list << name
          journey_fabricator.stage_predicates(name)
        end
        names.length == 1 ? flattened.first : flattened
      end

      # A stage's return is never read, so a transact as a stage would drop the
      # answer it was declared for (ADR-0041): a stage calls one and reads it.
      # Refused in either order, whichever of the two is declared second.
      def journey_refuse_transact_stage(name)
        journey_refuse_staged_transact!(name) if journey_declarations.enactment(name).transact?
      end

      def journey_staged?(name) = journey_itinerary_stages.include?(name) || journey_diversions.include?(name)

      def journey_refuse_staged_transact!(name)
        written = name.inspect
        raise ArgumentError, "stage #{written} for #{Journey.class_label(self)}: #{written} is a transact, " \
                             "whose answer a stage reads; declare a stage that calls #{name}(…) instead"
      end

      # The same backward-looking rule every other capture holds (ADR-0007): a
      # declaration whose handler does not exist yet is rejected where it is
      # written. A block form carries its handler with it and never reaches here.
      def journey_require_receive_handler(key)
        return if journey_fabricator.defines?(:"#{key}!")

        raise ArgumentError,
              "receive #{key.inspect} for #{self} has no #{key}! to run — declare it over a " \
              "`def #{key}!(mail)`, or pass the handler as a block"
      end

      # No forward promises (ADR-0007): if a declaration is an implementation by
      # construction, `charter` never has to mean "every declaration
      # has a body".
      def journey_require_enactment_action(declaration)
        return if declaration.action

        key = declaration.name
        raw = journey_declarations.raw_enactment_name(key)
        return if journey_fabricator.defines?(raw)

        raise StageError,
              "#{declaration.word} #{key.inspect} for #{self}: no #{raw} — write the implementation " \
              "above the declaration or pass a block"
      end

      # The name a declaration over `name!` is keyed on: the bang marks the raw
      # form, never the name.
      def journey_declared_key(name) = name.to_s.delete_suffix("!").to_sym

      # Backward-looking like every other bare form in this DSL (ADR-0007): the
      # def a need is declared over exists already, and is the whole default.
      def journey_need_def(raw)
        unless journey_fabricator.defines?(raw)
          raise StageError,
                "need #{journey_declared_key(raw).inspect} for #{self}: no #{raw} — write the " \
                "default above the declaration as `need def #{raw}`"
        end
        instance_method(raw)
      end

      # The docket and the inline options, read as one declaration's, after
      # which a name already declared under the other word is refused.
      def journey_enactment_options(key, inline, word)
        declarations = journey_declarations
        options = EnactmentOptions.new(declarations.consume_docket.merge(inline), word:, key:, owner: self)
        declarations.enactments[key]&.refuse_other_word!(word, owner: self)
        options
      end

      # The middle `enact` and `transact` share: the declaration merged over
      # the one before it, its action required and its signature read, its
      # inputs judged against that signature. The block authors the entry point
      # on a first declaration. Nothing is authored or stored until every
      # check passes.
      def journey_declare_enactment(key, options, action)
        declarations = journey_declarations
        earlier = declarations.enactment(key)
        changes = options.declaration_members(earlier)
        changes[:action] = action if action
        declaration = earlier.with(**changes)
        journey_require_enactment_action(declaration)
        declaration = declaration.with(signature: journey_enactment_signature(declaration))
        options.check_inputs!(declaration)
        yield unless declarations.declares_enactment?(key)
        declarations.enact(declaration)
        key
      end

      # An enactment's shape is whatever the call it wraps expects, so the
      # declaration never restates parameter names — a `keys:` list would be a
      # second, drifting copy of a signature Ruby already holds (ADR-0006). The
      # macro reads it off the thing it captured instead.
      def journey_enactment_signature(declaration)
        action = declaration.action
        return action.parameters if action

        instance_method(journey_declarations.raw_enactment_name(declaration.name)).parameters
      end

      # Which of the three forms was written, resolved into the one thing a
      # driver needs: a class to construct, the keywords fixed for it, and — for
      # a promoted body — the `Promotion` that says how a call reaches it.
      def journey_excursion_entry(key, target, fixed, block)
        return ExcursionDeclaration.new(target: journey_fabricator.name_child_class(key, target), fixed:) if
          target.is_a?(Class)

        raw = journey_excursion_body(key, block)
        promotion = Promotion.new(raw:, parameters: instance_method(raw).parameters)
        ExcursionDeclaration.new(target: journey_promoted_journey(key, promotion), fixed:,
                                 promotion:)
      end

      # The body form's raw method. `excursion def name!(…)` wrote it already;
      # `excursion(:name) {|…| … }` authors it from the block, so the raw form is
      # directly callable — which is what a unit spec wants — in either spelling.
      # Backward-looking like every other bare form in this DSL (ADR-0007): a
      # declaration whose body does not exist yet is rejected where it is written.
      # :reek:ControlParameter — the block is what tells the two forms apart.
      def journey_excursion_body(key, block)
        raw = :"#{key}!"
        return journey_fabricator.raw_body(raw, :excursion, &block) if block
        return raw if journey_fabricator.defines?(raw)

        raise StageError,
              "excursion #{key.inspect} for #{self}: no #{raw} — write the body above the " \
              "declaration as `#{raw}`, pass it as a block, or name the class to drive"
      end

      # A body promoted to its own journey (ADR-0012): one stage, named for the
      # declaration so the child's own log, predicates, and telemetry read as the
      # thing it does, over a constructor whose keywords are the call's
      # arguments. Those keywords are declared snapshot members, so a child of a
      # durable parent survives a boundary rather than quietly losing the
      # resumability a hand-written child would have.
      def journey_promoted_journey(key, promotion)
        names = promotion.member_names
        klass = Journey.blank_journey_class
        klass.class_eval do
          attr_reader :journey_promoter

          define_method(:initialize) do |journey_promoter:, **values|
            @journey_promoter = journey_promoter
            values.each {|param, value| instance_variable_set(:"@#{param}", value) }
          end
          # rubocop:disable Rails/IndexWith -- lib/journey stays free of ActiveSupport
          define_method(:journey_promoted_values) do
            names.to_h {|param| [param, instance_variable_get(:"@#{param}")] }
          end
          # rubocop:enable Rails/IndexWith
          snapshot(*names) if names.any?
          stage(key) { promotion.run(journey_promoter, journey_promoted_values) }
        end
        journey_fabricator.name_child_class(key, klass)
      end
    end
    # rubocop:enable Metrics/ModuleLength
  end
end
