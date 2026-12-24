# frozen_string_literal: true

module Journeys
  module Journey
    # One journey's request to drive another (ADR-0025): the target as the call site
    # wrote it, the arguments that came with it, and the rules for turning that
    # into a child that runs.
    #
    # It is a request rather than a dispatcher because the shapes are the state:
    # `excurse` accepts a built journey, a class to construct, or a name whose
    # block builds one, and each form answers the same three questions
    # differently — what name is this addressed by, may the provisioner replace
    # it, and what gets driven if nobody does. Those rules were six private
    # methods on the journey reading as a state machine over arguments nobody had
    # named.
    #
    # What stays the journey's: the notification scope, its own explicit
    # provisioner/enactor (threaded into the child here), and the ivar a
    # slot-filling declared excursion writes — that is the journey's own snapshot
    # member, so the journey writes it.
    #
    # :reek:TooManyMethods — one method per form, plus the shared ladder rungs.
    # :reek:TooManyInstanceVariables — one per thing the call site wrote, plus
    # the two seams it may name: its condition strategy and its guides.
    # :reek:RepeatedConditional — `class_form?` answers three independent
    # questions (which form to drive, what the detached class is, and
    # whether to report construction args), not one decision reread.
    # :reek:DataClump — (args, kwargs) is what a Ruby call *is*: the class
    # form's construction call, handed whole to whichever of the drive or the
    # provisioner reports it.
    class Excursion
      # Everything a Symbol reads awkwardly, in the label an unnamed class
      # answers with.
      NON_WORD_RUN = /[^a-z\d]+/i
      private_constant :NON_WORD_RUN

      # :reek:LongParameterList — one per thing an `excurse` call site may write.
      # :reek:BooleanParameter — `rejoining:` is `excurse`'s own flag; see there.
      def initialize(journey:, target: nil, args: [], kwargs: {}, block: nil, on_error: nil,
                     guides: [], address: nil, to: nil, through: nil, wait: nil, rejoining: false)
        @journey = journey
        @target = target
        @args = args
        @kwargs = kwargs
        @block = block
        @on_error = on_error
        @guides = guides
        @address = address
        @to = to
        @through = through
        @wait = wait
        @rejoining = rejoining
      end

      # Dispatches on the target's type: a Class is the class form — every
      # remaining positional/keyword argument belongs to the constructor, never
      # to `excurse` itself; a Symbol/String is the named form; anything else is
      # the bare form.
      def drive
        return class_form if class_form?
        return named_form(@target.to_sym) if named?

        reject_extra_arguments
        bare_form
      end

      def class_form? = @target.is_a?(Class)

      # The excursion chokepoint (ADR-0012): threads this journey's own
      # execution context into what gets driven — its conveyance (so one
      # conveyance can drive the whole tree) and any explicit per-drive
      # provisioner/enactor — then traverses strictly, so a child snag or
      # failure propagates as this stage's own snag. It takes a **maker**
      # rather than a built child so a guide (ADR-0015) can create a fresh one; with
      # no guides the maker is called exactly once, as it always was.
      #
      # Except where the maker is not called at all: a child this excursion left
      # **on wait** is resumed rather than rebuilt (ADR-0020). An owner parks
      # with its waiting child and re-runs this stage from the top when the wake
      # comes due, so rebuilding would discard whatever the parked child had
      # accumulated — a retrying guide's attempt count being the case that made
      # it visible. `as:` is the address it is found by, which is the same name
      # a provisioner answers for it.
      #
      # `@rejoining` — set only by `journey_drive_excursion`'s redrive of a
      # slot's own child, whatever kept it from being over (snagged or still
      # on wait) — reports the truth about that one case instead of the
      # genesis this call gets otherwise: the child did not just start, it
      # continued, so listeners see `:excursion_rejoined` once rather than a
      # `:started` that would claim a beginning this child already had (a
      # future span-tree or duration listener's concern — ADR-0011).
      #
      # The *conclusion* is a separate question from the genesis, and gets no
      # separate flag: `:excursion_ended` still fires in `ensure` whenever
      # this call is the one that leaves the child over, rejoin or not — a
      # rejoined child that finally succeeds or fails here needs that signal
      # exactly as much as a freshly built one does, and nothing about
      # `@rejoining` says otherwise.
      # :reek:LongParameterList — `args:`/`kwargs:` are the class/declared
      # forms' own construction arguments, nil for the block and bare forms,
      # where the child was built elsewhere.
      def convey(make_child, as: nil, args: nil, kwargs: nil)
        strategy = condition_strategy
        children = @journey.journey_children
        driven = children.parked_at(as) || children.welcome(engage_guides(make_child), as:)
        if @rejoining
          @journey.journey_notify(:excursion_rejoined, child: driven, address: as)
        else
          # The class form's construction arguments go out live, under the same
          # rule `Handover#enact` states for `:effect_enacted`.
          @journey.journey_notify(:excursion_started, child: driven, address: as, args:, kwargs:)
        end
        thread_context(driven)
        @journey.journey_deputize(driven)
        drive_child(driven, strategy)
      ensure
        # Pruned on the way out whatever happened (ADR-0018): a child that arrived is
        # no longer in flight, and a child that *failed* is over too — leaving
        # that one on the register would pin it for the parent's whole life. A
        # snagged child stays, because parked is still in flight.
        if driven
          @journey.journey_relieve(driven)
          children.release(driven)
          still_rejoining = @rejoining && !driven.journey_over?
          @journey.journey_notify(:excursion_ended, child: driven, address: as) unless still_rejoining
        end
      end

      # Splitting the party (ADR-0017): build a child and kit it out exactly as an
      # excursion would, but do not drive it. The interval between `detach` and
      # `rejoin` is where an interleaving outfit does its work; with a
      # synchronous one it is simply empty and the whole party moves at `rejoin`.
      # Only the class and bare forms make sense here — the named and registered
      # forms are about resolving *one* thing under a name, and a detachment is
      # one of N.
      def detach = provided_or(synthesized_name(detached_class)) { hand_over(:child_detached) }

      # Succession (ADR-0016): the same building and kitting-out, for a journey
      # that will take over rather than be waited on.
      def nominate = provided_or(synthesized_name(detached_class)) { hand_over(:successor_nominated) }

      private

      def detached_class = class_form? ? @target : @target.class

      def build = detached_class == @target ? @target.new(*@args, **@kwargs) : @target

      def hand_over(event)
        child = build
        @journey.journey_children.welcome(child)
        @journey.journey_notify(event, child:)
        thread_context(child)
        child
      end

      # The guides *this* call named wrap the child before anything drives it:
      # each takes the maker and returns the journey to drive in its place, the
      # last named ending up nearest the child. Nothing here reads an ambient
      # set, which is what keeps `excurse(DoThing, retries: 3)` a statement about
      # this one excursion (ADR-0015).
      def engage_guides(make_child)
        @guides.reverse.inject(make_child) {|inner, guide| -> { guide.call(inner) } }.call
      end

      # What the owner asked for, not the machinery it asked to wrap around it:
      # a guide journey answers `journey_guided` with what it rides, so an
      # `excurse(Child, retries: 3)` still hands back the `Child`.
      # :reek:ManualDispatch — answering the question is what makes it a guide.
      # :reek:FeatureEnvy — unwrapping is inherently about what was driven.
      def guided(driven)
        inner = driven.respond_to?(:journey_guided) ? driven.journey_guided : nil
        inner ? guided(inner) : driven
      end

      def named? = @target.is_a?(Symbol) || @target.is_a?(String)

      def reject_extra_arguments
        raise ArgumentError, "excurse accepts at most one journey argument" if @args.length > 1
        raise ArgumentError, "excurse accepts no options: #{@kwargs.keys.inspect}" if @kwargs.any?
      end

      # Named form — `excurse(:name, a_journey)` or the deferred
      # `excurse(:name) { Child.new(...) }` — is sugar for
      # `need(:name) { excurse(a_journey) }`: a `provide name: value` resolves the
      # need before the child ever runs, and the deferred block additionally
      # defers construction so a provided-over need never builds the child at
      # all. Unlike the bare/class forms, an unprovided named need raises under
      # raise-on-unprovided test provisioning — it is an ordinary need, not a
      # synthesized fall-through seam.
      def named_form(name)
        reject_extra_arguments
        a_journey = @args.first
        block = @block
        @block = nil # spent on construction; a handler here comes through `on_error:`
        if a_journey && block
          raise ArgumentError, "excurse(:name, journey) and excurse(:name) { journey } are exclusive"
        end
        unless a_journey || block
          raise ArgumentError,
                "excurse(:name, ...) needs a journey argument or a block"
        end

        excursion = self
        @journey.need(name) { excursion.convey(block || -> { a_journey }, as: name) }
      end

      # :reek:ControlParameter — the read is pure argument-shape validation.
      def bare_form
        raise ArgumentError, "excurse(a_journey) takes no second journey" if @args.first

        a_journey = @target
        synthesized(a_journey.class) { a_journey }
      end

      def class_form
        klass = @target
        synthesized(klass) { klass.new(*@args, **@kwargs) }
      end

      # Shared bare/class-form chokepoint: consult the provisioner under the
      # address before handing over the maker (which answers the same instance
      # every time, for the bare form; a fresh one, for the class form). A
      # provided value replaces the drive outright — the maker is never called,
      # so the class form never constructs. An unprovided synthesized excursion
      # is NOT treated like an ordinary need: it never raises, even under
      # raise-on-unprovided test provisioning, because the excursion itself is
      # not a world reach — only the child's own needs are (ADR-0012).
      #
      # The address is the **declared** name when a declared driver sent it, and
      # the class's synthesized name otherwise, so a declaration reads the same
      # to `provide` and to `Children` whichever form declared it.
      def synthesized(klass, &make_child)
        name = @address || synthesized_name(klass)
        # Construction args exist to report only for the class form (which
        # includes the declared form, since `ExcursionDeclaration` always
        # resolves to a class target); the bare form hands over an
        # already-built journey, so there is nothing to attribute to its
        # construction either.
        args, kwargs = class_form? ? [@args, @kwargs] : [nil, nil]
        provided_or(name, args:, kwargs:) { convey(make_child, as: name, args:, kwargs:) }
      end

      # The one place a provisioner answer is weighed: a provided value replaces
      # the drive outright, and anything unprovided falls through to the block.
      # `nil` counts as unprovided — a plain Hash is a condoned provisioner and
      # answers `nil`, not `UNSET`, for every key it was never given, so treating
      # that as a provision would silently swallow the excursion.
      # `args:`/`kwargs:` are the child's construction arguments, carried along
      # so a provisioner answering `for_excursion` can journal them on a canned
      # crossing; nil where there are none to report (the bare form, a
      # detachment, a nomination).
      # :reek:NilCheck
      # :reek:FeatureEnvy — weighing the provisioner's answer is the whole job.
      def provided_or(key, args: nil, kwargs: nil)
        provided = provided_for(key, args:, kwargs:)
        return provided unless provided.nil? || provided.equal?(UNSET)

        yield
      end

      # Demodulized, underscored class name as a Symbol — predictable and
      # provide-addressable without explicit naming. An anonymous class (test
      # fixtures commonly are) answers with its stable label reduced to word
      # characters, so the key names the family and site the class was written
      # at — something a `provide` can actually be written against.
      def synthesized_name(klass)
        name = Journey.stable_name(klass)
        return Journey.underscore(Journey.demodulize(name)).to_sym if name

        Journey.class_label(klass).gsub(NON_WORD_RUN, "_").downcase.to_sym
      end

      # Absorbs both provisioner shapes uniformly: a production provisioner (e.g.
      # NullProvisioner) answers UNSET directly for an unprovided key, while the
      # raise-on-unprovided `TestBench::Provisions` raises UnmetNeed instead — rescued
      # here and folded back to UNSET, since an excursion's own default is
      # fall-through-to-run, not a raise.
      # A provisioner that answers `for_excursion` (the test bench's provisioner)
      # is asked through that narrower seam instead of the ordinary need
      # protocol: excursion resolution never reaches the registry, archetype,
      # or stand-in rungs a need's own `[]` would fall to. It takes the child's
      # construction arguments as `args:` and `kwargs:` keywords.
      # :reek:ManualDispatch :reek:FeatureEnvy — a provisioner opting into the
      # narrower excursion protocol is the seam's own contract.
      def provided_for(key, args:, kwargs:)
        provisioner = @journey.journey_provisioner
        return provisioner[key] unless provisioner.respond_to?(:for_excursion)

        provisioner.for_excursion(key, args:, kwargs:)
      rescue UnmetNeed
        UNSET
      end

      # A child's trouble is the owner's to interpret (ADR-0014): what comes back
      # from the drive is handed to the strategy the owner declared, which
      # decides whether it travels on as an exception or becomes this call's
      # value. `:propagate`, the default, is terminality surviving the boundary
      # exactly as ADR-0003 specifies.
      # :reek:FeatureEnvy — driving the child is inherently about the child.
      def drive_child(driven, strategy)
        driven.traverse!(@journey.journey_conveyance, to: @to, through: @through, wait: waits?)
        # An owner blocked on a waiting child is itself waiting (ADR-0020): a quiet
        # `traverse!` means *finished* or *parked on a wake*. Handing the child
        # back here on the latter would walk the owner on with an unfinished
        # result, silently.
        throw(:journey_outcome, Outcome.waiting(driven.journey_wait)) if driven.journey_waiting?

        guided(driven)
      rescue StandardError => caught
        strategy.call(trouble_from(driven, caught))
      end

      # A child that *declared* failure decided its own reason, and that
      # decision is what the owner interprets (ADR-0014). What the drive
      # re-raised is the strict form's wrapper around it, not the child's word:
      # `traverse!` raises `JourneyError` for any non-exception register, so
      # taking `caught` here would hand the owner "journey error: :x" where the
      # child said `:x`. A child that merely snagged never decided anything, so
      # there the raised object is all there is.
      # :reek:FeatureEnvy — reading a child's trouble is inherently about the child.
      def trouble_from(driven, caught)
        failed = driven.failed?
        Trouble.new(child: guided(driven), reason: failed ? driven.journey_error : caught, failed:)
      end

      def condition_strategy
        ConditionStrategy.for(on_error: @on_error, handler: @block, journey: @journey)
      end

      # A call site that said nothing about waiting travels under the owner's
      # own answer, which is what an excursion has always done; one that named
      # `wait: false` means it, including when the owner is waiting.
      # :reek:NilCheck — an unstated `wait:` is a third answer, not `false`.
      def waits? = @wait.nil? ? @journey.journey_waits? : @wait

      # Only what this journey *deliberately* wears travels, and only into a
      # child that wears none of its own: the ambient outfit already covers the
      # unset case and is read live, so copying it would freeze an ambient
      # default into a fixed one. The child's own explicit settings still win,
      # since they sit above the outfit on every ladder.
      # :reek:FeatureEnvy — threading context is inherently about the child.
      def thread_context(child)
        outfit = @journey.journey_own_outfit
        provisioner = @journey.journey_own_provisioner
        enactor = @journey.journey_own_enactor
        child.journey_outfit = outfit if outfit && !child.journey_own_outfit
        child.provisioner = provisioner if provisioner && !child.journey_own_provisioner
        child.enactor = enactor if enactor && !child.journey_own_enactor
      end
    end
  end
end
