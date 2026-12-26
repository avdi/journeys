# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # The harness's own verdict about one step — never a journey's.
      # A `StandardError`, not a `StageError`, for `RetraceFailed`'s reason:
      # nothing inside a journey should ever see it.
      class ExpectationFailed < StandardError
        attr_reader :expected, :stage, :outcome, :journal

        def initialize(message, expected:, stage:, outcome:, journal:)
          @expected = expected
          @stage = stage
          @outcome = outcome
          @journal = journal
          super(message)
        end
      end

      # How a refused checkpoint name ends: what to do instead.
      NAME_THE_CHECKPOINT = "name the checkpoint for what it marks"
      FINISHED_CHECKPOINT_REFUSAL =
        "checkpoint :finished is where a scout ends, not a point on its walk; #{NAME_THE_CHECKPOINT}".freeze
      private_constant :NAME_THE_CHECKPOINT, :FINISHED_CHECKPOINT_REFUSAL

      # A journey wearing bench kit: its journal, its provisioner, its
      # enactor, its overrides, and its mode. Owner of the travelog verbs —
      # the journey's own driving verbs (`traverse`, `continue`, the latter
      # optionally checked against an `expect:`) with the journey's own
      # meanings, plus the bench's (`provide`, `provide_fresh`, `accompany`,
      # `passthrough`, `checkpoint`, `elapse`, `meanwhile`, `can`, `fail_at`).
      #
      # Constructed by `TestBench#retrace`, before the journey it will drive
      # exists: `start` is what supplies it, and pins the scout's derived
      # outfit onto it directly, so every later call that drives the journey
      # — `scout.continue`, but also a bare `scout.journey.continue` made
      # straight off the instance — resolves needs and effects through this
      # scout's own provisioner and enactor.
      #
      # :reek:TooManyMethods — the travelog verbs, plus the machinery
      # `Retrace` and the provisioner/enactor drive it through.
      # :reek:TooManyInstanceVariables — one per thing a scout is: its
      # kit, its subject, its mode, and its retrace target.
      # :reek:RepeatedConditional — `@journey` tests `start`, `started?` and
      # `ensure_started!` each run are three different questions ("already
      # started?", "started at all?", "start now if not") the lazy-start
      # design needs asked separately, not one condition duplicated.
      class Scout
        attr_reader :journey, :journey_class, :journal, :provisioner, :enactor, :registry, :courier,
                    :concierge, :faults, :companions, :companion_registry, :minter, :ends_at

        def initialize(bench:, journey_class:)
          @bench = bench
          @journey_class = journey_class
          @registry = bench.registry
          @companion_registry = bench.companion_registry
          @journal = Journal.new
          @faults = Faults.new(journal: @journal, journey_class:)
          @provisioner = Provisioner.new(scout: self)
          @companions = Companions.new(scout: self)
          @enactor = Enactor.new(scout: self)
          @courier = Courier.new
          @concierge = TestConcierge.new(clock: bench.clock)
          @minter = SequentialMinter.new
          @isolated = true
          @current_source = :example
          @passthrough = Set.new
        end

        def isolated? = @isolated
        def integrated? = !@isolated

        # Supplies the journey this scout drives. A travelog body that calls it first
        # builds its own subject instead of the group's `subject`; the block form
        # builds it from the example's own `let`s and helpers.
        # :reek:ControlParameter — a journey or the block that builds one is
        # the whole choice this method makes.
        def start(journey = nil, &maker)
          raise ArgumentError, "scout for #{@journey_class} already started" if @journey
          raise ArgumentError, "start takes a journey or a block, not both" if journey && maker

          adopt(journey || yield, @bench.outfit(self))
          @subject_maker = nil
          apply_bound!
          # A fresh journey's cursor already stands on its opening stage, so
          # a retrace targeting that stage has nothing left to commit and
          # would otherwise never be caught: the bound only stops a *drive*,
          # and nothing has driven yet. This is the same "already standing on
          # it" rule `target_stage=` applies whenever a target lands on an
          # already-started subject, applied at the earliest moment there is
          # a journey to ask.
          note_arrival!
          throw :retrace_arrived if reached_target?
          self
        end

        def provide(...) = @provisioner.provide_all(ProvideArguments.entries(...), source: @current_source)

        def provide_fresh(need, provision)
          @provisioner.provide_fresh(need, provision, source: @current_source)
        end

        def accompany(*names, **pairs, &block)
          Accompaniment.from(names, pairs, block).each do |accompaniment|
            @companions.accompany(accompaniment, source: @current_source)
          end
        end

        def can(address, &block) = @provisioner.can(address.to_sym, block)

        # `name` alone may be a written address, `"x[3]"`. An instance passed
        # as nil reaches `Address.coerce`, which refuses it. With
        # `after: :body`, `name` is a stage, faulted at its exit.
        def fail_at(name, *instance, **) = @faults.script(name, *instance, **)

        def passthrough(*names)
          symbols = names.map(&:to_sym)
          @passthrough.merge(symbols)
          @provisioner.passthrough(*symbols)
          @enactor.passthrough(*symbols)
          symbols.each {|name| @journal.record(kind: :passthrough, key: name) }
          symbols
        end

        # `to:`'s default cannot read `journey.journey_handle` in the signature
        # itself — default-argument evaluation runs before the body, ahead of
        # `ensure_started!`'s lazy start — so it falls back inside the body
        # instead, once a journey is certain to exist.
        def post(mail, to: nil)
          ensure_started!
          journey.try(:refuse_if_dead!)
          to ||= journey.journey_handle
          journey.post(mail, to:)
          @journal.record(kind: :mail_out, payload: { mail:, to: })
        end

        # Never drives: it moves the bench's clock, which every scout of the
        # bench reads, and which a wait polls the next time a stage runs.
        def elapse(seconds = nil, to: nil) = @concierge.advance(seconds, to:)

        # The world changing between trials: a row rewritten, a fake's state
        # moved. Journaled before the block runs, so a block that raises still
        # shows what was attempted. Never starts or drives the journey: the
        # world can change before there is one. Yielded to, not
        # `instance_exec`'d: the block is a closure formed where the example
        # or travelog body wrote it, so its `self` is already right. Answers
        # nil.
        # :reek:ControlParameter — the label, or the block's own place when
        # none is given, is what the appendix names the change by.
        def meanwhile(label = nil, &block)
          raise ArgumentError, "meanwhile takes a block: the change the world makes" unless block

          @journal.record(kind: :meanwhile, payload: { label: label || source_label(block) })
          yield
          nil
        end

        def traverse(to: nil, through: nil)
          ensure_started!
          assert_target_within_ends_at!(to, through)
          bare = !to && !through
          lodge_unwritten!
          journey.traverse(to: bare ? bounded_to : to, through:)
          throw :retrace_arrived if reached_target?
          journey
        end

        # `expect:` resolves to an `Expectation`: a stage name, a
        # nullary predicate such as `:snagged?`, anything else answering
        # `===` for the journey, or nothing. It is vetted before driving —
        # so a typo fails at the call rather than reading as "landed
        # elsewhere" — and checked once the step has run. A retrace target
        # reached by this very step throws out of `journey.continue` ahead
        # of the check; the retrace contract stands in for it there.
        def continue(expect: nil)
          expectation = Expectation.for(expect)
          ensure_started!
          expectation.assert_askable!(journey)
          lodge_unwritten!
          journey.continue
          throw :retrace_arrived if reached_target?
          assert_met!(expectation)
          journey
        end

        # Records the checkpoint's arrival and throws when it is the target
        # a retrace was walking toward — reached whatever the journey's
        # outcome, because the author put it here.
        def checkpoint(name)
          sym = name.to_sym
          assert_checkpoint_name!(sym)
          @journal.record(kind: :checkpoint, key: sym)
          throw :retrace_arrived if sym == @checkpoint_target
        end

        # The scout keeps the journey it had if `find` raises.
        def reload
          ensure_started!
          assert_durable!("reloaded:")
          lodge_unwritten!
          outfit = @bench.outfit(self)
          adopt(find_under(outfit), outfit)
          apply_bound!
          note_arrival!
          @journey
        end

        # Kills the process running the journey parked on `stage`: at once
        # with no `after:`, after the stage's body returns with `:body`, or
        # after the stage's first handover of that name. Nothing the stage did
        # reaches the row, which stays at the boundary before `stage`; the
        # dead in-memory journey refuses every later drive. The `Crash` it
        # returns finds the run again with `resume`, through `resumer`.
        def crash_in(stage, after: nil, resumer: method(:reload))
          ensure_started!
          assert_durable!("crash_in")
          CrashSite.new(scout: self, stage:, after:, resumer:).crash
        end

        def isolate! = @isolated = true
        def integrate! = @isolated = false

        # Listeners describe; bounds decide (ADR-0011, ADR-0029). This
        # listener only describes: the retrace target lives on the subject
        # as a `Bound` (`journey_bound`), which `Drive` itself reads. What
        # is left here is describing: the scout's own trial recording, and
        # noticing an arrival so the scout's own verbs know to throw once
        # their drive returns (`note_arrival!`).
        #
        # `journey.equal?(@journey)` still matters: an excursed child
        # inherits the parent's outfit, so this listener hears the child's
        # own stage-attempt events too, and without the identity check a
        # child's own step would get recorded as one of the parent's own
        # trials, which it never was.
        #
        # A trial is only recorded once the scout is isolated (ADR-0030): an
        # integrated portion of a scout's run is a travelog's own script
        # being re-run against real collaborators to reach a target, not the
        # story under test.
        # :reek:ControlParameter — the event name is what dispatches.
        TRIAL_OUTCOMES = { stage_committed: :committed, stage_snagged: :snagged,
                           stage_waiting: :waiting, journey_failed: :failed }.freeze

        def call(event, journey, **payload)
          return unless journey.equal?(@journey)

          record_trial(payload[:stage], TRIAL_OUTCOMES[event]) if isolated? && TRIAL_OUTCOMES.key?(event)
          note_arrival! if event == :stage_committed
        end

        # `Retrace`'s own machinery: which stage (if any) ends the chase, and
        # the `ends_at` bound a bodied travelog's bare `traverse` respects.
        # Validated against the same name-universe core `Drive#stopping_bounds`
        # checks a `to:`/`through:` target against, so a typo'd or bare
        # `:finished` target raises here rather than reaching a notify point
        # partway through `Attempt#commit` — after the position but before
        # `arrive`, where `assert_promises_kept` never gets to run. Checked
        # against `@journey_class`, not `journey`: `Retrace` applies a link's
        # target before a bodied root's lazy start has necessarily run, so no
        # instance may exist yet.
        #
        # Installs (or clears) the standing bound on the subject when one
        # already exists, and re-checks arrival immediately: a target that
        # lands on a subject already parked there — a child link whose
        # branch point left the cursor on the target, say — has
        # nothing left to commit, and the scout's own verbs need to know
        # that before their next drive even starts.
        def target_stage=(stage)
          sym = stage&.to_sym
          raise StageError, unknown_stage_message(sym) if sym && !stage?(sym)

          @target_stage = sym
          @reached_target = false
          apply_bound!
          note_arrival!
        end

        # Whether the subject has arrived at the retrace target — the scout's
        # own mediated verbs (`traverse`, `continue`) throw `:retrace_arrived`
        # once this is true, after their own drive has returned.
        def reached_target? = !!@reached_target

        def checkpoint_target=(name)
          @checkpoint_target = name&.to_sym
        end

        def ends_at=(stage)
          @ends_at = stage&.to_sym
        end

        # `Retrace` arms a bodied root with its subject; the body's own `start`,
        # or its first verb that needs a journey, is what actually starts it.
        # Ruby cannot inspect a block to see which verb comes first, so the root
        # is deferred rather than started eagerly: whichever verb asks first,
        # `start` or `ensure_started!`, wins.
        def start_lazily(subject_maker)
          raise ArgumentError, "scout for #{@journey_class} already started" if @journey

          @subject_maker = subject_maker
          self
        end

        # :reek:NilCheck — "has a journey been supplied yet" is exactly a
        # nil check; no richer predicate exists to ask it with.
        def started? = !@journey.nil?

        def ensure_started!
          return @journey if @journey
          raise ArgumentError, "scout for #{@journey_class} has no subject; call start first" unless
            @subject_maker

          start(@subject_maker.call)
          @journey
        end

        def outcome = Whereabouts.new(journey).outcome

        def standing = Whereabouts.new(journey).to_s

        # The provenance the ladders tag a `provide` or an `accompany` with while a travelog body
        # is running. `Retrace` sets this around a body's execution; every other
        # call — an example's own, before or after retrace — keeps the default.
        def running_travelog_body
          previous = @current_source
          @current_source = :travelog
          yield
        ensure
          @current_source = previous
        end

        # Every stage of the journey class, its diversions included. Asked of
        # the class, not a journey: a target or a checkpoint may be named
        # before a bodied root's lazy start has supplied one.
        def stage_names = @journey_class.journey_declarations.declared_stage_names
        def stage?(name) = stage_names.include?(name)

        def journey_class_name = Journey.class_label(@journey_class)

        private

        # Where the scout takes a journey as its own — `start`, which a
        # waypoint's park reaches through, and `reload`: under this scout's
        # outfit, and wearing its `StageHook`, so a stage-exit fault or crash
        # point reaches whichever journey the scout now drives.
        # :reek:FeatureEnvy — fitting the journey with the scout's kit is the
        # job.
        def adopt(journey, outfit)
          @journey = journey
          journey.journey_outfit = outfit
          journey.extend(StageHook)
          journey.stage_faults = @faults
        end

        # Under this scout's own outfit, so the found run is lodged by the
        # haven the scout's journey class resolves to.
        def find_under(outfit) = Journey.outfitted(outfit) { @journey_class.find(@journey.id) }

        # Installs the retrace target as a `Bound` on the subject, or clears it
        # — a no-op before a journey exists, since `start` calls this again once
        # one does.
        def apply_bound!
          return unless @journey

          @journey.journey_bound = @target_stage && Bound.to(@target_stage)
        end

        # A stage target is "reached" only unsnagged — `Retrace#check_stage!`'s
        # own rule, applied here so the scout's own verbs know to throw before
        # ever asking the contract.
        def note_arrival!
          @reached_target = true if @target_stage && @journey && @journey.cursor == @target_stage &&
            !@journey.error?
        end

        # `:finished` gets its own wording — it is not a stage a scout stops on,
        # it is where a scout ends; the to-the-end spellings are `target: nil` or
        # a declared travelog name, never a bare stage name. Otherwise names the
        # itinerary, the same way `Waypoint#park`'s own rejection does — a typo
        # finds its correction faster against the list than against nothing.
        # :reek:FeatureEnvy — composing the message from the rejected stage is the job.
        def unknown_stage_message(stage)
          if stage == :finished
            return "`:finished` is where a scout ends, not a stage it stops on; " \
                   "retrace with no target to walk to the end"
          end

          "unknown stage #{stage.inspect} for #{journey_class_name}; it declares #{stage_names.inspect}"
        end

        # A stage already lays down an implicit checkpoint of its own name, so
        # an explicit one may not repeat it; `:finished` is where a scout
        # ends, never a point inside its walk.
        def assert_checkpoint_name!(sym)
          raise ArgumentError, FINISHED_CHECKPOINT_REFUSAL if sym == :finished
          return unless stage?(sym)

          raise ArgumentError, "checkpoint #{sym.inspect} is a stage of #{journey_class_name}; " \
                               "stage names are implicit checkpoints; #{NAME_THE_CHECKPOINT}"
        end

        def assert_met!(expectation)
          return if expectation.met?(journey)

          raise ExpectationFailed.new(
            "continue(expect: #{expectation.description}) was not met; #{standing}",
            expected: expectation.expected, stage: journey.cursor, outcome:, journal: @journal
          )
        end

        # `file:line` relative to the working directory, which is where a
        # spec run's paths are read from. A block made from a symbol or a
        # built-in method has no source to name.
        def source_label(block)
          path, line = block.source_location
          path ? "#{path.delete_prefix("#{Dir.pwd}/")}:#{line}" : "a block with no source location"
        end

        # A durable run's row is written when the run is launched, handed off
        # through its launch strategy, never by a stage. The scout drives its
        # subject in place, which is not launching it, so it writes a fresh
        # subject's row explicitly before the first drive or reload, standing
        # on `:embark`.
        def lodge_unwritten!
          return if !durable? || journey.id || journey.journey_started?

          journey.journey_lodging.write
        end

        # :reek:ManualDispatch — a durable class is the class that answers
        # `find`; an in-memory one refuses.
        def durable? = @journey_class.respond_to?(:find)

        def assert_durable!(verb)
          return if durable?

          raise ArgumentError, "#{verb} needs a durable journey; #{journey_class_name} has no row"
        end

        # One journal crossing per isolated-mode stage conclusion of this
        # scout's own subject — the record a later sweep consumer builds a
        # `Trial` from. `outcome` here is the trial's own outcome (which of the
        # four ways a stage attempt can end), distinct from `Scout#outcome`
        # (the scout's *overall* resting state) — same word, two different
        # questions, deliberately: a scout snags overall when its *last*
        # attempt ends this way, but every earlier committed attempt in the
        # same isolated run is still its own separate trial.
        def record_trial(stage, outcome)
          @journal.record(kind: :trial, key: stage, rung: outcome, payload: { passthrough: @passthrough.to_a })
        end

        # :reek:ControlParameter — `to:`/`through:` are the two ends_at refuses
        # crossing.
        def assert_target_within_ends_at!(to, through)
          bound = @ends_at
          target = to || through
          return unless bound && target && past_ends_at?(target, bound)

          raise ArgumentError, "traverse(to:/through:) refuses to cross ends_at #{bound.inspect}"
        end

        # Itinerary order, not mere inequality: a `through:` at or before the
        # bound is an ordinary narrower stop, not a crossing.
        # :reek:FeatureEnvy — comparing two stages' positions on the
        # journey's own plan is the job.
        def past_ends_at?(target, bound)
          plan = @journey.itinerary.map(&:to_sym)
          target_index = plan.index(target.to_sym)
          bound_index = plan.index(bound)
          return false unless target_index && bound_index

          target_index > bound_index
        end

        def bounded_to = @ends_at
      end
    end
  end
end
