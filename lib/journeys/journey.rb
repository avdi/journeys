# frozen_string_literal: true

require "journeys/telemetry"
require "journeys/archetype"
require "journeys/inline_launch_strategy"
require "journeys/errors"
require "journeys/class_methods"
require "journeys/terminal_errors"
require "journeys/address"
require "journeys/attempt"
require "journeys/audience"
require "journeys/children"
require "journeys/condition_strategy"
require "journeys/excursion"
require "journeys/excursion_declaration"
require "journeys/default_arity"
require "journeys/need_declaration"
require "journeys/companion_declaration"
require "journeys/receive_declaration"
require "journeys/snapshot_member"
require "journeys/need_defaults"
require "journeys/need_default"
require "journeys/fresh_ask"
require "journeys/enactment_declaration"
require "journeys/enactment_options"
require "journeys/action_watch"
require "journeys/transact_answer"
require "journeys/fabricator"
require "journeys/guides"
require "journeys/handover"
require "journeys/transact_handover"
require "journeys/outcome"
require "journeys/wait"
require "journeys/muster"
require "journeys/roll_call"
require "journeys/uuid_minter"
require "journeys/outfit"
require "journeys/wake"
require "journeys/elapse"
require "journeys/clocked_concierge"
require "journeys/concierge"
require "journeys/guest"
require "journeys/lobby"
require "journeys/fiber_concierge"
require "journeys/fiber_conveyance"
require "journeys/inline_conveyance"
require "journeys/handle"
require "journeys/courier"
require "journeys/bound"
require "journeys/drive"
require "journeys/postbox"
require "journeys/trouble"
require "journeys/position"
require "journeys/succession"
require "journeys/flight"
require "journeys/listenable"
require "journeys/repeat_throttle"
require "journeys/quarantined_listener"
require "journeys/step_cap_listener"
require "journeys/diagnostics"
require "journeys/telemetry_listener"
require "journeys/snapshotter"
require "journeys/waypoint"
require "journeys/snapshottable"
require "journeys/enacted_ledger"
require "journeys/declarations"
require "journeys/null_provisioner"
require "journeys/null_companions"
require "journeys/hole"
require "journeys/companion_surface"
require "journeys/companion_guard"
require "journeys/companion_shelf"
require "journeys/null_enactor"
require "journeys/passthrough_enactor"

module Journeys
  # A Journey is an ordered plan of stages (the itinerary) walked by a
  # conveyance, with traversal state in four registers: the log (history of
  # completed stages), the cursor (next stage to attempt), the error register,
  # and the enacted ledger. Docs: docs/journeys/ (README, guide, and the
  # ADRs cited throughout this tree).
  # :reek:DataClump — to:/through: is the targeted-traversal keyword pair.
  # :reek:TooManyConstants — the module is the framework's own namespace, so its
  # sentinels and value classes live here by design.
  # rubocop:disable Metrics/ModuleLength
  module Journey
    include Telemetry

    FINISHED = :finished

    # A snapshot predating the enacted register (ADR-0006), or one hand-built by
    # a test helper, restores as a journey that has handed nothing over.
    EMPTY_ENACTED = EnactedLedger.new.freeze

    # The reserved keywords the driving verbs peel and forward to
    # `journey_outfit.with` (ADR-0013). The call site names only what it wants
    # changed; deriving from the outfit in hand is what the verb does with that.
    OUTFIT_KEYWORDS = %i[conveyance provisioner enactor launch_strategy on_error concierge
                         courier minter].freeze

    # How `Method#parameters` spells the keyword slots a `given:` annotation
    # may name, required and optional.
    KEYWORD_PARAMETERS = %i[keyreq key].freeze

    # The parameter slots a promoted body's arguments cross into a generated
    # journey through (ADR-0012). Stages are zero-arity, so an argument cannot be a
    # stage parameter — it becomes a constructor keyword and an ivar the sole
    # stage reads. A splat has no name to become one, and is left out.
    PROMOTABLE_PARAMETERS = %i[req opt keyreq key].freeze

    # An omitted `matching:` matches any mail — Erlang's catch-all receive, and
    # the right default for a journey whose whole job is its mail loop.
    ANY_MAIL = Object.new
    def ANY_MAIL.===(_mail) = true
    ANY_MAIL.freeze

    UNSET = Object.new
    # A companions source's "unanswered, for this read only": the declared
    # default answers it, and the next read asks the source again.
    UNSET_THIS_READ = Object.new
    private_constant :UNSET, :UNSET_THIS_READ

    def self.included(base) = base.extend(ClassMethods)

    # Every journey class on file, recorded when it takes the DSL: the set the
    # sweep accounts for. Anonymous spec fixtures and generated excursion
    # children are on it too; scoping what to hold to account is the sweep's
    # own business.
    def self.atlas = @atlas ||= Set.new

    # The one seam every stamp the framework writes reads time through
    # (ADR-0023): a concierge's `now`, a handover's timestamp, a run's
    # `ended_at`. None of them call `Time.now` or `Time.current` directly.
    # Defaulting to Ruby's own `Time.now` keeps the framework honest about
    # owning no Rails dependency; the host application assigns `Time.current` at boot so
    # a host's configured time zone governs every stamp a journey produces,
    # with no conditional anywhere in framework code.
    #
    # Two rungs, as the outfit has: `clocked` layers a clock over the
    # process-wide one for a block, fiber-locally, which is how a spec binds
    # its example's clock. `clock=` sets the process-wide seed only. A fiber or
    # thread started inside the block inherits the binding; a pooled worker
    # created before it, and a `before(:context)` hook, see the process clock.
    def self.clock = ambient_clock_override || process_clock

    def self.now = clock.call

    def self.process_clock = @process_clock ||= -> { Time.now }

    def self.clock=(callable)
      @process_clock = callable
    end

    # The fiber-local rung alone: nil where nothing has layered over the
    # process-wide seed.
    def self.ambient_clock_override = Fiber[:journey_clock]

    private_class_method def self.ambient_clock_override=(callable)
      Fiber[:journey_clock] = callable
    end

    # Restores whatever was in effect, including nothing.
    def self.clocked(callable)
      previous = ambient_clock_override
      self.ambient_clock_override = callable
      yield
    ensure
      self.ambient_clock_override = previous
    end

    # ── Registers ──────────────────────────────────────────────────────────
    #
    # The log, the cursor, and the counter behind them are a `Position` (ADR-0025):
    # they change together, and the rules over them — a provisional next that
    # commits only on completion, a diversion that falls through rather than
    # rewriting the plan — are that object's. Where a journey stands is an
    # `Outcome`: the error and the terminality flag were always one answer, and
    # every predicate below reads it rather than re-deriving the rule.

    def journey_position = @journey_position ||= Position.new(plan: method(:journey_plan))

    # The children this journey has in flight (ADR-0018) — what *exists*, as against
    # what a save carries, which is what a class declared. Public machinery on
    # the `journey_do_stage` precedent: `Excursion` pushes and prunes here, and
    # a tree walk reads it.
    def journey_children = @journey_children ||= Children.new

    alias_method :log, def journey_log = journey_position.log

    def journey_outcome = @journey_outcome ||= Outcome.completed

    # Both restore paths hand back the pair a save carries; deriving the outcome
    # from it is what keeps a stale flag from outliving its error.
    def journey_restore_outcome(error:, failed:, wait: nil)
      @journey_outcome = Outcome.restore(error:, failed:, wait:)
    end

    alias_method :error, def journey_error = journey_outcome.error

    alias_method :cursor, def journey_cursor = journey_position.cursor

    # Cursor reader/setter in one method: no argument reads the stage the
    # journey will attempt next; an argument provisionally stages `name` as
    # the next stage (committed only if the running stage completes) and
    # returns self, so `return stage :cleanup` reads naturally.
    alias_method :stage, def journey_stage(name = UNSET)
      return journey_cursor if name.equal?(UNSET)

      journey_position.stage_next(name)
      self
    end

    # ── Extension points (short-named; dispatched by short name) ───────────

    # Overridable default plan: :embark first, then the declared stages, and :arrive last.
    def itinerary = [:embark, *self.class.journey_itinerary_stages, :arrive]

    # The plan as the machinery reads it: the itinerary, normalized to Symbols.
    # Asked for on every transition rather than held, so a journey that computes
    # its own itinerary is answered from the plan it has now.
    def journey_plan = itinerary.map(&:to_sym)

    def embark; end

    def arrive; end

    # ── Predicates ───────────────────────────────────────────────────────────

    alias_method :started?, def journey_started? = journey_log.any?

    alias_method :finished?, def journey_finished? = journey_cursor == FINISHED
    alias done? journey_finished?

    alias_method :succeeded?, def journey_succeeded?
      journey_finished? && journey_outcome.completed?
    end

    alias_method :error?, def journey_error? = journey_outcome.error?

    alias_method :failed?, def journey_failed? = journey_outcome.failed?

    # Which kind of ending a failed journey met (`Journey::FAMILIES`), or nil
    # for one that has not failed. A reason the application registered answers
    # with its own family; an exception register, or a reason nobody
    # registered, is a defect.
    alias_method :failure_family, def journey_failure_family
      Journey.family_of(journey_error) if journey_failed?
    end

    alias_method :snagged?, def journey_snagged? = journey_outcome.snagged?

    # Nothing to do right now, for any of the three reasons there are: arrived,
    # parked on trouble, or parked on a wake.
    alias_method :halted?, def journey_halted?
      journey_finished? || journey_outcome.halted?
    end

    # Parked because something has not happened yet — the sibling of
    # `snagged?`, not a label over it (ADR-0020).
    alias_method :waiting?, def journey_waiting? = journey_outcome.waiting?

    # The standing Wait, or nil. Read-or-act like the `stage` verb: with an
    # argument it is the `wait` check below.
    def journey_wait = journey_outcome.wait

    # Terminal: the journey can travel no further. Distinct from `halted?`
    # (which also includes a snagged, retryable snag) — `over?` is
    # true only for the two states a disposed-of journey can end in.
    alias_method :over?, def journey_over? = journey_finished? || journey_failed?

    # ── Stage predicates (ADR-0002) ────────────────────────────────────────────
    #
    # Validated against the same name-universe as targeted traversal
    # (itinerary + diversions, `journey_known_stage?`) — an unknown name
    # raises `StageError` eagerly, matching the `to:`/`through:` precedent,
    # rather than a typo silently answering false.

    # Cursor is on `name`, next to attempt.
    alias_method :at?, def journey_at?(name)
      journey_cursor == journey_validated_stage(name)
    end

    # `name` has completed at least once. Log-based, not PC-positional (ADR-0002
    # pin): the log tolerates repeats (ADR-0002), so a stage that's been diverted
    # back onto reads past? and at? simultaneously — the cursor sits on it
    # again, but its earlier completion is still on the record. A
    # PC-positional reading would lose that history and (worse) doesn't even
    # apply to diversions, which never hold a single itinerary position.
    alias_method :past?, def journey_past?(name)
      journey_log.include?(journey_validated_stage(name).to_s)
    end

    # `name` still lies ahead: the complement of past?, applied uniformly to
    # itinerary stages and diversions alike (ADR-0002). For a diversion never
    # walked this reads true — "still ahead" is the least surprising answer
    # for a stage nothing has logged yet, and a diversion-specific carve-out
    # would need its own justification this doesn't have.
    alias_method :ahead_of?, def journey_ahead_of?(name) = !journey_past?(name)

    # The join key every event and every report names this run by. Identity
    # without position: the cursor belongs to the reference below. A
    # concretization with a row id extends it here, so both surfaces gain the id
    # at once. Registers only, and it must not raise — `Journey.identity_of` is
    # what reads it, and it bounds what a host answers.
    def journey_identity = { journey: journey_class_label }

    # What a journey says about itself where it is not the subject — an error
    # context, a report a host's subscriber serializes (ADR-0011). Registers
    # only: members are cargo, and a run in flight holds normalized bodies and
    # prompt messages in plain ivars.
    def journey_reference = Journey.reference_of(self)

    # What this run's class is called wherever the machinery names it.
    def journey_class_label = Journey.class_label(self.class)

    # Class and where it stands — never the instance variables its members
    # and outfit live in, which are private and run to tens of kilobytes.
    def inspect = "#<#{journey_class_label} stage: #{journey_cursor.inspect}>"

    def pretty_print(printer) = printer.text(inspect)

    def deconstruct_keys(keys)
      { log: journey_log, stage: journey_cursor, error: journey_error,
        is_started: journey_started?, is_finished: journey_finished?,
        is_success: journey_succeeded?, is_failed: journey_failed? }
        .then { keys ? _1.slice(*keys) : _1 }
    end

    # ── Outcome verbs (usable only inside a running stage) ───────────────────

    # Non-terminal: snag on the current stage with `value` in the error
    # register. Retry by stepping again.
    # :reek:BooleanParameter
    alias_method :error!, def journey_error!(value = true) # rubocop:disable Style/OptionalBooleanParameter
      throw(:journey_outcome, Outcome.errored(value))
    end

    # Terminal, business-declared irrevocable loss. A bare `fail!` fails with
    # `true` and `false` is a reason like any other; nil is misuse, refused as a
    # `StageError`, because an empty error register reads as no failure at all.
    # :reek:BooleanParameter
    # :reek:NilCheck — nil is the one reason the register cannot carry.
    alias_method :fail!, def journey_fail!(reason = true) # rubocop:disable Style/OptionalBooleanParameter
      raise StageError, "fail! needs a reason, and nil is no reason" if reason.nil?

      throw(:journey_outcome, Outcome.failed(reason))
    end

    # ── Waiting on the world (ADR-0020) ───────────────────────────────────────────

    # Passes when the wake is due; parks the stage when it is not.
    # That single rule is what makes retry-by-re-entry work with no ceremony —
    # the parked stage re-runs from the top, reaches the same `wait`, and if
    # the world has moved, falls straight through.
    #
    #   wait for: 300                     # AfterWake
    #   wait until: @window_resets_at     # AtWake
    #   wait mail: Confirmation           # MailWake, courier and handle its own
    #   wait quota: user                  # whatever the application registered
    #   wait on: Wake.readable(io) | Wake.at(deadline)
    #
    # Every form spells its condition with a preposition, and the reader is the
    # same word — `waiting_on` answers what `wait on:` was told. An unclaimed
    # keyword names a wake and supplies its one argument; `on:` takes a wake
    # already built, which in practice means a composite.
    #
    # Parking **throws** a fourth outcome rather than raising: a stage declaring
    # it cannot proceed yet is declaring an outcome, not signalling a fault, and
    # a raise would put "I am waiting" within reach of `fail_on` (ADR-0020).
    def wait(on: nil, **conditions)
      wake = Wake.spelled(self, on, conditions)
      now = journey_concierge.now
      standing = journey_wait
      current = standing&.anchors?(wake) ? standing.restated(wake) : Wait.for(wake, now:)
      return current if current.due?(now:)

      throw(:journey_outcome, Outcome.waiting(current))
    end

    # What the run is waiting on, or nil when it is not waiting — the `Wait`
    # itself, whose `to_s` is the rendered description a row or a log line wants.
    alias_method :waiting_on, def journey_waiting_on = journey_wait

    def journey_concierge = journey_outfit.concierge || Journey.ambient_outfit.concierge

    # ── Mail (ADR-0019) ────────────────────────────────────────────────
    #
    # Needs ask the world, enactments tell it, **mail is journeys talking to
    # each other**. What a handle is party to — minting it, admitting mail
    # addressed to it, settling a claim with its stage, deputizing, closing —
    # is the `Postbox`'s (ADR-0025); what stays here is the vocabulary a stage
    # body writes.

    def journey_courier = journey_outfit.courier || Journey.ambient_outfit.courier

    # Public machinery on the `journey_do_stage` precedent.
    def journey_postbox = @journey_postbox ||= Postbox.new(journey: self)

    # A journey's own handle, minted on first ask. A parent that detaches a
    # child may ask the child for its handle and hand it to a sibling — which is
    # the whole of the addressing story, and needs no verb of its own.
    def journey_handle = journey_postbox.handle

    alias_method :post, def journey_post(mail, to:)
      journey_postbox.post(mail, to:)
    end

    # The optional `:@name` first argument is only the ivar-assignment sugar
    # `need` already teaches (ADR-0005) — it keys nothing, because mail is not
    # provide-addressable. The mail is returned either way, so `receive`
    # composes in expressions.
    alias_method :receive, def journey_receive(name = nil, matching: ANY_MAIL)
      claimed = journey_postbox.claim(matching:)
      name ? instance_variable_set(name, claimed) : claimed
    end

    # Parked on mail, as against parked on a schedule: a scheduler that would
    # back-off-retry an ordinary snag reads this and instead leaves the run
    # until its wake holds (ADR-0019).
    alias_method :awaiting_mail?, def journey_awaiting_mail?
      journey_wait&.awaits_mail? || false
    end

    def journey_deputize(child) = journey_postbox.deputize(child)

    def journey_relieve(child) = journey_postbox.relieve(child)

    def journey_discharge_mail
      journey_children.dismiss
      journey_postbox.close
    end

    # Public machinery on the `journey_do_stage` precedent: whoever drives asks
    # the concierge whether a park is over, and the concierge never touches the
    # journey. `:proceed` means step again; `:parked` and `:stuck` both mean
    # stop, and differ in whether anything could ever change that (ADR-0020).
    def journey_attend(blocking: journey_waits?)
      standing = journey_wait
      return :proceed unless standing

      journey_concierge.attend(standing, blocking:)
    end

    # `traverse(wait: false)` — a stopping condition, the family `to:`/`through:`
    # belong to: *stop when you would otherwise have to wait*. It suppresses
    # sleeping, never arranging, so a booking concierge still books.
    #
    # It **travels with the drive**: an excursed child and a rejoined party are
    # driven under the policy their owner was driven under, because they are part
    # of that drive. A caller asking to be told rather than made to wait would
    # otherwise be made to wait by the first child that parked.
    def journey_waits? = @journey_waits != false

    # ── Needs / provisioning ─────────────────────────────────────────────────

    alias_method :provisioner, def journey_provisioner
      @journey_provisioner || journey_outfit.provisioner
    end
    attr_writer :journey_provisioner
    alias provisioner= journey_provisioner=

    # Public machinery on the `journey_do_stage` precedent — namespaced,
    # alias-free, not journey-author API. An excursion threads this journey's
    # *explicit* provisioner and enactor into a child and has to tell "set
    # deliberately" from "falling back to the facade default", which the readers
    # above deliberately blur.
    def journey_own_provisioner = @journey_provisioner
    def journey_own_enactor = @journey_enactor

    # Resolve a world-input through the provisioner, falling to the block when
    # unprovided. An `@`-prefixed name assigns the backing ivar and keys the
    # need on the bare name (a provide targets :selection, not :@selection).
    # `need(:x, id)` asks one instance of the need (ADR-0038); the instance
    # names which ask it is and never carries content. The instance is a
    # splat only so an explicit `nil` can be told from an absent one, and
    # refused rather than read as the bare ask.
    # :reek:UnusedParameters — `as:` is accepted for parity with the macro form.
    def need(name, *instance, as: nil, &default)
      written = name.to_s
      return journey_need_into_ivar(written, instance, default) if written.start_with?("@")

      address = journey_need_address(name, instance)
      journey_refuse_need_of_fresh!(address.name, written)
      journey_resolve_need(address, default)
    end

    # A fresh need (ADR-0038): every ask is a new question. The outfit's
    # minter names this ask before the provisioner hears it, so no two asks
    # share an address and nothing about one is remembered: no reader, no
    # replay on resume.
    def need_fresh(name, *instance, &default)
      journey_resolve_need(journey_fresh_ask.mint_address(name, instance), default)
    end

    # A companion (ADR-0037): the outfit's answer, then the declared block,
    # then `UnmetCompanion`, resolved on first read and held for the life of
    # this in-memory journey. Public machinery on the `journey_do_stage`
    # precedent; a journey author reads the generated reader.
    def journey_companion(key) = journey_companion_shelf.fetch(key)

    def journey_companion_present?(key) = journey_companion_shelf.present?(key)

    # The need whose default (inline, declared, or raw `name!`) is running
    # right now, or nil. A companions source that decides by who is reading
    # asks this of the journey it is handed.
    def journey_answering_need = journey_asks_answering.last&.name

    # Terminality declared from *outside* a parked run (ADR-0003): the world
    # revoked this run's mandate. Unlike `fail!`, which throws its outcome from
    # inside a running stage, this is a register write plus a boundary save — so
    # it is callable on a journey nobody is stepping, which is what a purge, a
    # revocation, a retention sweep, and a stranded job all need. Nobody claims
    # the business failed. The cursor and log stay where they are, so how far it
    # got stays on the record; resumability is over, so the members clear.
    #
    # The reason is required, unlike `fail!`'s and `error!`'s. Those two report
    # from inside a stage a reader can see; this one writes the value a host
    # matches its user-facing copy against, and a default puts an unpublishable
    # reason within reach of a bare call. Nil is refused as `fail!` refuses it.
    # :reek:NilCheck — nil is the one reason the register cannot carry.
    alias_method :abandon!, def journey_abandon!(reason)
      raise StageError, "abandon! needs a reason, and nil is no reason" if reason.nil?

      journey_guard_disposability
      @journey_outcome = Outcome.failed(reason)
      journey_children.dismiss
      journey_postbox.close
      journey_notify(:journey_abandoned, reason:, stage: journey_cursor)
      self
    end

    # ── Effects / enactment ─────────────────────────────────────────────────

    alias_method :enactor, def journey_enactor
      @journey_enactor || journey_outfit.enactor
    end
    attr_writer :journey_enactor
    alias enactor= journey_enactor=

    # The journey's own record of what it handed over (ADR-0006): a ledger of
    # enactment names against the time each left, normalized to strings the
    # way `log` normalizes stage names so lookups survive a JSON round-trip a
    # Symbol would not.
    alias_method :enacted, def journey_enacted
      @journey_enacted ||= EnactedLedger.new
    end

    # Has this run handed the effect over? With a payload, and a declaration
    # carrying `unique_by:`, the question is per entry — `enacted?(:store,
    # item_id: 7)` — so a per-item effect answers about *that* item rather than
    # about some item. Without one it answers about the name.
    # The chain is walked, not copied (ADR-0016): `enacted?` is an idempotency
    # guard, so it must not weaken across a succession — a successor asking
    # whether an effect already left has to see what its predecessor handed over.
    def enacted?(name, *, **)
      journey_enacted_here?(name, *, **) ||
        journey_predecessor&.enacted?(name, *, **) ||
        false
    end

    # When an effect left, as an ISO-8601 string — the question a persisted run
    # answers more cheaply than telemetry in another system can (ADR-0006). Takes a
    # payload on the same terms as `enacted?`.
    def enacted_at(name, *, **)
      journey_enacted_at_here(name, *, **) ||
        journey_predecessor&.enacted_at(name, *, **)
    end

    # What *this* journey handed over, without walking the succession.
    def journey_enacted_here?(name, *args, **kwargs)
      key = name.to_sym
      discriminator = journey_handover(key, args, kwargs).discriminator
      return journey_enacted.entry?(key, discriminator) if discriminator

      journey_enacted.include?(key)
    end

    def journey_enacted_at_here(name, *args, **kwargs)
      key = name.to_sym
      discriminator = journey_handover(key, args, kwargs).discriminator
      return journey_enacted.entry_at(key, discriminator) if discriminator

      journey_enacted.at(key)
    end

    # Mediate a pure output (ADR-0006): the declared args are the
    # assertable/telemetry payload; the block (or a same-named private method
    # when omitted) is the production action. The checks between the call site
    # and the ledger are `Handover`'s (ADR-0025).
    def enact(name, *args, **kwargs, &action)
      Handover.new(journey: self, key: name.to_sym, args:, kwargs:, action:).enact
    end

    # Ask a transact (ADR-0041): the first ask at an address hands the effect
    # over and records its answer, and every later one returns the recorded
    # answer. The checks are `TransactHandover`'s.
    #
    # A name the class does not declare is asked inline, with the action as
    # the block and the receipt's type as `as:`:
    #
    #   transact(:charge_card, as: Symbol, amount: 5) {|amount:| gateway.charge(amount) }
    def transact(name, *args, **kwargs, &action)
      TransactHandover.new(journey: self, key: name.to_sym, args:, kwargs:, action:).transact
    end

    # The receipts this run recorded under a declared transact, decoded by
    # its `as:` (or `to:`), in no promised order (ADR-0041).
    alias_method :transact_answers, def journey_transact_answers(name)
      TransactHandover.new(journey: self, key: name.to_sym).recorded_answers
    end

    # ── Excursion (sub-journey driving; ADR-0012) ───────

    # Drives another journey on this one's execution context, in whichever of the
    # three forms the call site wrote — a built child, a class to construct, or a
    # name whose block builds one. Which name it is addressed by, whether the
    # provisioner may replace it, and what happens when nobody does are
    # `Excursion`'s (ADR-0025); the guarantees the forms share are ADR-0012.
    #
    #   excurse(SendWelcomeNotice.new(...))            # bare: already built
    #   excurse(ChargeOrder, completion:)             # class: construction deferred
    #   excurse(:selection) { … }                     # named: an ordinary need
    #   excurse(journey(:charge_order) { … })         # inline, and still addressable
    #   excurse(MakeSandwich, on_error: :return)      # trouble as a value (ADR-0014)
    #   excurse(FetchPage, retries: 3)                # a registered guide (ADR-0015)
    #
    # There is no symbol form standing for a declared excursion: a declaration
    # defines the verb that drives it, so `interpret_item(item)` is the call and
    # nothing has to be looked up by name to make it (ADR-0012).
    #
    # `on_error:` and any registered guide name are peeled before the class
    # form's forward-everything rule, so a child whose own constructor takes one
    # is built by the bare form.
    #
    # `rejoining:` is `journey_drive_excursion`'s own flag, not a call-site
    # vocabulary word: it names a redrive of a slot's own child, whether it
    # merely snagged or is still on wait — never stopped, never rebuilt — so
    # `Excursion#convey` reports the truth about its genesis (ADR-0012)
    # instead of claiming one this child already had.
    # :reek:LongParameterList — one keyword per thing a call site may name; the
    # drive targets are the excursion's own, not the child's constructor's.
    # :reek:BooleanParameter — `rejoining:` selects which pair of truthful
    # events `convey` reports, the same protocol-flag shape as `blocking:`
    # elsewhere in this framework.
    def excurse(target, *args, on_error: nil, guides: [], address: nil,
                to: nil, through: nil, wait: nil, rejoining: false, **kwargs, &block)
      named, rest = Guides.peel(kwargs, target)
      Excursion.new(journey: self, target:, args:, kwargs: rest, block:, on_error:,
                    guides: guides + named, address:, to:, through:, wait:, rejoining:).drive
    end

    # An anonymous journey class at the call site, the instance twin of the class
    # macro (ADR-0012) — `excurse(journey(:name) { … })` gets the inline path the
    # same rung the declared path gets, and the name is what keeps it
    # substitutable in a spec.
    def journey(name = nil, &) = self.class.journey(name, &)

    # The driver an `excursion` declaration generates lands here. It addresses
    # the child under the **declared** name, so `provide interpret_item:` reads
    # as the declaration does whichever form declared it, and it hands back the
    # child rather than the body's value — the one adjustment promoting a method
    # to rung 2 asks for, and the last one the call site ever makes.
    #
    # The ivar assignment stays the journey's, because it is the journey's own
    # declared snapshot member; what goes where in the call is the declaration's
    # (ADR-0025).
    #
    # A slot's child is kept in that ivar even when the drive escapes — a snag
    # propagating as this stage's own, or a wait throwing past here entirely —
    # because the ivar, not `Children` (never a snapshot member, ADR-0018), is
    # what a resumed run has to find it by. The `ensure` prefers the drive's
    # own return value (a provided stand-in included, `false` and all) and
    # otherwise asks `journey_slot_child` the same question it asked before
    # driving: a failure before any child was ever reached — a provisioner
    # raising its own error, say — answers from the ivar again rather than
    # wiping a pointer a previous attempt already won.
    #
    # A slot child found this way that isn't over is **redriven rather than
    # rebuilt** (ADR-0012): the bare form excurses the very object in hand,
    # under the declared address, so `Excursion#convey` threads its context
    # and continues it exactly as it would a child of its own building — the
    # one difference being there is nothing left to build.
    # :reek:DuplicateMethodCall — `journey_slot_child` is asked the same
    # question twice on purpose: once to decide whether to redrive, and once
    # in `ensure` to decide what the ivar should hold now — the drive runs in
    # between, so the second answer is never guaranteed to match the first.
    # :reek:NilCheck — a provisioner may legitimately provide `false`, which
    # `||` would read as "nothing," so only `nil` counts as no return value.
    def journey_drive_excursion(key, args, kwargs)
      declaration = self.class.journey_excursions.fetch(key)
      slot = declaration.slot?(args, kwargs)
      resuming = slot && journey_slot_child(key)
      child =
        if resuming
          excurse(resuming, address: key, on_error: kwargs[:on_error], rejoining: true)
        else
          declaration.drive(self, key, args, kwargs)
        end
    ensure
      instance_variable_set(:"@#{key}", child.nil? ? journey_slot_child(key) : child) if slot
    end

    # The slot's own child, wherever it currently lives — still in this
    # process's `Children` register (an ordinary retry) or only in the ivar a
    # prior boundary save captured (resumed after a wire round-trip), since
    # `journey_children` starts fresh and empty there. Answers so long as the
    # child isn't over; once it is, rebuilding on the next call is the right
    # thing, not a bug to route around. The one lookup `journey_drive_excursion`
    # consults both before driving (to decide whether to redrive) and in its
    # `ensure` (to decide what the ivar should hold now) — one question, asked
    # the same way each time, rather than two.
    def journey_slot_child(key)
      candidate = journey_children.held_as(key) || instance_variable_get(:"@#{key}")
      candidate if candidate.is_a?(Journey) && !candidate.journey_over?
    end

    # ── Detachment (ADR-0017) ─────────────────────────────────────────────────
    #
    # Splitting the party is a different act from taking a detour, so it gets its
    # own pair of verbs rather than a sync/async split of `excurse`, and
    # `launch`'s fire-and-forget promise stays unmuddied. `detach` hands back a
    # child that has been built and kitted out but not driven; `rejoin` takes the
    # outcome of however many of them.
    #
    # **Concurrency is the outfit's business, not the call site's.** A
    # synchronous conveyance resolves a detachment linearly at `rejoin` and is
    # still correct; a fiber outfit interleaves, a thread outfit runs them truly
    # in parallel. The call site only declares that these children are
    # independent — the same division that already lets one conveyance drive a
    # whole tree.
    #
    #   stage def start_fetches = @fetches = urls.map {|url| detach(FetchPage, url:) }
    #   stage def collect       = @pages = rejoin(@fetches).map(&:page)
    #
    # A stage boundary may fall in the interval, which is the whole durability
    # story: the detached children cross as declared members on nesting
    # guarantee 3, needing no new mechanism.
    def detach(target, *args, **kwargs)
      Excursion.new(journey: self, target:, args:, kwargs:).detach
    end

    # Every child is attempted before anything is decided, so one snag cannot
    # strand the rest, and a child that already arrived is rejoined rather than
    # re-driven — which is what makes a parked rejoin resumable. A clean rejoin
    # hands back the children; trouble goes to the owner's condition strategy as
    # a `Muster`, which deconstructs the same way a `Trouble` does.
    #
    # An owner blocked on a waiting member is itself waiting (ADR-0020), as it
    # is behind a waiting excursion: the roll is not decided while a member is
    # parked on a wake that can be waited out, so nothing reaches the strategy.
    def rejoin(detached, on_error: nil, &handler)
      party = detached.is_a?(Array) ? detached : [detached]
      roll = RollCall.new(party, conveyance: journey_conveyance, children: journey_children,
                          waits: journey_waits?)
      muster = roll.call
      awaited = roll.awaited
      throw(:journey_outcome, Outcome.waiting(awaited)) if awaited
      return muster.arrived if muster.clean?

      ConditionStrategy.for(on_error:, handler:, journey: self).call(muster)
    end

    # ── Succession (ADR-0016) ─────────────────────────────────────────────────
    #
    # Nesting is `fork`: the parent stays on the stack and waits. A **relay** is
    # the tail call — a journey hands its remaining work to a *different*
    # journey and does not come back. No frame is added and nobody waits, which
    # is what keeps a long-lived program-shaped journey from accumulating a frame
    # per phase it will never return through. Read it as a tail call.
    #
    #   stage def authenticate = relay(GatheringRequirements, session:)
    #
    # It sets a **provisional successor**, committed only if the stage completes
    # — the same rule as a provisional next stage, so no new outcome state and no
    # new terminal shape. The predecessor reaches `:finished` normally and the
    # conveyance loops onto the successor from there: a succession is a tail
    # call, not a return-value protocol, so `traverse` still answers `self` and
    # nothing about the caller's contract moves.
    # Which references are held, and the provisional-until-committed rule over
    # them, are the `Succession`'s (ADR-0025).
    def relay(target, *args, **kwargs)
      journey_succession.nominate(Excursion.new(journey: self, target:, args:, kwargs:).nominate)
      self
    end

    # Public machinery on the `journey_do_stage` precedent: the boundary where a
    # succession commits is the one moment both journeys are in hand, so the
    # predecessor reaches its successor's link through here.
    def journey_succession = @journey_succession ||= Succession.new(journey: self)

    def journey_successor = journey_succession.successor

    def journey_predecessor = journey_succession.predecessor

    def journey_last = journey_succession.last

    # Public machinery on the `journey_do_stage` precedent, because the strict
    # drive asks it of the *end of the chain* rather than of itself.
    def journey_raise_error
      err = journey_error
      raise err if err.is_a?(Exception)
      raise JourneyError.new(err, journey: self)
    end

    # ── The transactional step primitive ─────────────────────────────────────

    # Public so conveyances and bespoke drivers can drive it, but namespaced
    # and alias-free: it is machinery, not journey-author API. Performs exactly
    # one stage and returns the stage name it attempted; what that crossing is
    # made of is the `Attempt`'s (ADR-0025). Arriving at :finished is itself the
    # terminal "attempt" — tolerated once so a driving loop can stop on its own
    # observation of `finished?`; any further attempt is misuse.
    def journey_do_stage
      Journey.in_flight(self) do
        current = journey_cursor
        next journey_settle_at_rest if current == FINISHED

        Hole.outside { Attempt.new(journey: self, stage: current).make }
        current
      end
    end

    # Public machinery on the `journey_do_stage` precedent: an `Attempt` records
    # what its stage came to, and every register downstream reads it from here.
    def journey_record_outcome(outcome) = @journey_outcome = outcome

    # Public machinery on the `journey_do_stage` precedent: an `Attempt` runs its
    # stage's body inside this. It counts that attempt's asks per address while
    # the body runs, and drops them when the attempt ends, however it ends, a
    # raise included, so nothing about an attempt outlives it (ADR-0038).
    # Attempts on one journey never nest, and while one is open every ask of
    # this journey is that attempt's: nothing asks it from another fiber.
    def journey_attempting
      @journey_attempt_asks = Hash.new(0)
      yield
    ensure
      @journey_attempt_asks = nil
    end

    # ── Callback seam (1a) ───────────────────────────────────────────────────

    def journey_around_stage(_name) = yield

    # ── Conveyance ───────────────────────────────────────────────────────────

    # The framework's own two, and the stepping loop both of them walk is
    # `InlineConveyance`'s.
    def self.inline_conveyance(journey, &) = conveyance(:inline).call(journey, &)

    # A Symbol names a registered conveyance (ADR-0013), because the registry decides
    # and nothing sniffs a type. Anything else is taken as the
    # conveyance itself.
    def self.conveyances
      @conveyances ||= { inline: InlineConveyance.new, fiber: FiberConveyance.new }
    end

    def self.conveyance(name)
      return name unless name.is_a?(Symbol)

      conveyances.fetch(name) { raise StageError, "unknown conveyance #{name.inspect}" }
    end

    # The fiber kit (ADR-0021), handed out as a pair because it only works as one:
    # the conveyance runs every drive as a guest of the concierge, and the
    # concierge is the desk they are all guests of. Derived like any other outfit
    # — from whatever is in effect, never manufactured — so an application that
    # has already made its choices keeps them and changes how it waits.
    #
    #   Journey.outfitted(Journey.fiber_outfit) { run.traverse }
    #
    # A fresh desk per call is the default because one desk per tree is the whole
    # virtual-clock and one-`select` story (ADR-0013); hand one in when the caller is
    # the one who wants to hold the clock, which is what a spec does.
    def self.fiber_outfit(from: ambient_outfit, concierge: FiberConcierge.new)
      from.with(conveyance: conveyance(:fiber), concierge:)
    end

    # What a private journey wears (ADR-0012): one driven by an action with no
    # journey in hand, an adapter's or a haven's own, or a fact's default.
    # Derived from whatever is in effect, so listeners, courier, minter and
    # posture still reach it; driven inline, because the action answers
    # synchronously and must not nest a fiber drive; and answered by nothing
    # around it, because no enclosing provisioner or enactor is the action's to
    # lend — a drive under a bench would otherwise answer its needs from the
    # bench's provisions and keep its effects from the world. Built per call:
    # the ambient outfit is fiber-local. `seams` are the private journey's own,
    # such as the companions its action answers from.
    def self.private_outfit(from: ambient_outfit, **seams)
      from.with(conveyance: conveyance(:inline), provisioner: NullProvisioner.new,
                enactor: NullEnactor.new, **seams)
    end

    # ── Guides (ADR-0015) ────────────────────────────────────────────────────
    #
    # The registration surface an application writes to; the registry itself and
    # the rules for engaging a guide are `Guides`' (ADR-0025).

    def self.guides = Guides.registry

    def self.guide(name, klass = nil, &) = Guides.register(name, klass, &)

    # How every named thing here resolves: the registry first, then the
    # framework's own naming convention. `retries:` finds `RetriesGuide` and
    # `on_error: :return` finds `ReturnStrategy` with nothing registered at all,
    # so what this framework ships is reachable by convention while an
    # application still gets a registry for names that are not constants. The
    # lookup does not inherit, so a same-named constant outside this namespace
    # can never be mistaken for one of ours.
    #
    # The camelization is hand-rolled rather than ActiveSupport's: this is
    # framework code on the far side of ADR-0023's line, and reaching for Rails to
    # capitalize a word would be a dependency bought at a preposterous price.
    def self.by_name(name, suffix)
      constant = :"#{constant_name(name)}#{suffix}"
      const_get(constant, false) if const_defined?(constant, false)
    end

    # Hand-rolled for the reason above: framework code on the far side of
    # ADR-0023's line does not reach for Rails to capitalize a word.
    def self.constant_name(name) = name.to_s.split("_").map(&:capitalize).join

    # A journey class with nothing declared on it, for the two constructors that
    # build one at runtime: `journey { … }` and a promoted body (ADR-0012).
    def self.blank_journey_class = Class.new.tap {|klass| klass.include(self) }

    alias_method :conveyance, def journey_conveyance
      @journey_conveyance || journey_own_outfit&.conveyance ||
        self.class.journey_default_conveyance || Journey.ambient_outfit.conveyance ||
        Journey.conveyance(:inline)
    end

    attr_writer :journey_conveyance
    alias conveyance= journey_conveyance=

    # ── Outfit (ADR-0013) ─────────────────────────────────────────────────────
    #
    # The outfit is where the ambient default for every seam lives: the
    # conveyance, the provisioner, the enactor, the launch strategy, how a
    # child's trouble reads, and the listeners watching. Two rungs, the shape
    # every ambient default here has — a process-wide seed a host configures
    # once, and a fiber-local one a request, a job, or an example layers over it
    # without disturbing the rest of the process.

    def self.ambient_outfit = ambient_outfit_override || default_outfit

    # The fiber-local rung alone — nil where nothing has layered over the
    # process-wide seed — so a caller that saves and restores it plants no
    # fiber-local that was not there.
    def self.ambient_outfit_override = Fiber[:journey_ambient_outfit]

    def self.ambient_outfit=(outfit)
      Fiber[:journey_ambient_outfit] = outfit
    end

    # Scoped derivation: what a host does at a request boundary and a spec does
    # around an example. Restores whatever was in effect, including nothing.
    def self.outfitted(outfit)
      previous = ambient_outfit_override
      self.ambient_outfit = outfit
      yield
    ensure
      self.ambient_outfit = previous
    end

    # The process-wide kit, wearing whatever diagnostic posture the seed names
    # (ADR-0011). The posture is put on here rather than in the seed's writer so
    # a host may set the two in either order, and the derived outfit is
    # remembered — a host names its posture once at boot, and every journey
    # after that picks the listeners up without deriving again.
    # :reek:NilCheck — an unseeded posture is no posture, not a named one.
    def self.default_outfit
      seeded = @default_outfit ||= Outfit.null
      posture = default_diagnostics
      return seeded if posture.nil? || seeded.posture == posture

      @default_outfit = seeded.with(diagnostics: posture)
    end

    def self.default_outfit=(outfit)
      @default_outfit = outfit
    end

    # Public machinery on the `journey_do_stage` precedent, and deliberately
    # alias-free: a stage body has no business holding an outfit, it names what
    # it wants changed on the verb.
    def journey_outfit = @journey_outfit || Journey.ambient_outfit
    attr_writer :journey_outfit

    # One somebody installed *here*, as distinct from falling back to the
    # ambient — the difference is what decides whether an outfit's choice
    # outranks a class's own declaration or defers to it (ADR-0013's ladder).
    def journey_own_outfit = @journey_outfit

    # ── Condition strategy (ADR-0014) ─────────────────────────────────────────────
    #
    # ADR-0013's ladder, most specific first: what this drive was told, what an outfit
    # somebody installed here says, what the class declared, what the ambient
    # outfit prefers. Every rung is the *owner's* declaration — a child never
    # chooses what its trouble means to whoever sent it — and a class that
    # requires a particular reading pins its own rung above the app's preference
    # and below a deliberate derivation.

    def journey_on_error
      @journey_on_error || journey_own_outfit&.on_error ||
        self.class.journey_default_on_error || Journey.ambient_outfit.on_error || :propagate
    end
    attr_writer :journey_on_error

    # ── Driving conveniences ─────────────────────────────────────────────────

    # `to:` drives until the cursor parks ON the named stage (about to run
    # it); `through:` drives until the named stage has just committed. A
    # snag or arrival at :finished still stops traversal naturally before
    # the target — callers assert on state afterward. What the call site's
    # keywords settle, and in what order, is the `Drive`'s (ADR-0025).
    # :reek:BooleanParameter — `wait:` names one of two drive styles, and the
    # blocking one is the default a caller omits.
    alias_method :traverse, def journey_traverse(conveyance_arg = nil, to: nil, through: nil,
                                                 outfit: nil, listeners: nil, wait: true, **kit)
      Drive.new(journey: self, conveyance: conveyance_arg, to:, through:, outfit:, listeners:,
                wait:, kit:).run
      self
    end

    # Public machinery on the `journey_do_stage` precedent: a drive's terms
    # travel with it into every child it drives (ADR-0017), so they are the
    # journey's to hold even though the drive is what settles them.
    # :reek:BooleanParameter — see `journey_traverse`.
    def journey_drive_terms(listeners:, wait:)
      @journey_drive_listeners = listeners if listeners
      @journey_waits = wait
    end

    # A successor is driven by the drive that reached it (ADR-0016), so it
    # takes that drive's terms: a job that asked not to be made to wait is not
    # made to wait by the journey its run handed on to.
    def journey_pass_drive_terms(successor)
      successor.journey_drive_terms(listeners: @journey_drive_listeners, wait: @journey_waits)
    end

    # The name-universe targeted traversal and the stage predicates share: the
    # itinerary as this journey computes it, plus its class's diversions.
    def journey_known_stage?(name)
      itinerary.map(&:to_sym).include?(name) ||
        self.class.journey_diversions.include?(name)
    end

    # Where this journey's own drives stop, in addition to whatever a drive
    # itself names (`Drive#stopping_bounds` merges the two, ADR-0029).
    # Unlike a drive's terms (ADR-0017), a bound does not descend into
    # children: it names a stage on *this* journey's own itinerary, and
    # `:arrive` is on every itinerary. Deliberately alias-free — machinery,
    # not journey-author API (the `journey_do_stage` precedent).
    attr_reader :journey_bound

    # :reek:NilCheck — nil is how a caller clears the standing bound.
    def journey_bound=(bound)
      @journey_bound = bound && validated_bound(bound)
    end

    # Every drive passes through here, which is where the class-level
    # declaration checks land: a leftover docket (ADR-0007) queued for a
    # declaration that never came, a family's charter requirement (ADR-0006)
    # that this class never met, and a `default_of:` that names no block it
    # can run (ADR-0040), found by resolving every need's default block. Each
    # would otherwise sit silent in a class body.
    def journey_guard_disposability
      klass = self.class
      declarations = klass.journey_declarations
      declarations.assert_docket_consumed!
      declarations.assert_charter_required!
      defaults = declarations.need_defaults
      klass.journey_needs.each_key { defaults.block_for(_1) }
      return unless journey_over?
      raise StageError, "journey already #{journey_failed? ? "failed" : "finished"} (#{journey_class_label})"
    end

    # :reek:BooleanParameter — see `journey_traverse`.
    alias_method :traverse!, def journey_traverse!(conveyance_arg = nil, to: nil, through: nil,
                                                   outfit: nil, listeners: nil, wait: true, **kit)
      journey_traverse(conveyance_arg, to:, through:, outfit:, listeners:, wait:, **kit)
      # The end of the chain, not this journey: a predecessor that handed its
      # remaining work on finished cleanly, and a caller asking for the strict
      # form wants to hear about where that work actually got to (ADR-0016).
      last = journey_last
      last.journey_raise_error if last.journey_error?
      self
    end

    # :reek:BooleanParameter — see `journey_traverse`.
    alias_method :continue, def journey_continue(outfit: nil, listeners: nil, wait: true, **kit)
      Drive.new(journey: self, outfit:, listeners:, wait:, kit:).step
      self
    end

    # ── Launch (unchanged semantics: where/when, not how) ────────────────────

    # A launch strategy either arranges for this journey to run or raises
    # `LaunchRefused`. It never answers falsely and leaves the caller to notice:
    # a caller that redirects to a status page has no other way to learn the run
    # will never move. Truthiness is deliberately not the signal — a strategy
    # returning nil has not lied, and one queue adapter's `false` is an artifact
    # of that adapter, not the protocol.
    def launch = launch_strategy.call(self)

    # ADR-0013's ladder, most specific first: what this journey was told, what
    # the outfit in effect says, and the process-wide seed underneath. The
    # middle rung is the scoped one — `ambient_outfit` is fiber-local, so a
    # request, a job or an example layers a strategy over the process without
    # disturbing anything else running in it. The bottom rung is a *default*, and
    # is named for that, because a seed and a scope sharing one name is how they
    # get confused.
    def launch_strategy
      @launch_strategy || journey_outfit.launch_strategy || Journey.default_launch_strategy
    end

    attr_writer :launch_strategy

    # How many stage attempts a harness-driven tree may take before the loop is
    # called what it is (ADR-0019). Generous by default, because a legitimately long
    # walk exists; an example that needs more says so for itself.
    def self.test_step_cap = @test_step_cap ||= 100

    def self.test_step_cap=(cap)
      @test_step_cap = cap
    end

    # The process-wide seed, the same shape and the same name as
    # `default_outfit`: what a journey launches through when nothing nearer has
    # said otherwise. A host sets it once at boot.
    #
    # It is deliberately *not* fiber-scoped, and needs no second scoping
    # mechanism of its own: `ambient_outfit` is already that, and a fourth rung
    # under a three-rung ladder would only be another place to look. Anything
    # narrower than the whole process — a request, a job, an example — derives
    # an outfit instead:
    #
    #   Journey.outfitted(Journey.ambient_outfit.with(launch_strategy: refusing)) { ... }
    def self.default_launch_strategy = @default_launch_strategy ||= InlineLaunchStrategy.new

    def self.default_launch_strategy=(strategy)
      @default_launch_strategy = strategy
    end

    # The process-wide diagnostic posture (ADR-0011), the same shape and the same
    # name as `default_launch_strategy`: the bundle of checking listeners an
    # outfit picks up when nothing nearer has said otherwise. A host sets it once
    # at boot — `:development` in a dev boot, nothing in production. Anything
    # narrower derives an outfit with `with(diagnostics:)`.
    def self.default_diagnostics = @default_diagnostics

    def self.default_diagnostics=(posture)
      @default_diagnostics = posture
    end

    # ── Snapshot (frozen, detached; ADR-0008) ────────────────────

    # `version` (ADR-0009) defaults to 1 so every hand-built Snapshot (test
    # rehydration helpers) that predates schema versioning keeps working
    # unchanged; #snapshot always stamps the
    # capturing class's own current snapshot_version explicitly. `enacted`
    # (ADR-0006) defaults empty on the same principle — a snapshot that predates
    # the register restores as a journey that has handed nothing over, which
    # needs no upcaster.
    Snapshot = Data.define(:cursor, :log, :error, :failed, :members, :version, # rubocop:disable Lint/DataDefineOverride
                           :enacted, :wait) do
      def initialize(version: 1, enacted: EMPTY_ENACTED, wait: nil, **rest) = super
    end

    # A need's own default and the rung that names it in `need_resolved`.
    OwnDefault = Data.define(:callable, :via)
    private_constant :OwnDefault

    include Snapshottable, Listenable

    # What this journey's class declared (ADR-0025). A journey included through a
    # module that never extended the DSL onto its host class still enacts and
    # resolves needs; it simply has nothing declared to hold it to. Public
    # machinery on the `journey_do_stage` precedent — a `Handover` reads the
    # declaration it is being held to.
    # :reek:ManualDispatch — conditional dispatch checks for optional capability.
    def journey_declarations
      klass = self.class
      klass.respond_to?(:journey_declarations) ? klass.journey_declarations : Declarations.undeclared
    end

    # The answer a need's own default gives when asked `name` (and
    # `instance`) with nothing provided: the declared block (its own or the
    # one it shares) or the raw `name!` method, run as the journey runs it,
    # with `journey_answering_need` naming the need while it runs. Public
    # machinery, so a spec can prove a default by itself.
    def journey_default_for(name, *instance)
      address = journey_need_address(name, instance)
      key = address.name
      default = journey_own_default(key) or
        raise UnmetNeed, "#{journey_class_label} declares no default " \
                         "for need #{address.reported}"

      journey_run_default(default.callable, address)
    end

    private

    # Fills the Telemetry mixin's subject hook, so every event a run emits
    # carries the join key without each emitter repeating it.
    def telemetry_subject = Journey.identity_of(self)

    def validated_bound(bound)
      raise ArgumentError, "expected a Bound, got #{bound.class}" unless bound.is_a?(Bound)

      stage = bound.stage
      raise StageError, "unknown stage #{stage.inspect} for #{journey_class_label}" unless
        journey_known_stage?(stage)

      bound
    end

    def journey_registered_needs = journey_declarations.needs

    # :reek:ControlParameter — control argument determines resolution path.
    # A `nil` answer counts as unprovided, matching the excursion paths: a plain
    # Hash is a condoned provisioner and answers `nil` for every key it was
    # never given, so treating that as a provision would silently swallow the
    # need's own default — including a default that writes a durable record.
    # The trade: a provisioner cannot deliberately provide nil; a need whose
    # value may legitimately be nil says so in its default block.
    # :reek:NilCheck
    def journey_resolve_need(address, inline_default)
      key = address.name
      journey_refuse_self_ask!(address)
      journey_refuse_unaskable_need(key)
      inline_call = !inline_default.nil?
      provided = journey_provisioner_answer(address)
      unless provided.nil? || provided.equal?(UNSET)
        return journey_notify_need(address, via: :provisioner, inline: inline_call) { provided }
      end

      if inline_call
        return journey_notify_need(address, via: :inline, inline: true) do
          journey_run_default(inline_default, address)
        end
      end
      default = journey_own_default(key) or
        raise UnmetNeed, "unprovided need #{address.reported} for #{journey_class_label}"

      journey_notify_need(address, via: default.via, inline: false) do
        journey_run_default(default.callable, address)
      end
    end

    # The refusals every ask of `key` meets, whatever its address: a
    # companion's default asks no need, a chartered journey asks only what
    # it declared, and a fresh need is not asked from its own default.
    def journey_refuse_unaskable_need(key)
      journey_refuse_need_in_companion_default(key)
      journey_assert_declared_need(key)
      journey_refuse_fresh_self_ask!(key)
    end

    def journey_need_address(name, instance) = UnaddressableNeed.translate { Need.coerce(name, *instance) }

    # A name declared fresh is asked only through `need_fresh`, with or
    # without an instance. `written` is the name as the author spelled it, so
    # the `@` form is quoted as written.
    def journey_refuse_need_of_fresh!(key, written)
      return unless journey_declarations.fresh_need?(key)

      named = key.inspect
      raise StageError, "need(#{written.to_sym.inspect}) on #{journey_class_label}: " \
                        "#{named} is declared fresh, so every ask is a new question; ask need_fresh(#{named})"
    end

    def journey_fresh_ask
      FreshAsk.new(declarations: journey_declarations, minter: journey_outfit.minter,
                   label: journey_class_label, refuse_unaskable: method(:journey_refuse_unaskable_need))
    end

    # The `@` form assigns one ivar, which cannot hold every instance's
    # answer. The name is checked first, so the refusal prints only a valid one.
    def journey_need_into_ivar(written, instance, default)
      address = journey_need_address(written.delete_prefix("@").to_sym, [])
      key = address.name
      journey_refuse_need_of_fresh!(key, written)
      ivar = journey_declarations.needs[key]&.ivar_name || :"@#{key}"
      if instance.any?
        raise StageError, "need(:#{ivar}, …): an instanced ask has no backing ivar; " \
                          "assign its answer yourself"
      end

      instance_variable_set(ivar, journey_resolve_need(address, default))
    end

    # A provisioner that answers `for_need` is handed the whole address. Any
    # other (a Hash, a lambda, NullProvisioner) is asked by name, and its
    # answer serves every instance, which is what a name-level answer means.
    # :reek:ManualDispatch :reek:FeatureEnvy — opting into the richer protocol
    # is the seam's own contract, as `for_excursion` is.
    def journey_provisioner_answer(address)
      provisioner = journey_provisioner
      provisioner.respond_to?(:for_need) ? provisioner.for_need(address) : provisioner[address.name]
    end

    def journey_need_default(callable, address)
      NeedDefault.new(callable, address:, label: journey_class_label)
    end

    # The shelf is never a snapshot member, so a restored journey starts with
    # an empty one and resolves its companions again.
    def journey_companion_shelf
      @journey_companion_shelf ||= CompanionShelf.new(
        declared: journey_declarations.companions,
        answer: ->(key) { journey_companion_answer(key) },
        evaluate: ->(default) { instance_exec(&default) },
        label: journey_class_label,
        guard: ->(key, companion, surface) { journey_guard_companion(key, companion, surface) }
      )
    end

    # A companions source that guards (the test bench) hands back the
    # companion behind its declared surface; any other hands it back as it is.
    # :reek:ManualDispatch :reek:FeatureEnvy — opting into the richer protocol
    # is the seam's own contract, as `companion_for` is.
    def journey_guard_companion(key, companion, surface)
      source = journey_outfit.companions
      source.respond_to?(:guard_companion) ? source.guard_companion(key, companion, surface) : companion
    end

    # A companion's default never asks a need (ADR-0037): every need
    # resolution asks here first.
    def journey_refuse_need_in_companion_default(key) = @journey_companion_shelf&.refuse_need(key)

    # A source answering `companion_for` is told which journey reads, so it
    # can ask `journey_answering_need`; any other answers `[]`, as a Hash does.
    # :reek:ManualDispatch :reek:FeatureEnvy — a companions source opting
    # into the richer protocol is the seam's own contract, as `for_excursion`
    # is for a provisioner.
    def journey_companion_answer(key)
      source = journey_outfit.companions
      source.respond_to?(:companion_for) ? source.companion_for(key, journey: self) : source[key]
    end

    # A default run as the journey runs it, with `journey_answering_need`
    # naming its need while it runs.
    def journey_run_default(callable, address)
      journey_answering(address) do
        Hole.within(:query) { journey_need_default(callable, address).call(self) }
      end
    end

    # Pops rather than clears: a need asked inside another need's default
    # hands the outer one back once it resolves.
    def journey_answering(address)
      journey_asks_answering.push(address)
      yield
    ensure
      journey_asks_answering.pop
    end

    # Every ask whose default is running, outermost first.
    def journey_asks_answering = @journey_asks_answering ||= []

    # A self-ask is an ask its own default, directly or through other
    # defaults, is still answering; it would recurse without end. Another
    # instance of the same name is another question, and answers.
    def journey_refuse_self_ask!(address)
      cycle_start = journey_asks_answering.index { _1.matches_exactly?(address) } or return

      journey_raise_self_ask(address.reported, cycle_start)
    end

    # Every fresh ask mints a new instance, so no address repeats: a fresh
    # self-ask is found by name, before the mint, so a refused ask consumes
    # no instance.
    def journey_refuse_fresh_self_ask!(key)
      return unless journey_declarations.fresh_need?(key)

      cycle_start = journey_asks_answering.index { _1.name == key } or return
      journey_raise_self_ask(key.inspect, cycle_start)
    end

    def journey_raise_self_ask(asked, cycle_start)
      chain = [*journey_asks_answering.drop(cycle_start).map(&:reported), asked].join(" → ")
      raise StageError, "need #{asked} on #{journey_class_label}: asked again while its own " \
                        "default answers it (#{chain}); a default never asks its own need (ADR-0037)"
    end

    # The raw form is the need's own last rung (ADR-0007): `item_repository!` is the
    # unmediated read, `item_repository` the accessor that resolves through the
    # seam. Naming the rung this way needs no visibility probe: no generated
    # method could be mistaken for the default.
    # :reek:ManualDispatch — the raw method's presence is what the ladder asks.
    def journey_raw_default?(key) = respond_to?(:"#{key}!", true)

    # The default `key` runs with nothing provided: its declared block, its
    # own or one it shares, ahead of its raw `name!` method; nil when it has
    # neither.
    def journey_own_default(key)
      block = journey_declarations.need_defaults.block_for(key)
      return OwnDefault.new(callable: block, via: :declared) if block

      OwnDefault.new(callable: method(:"#{key}!"), via: :raw) if journey_raw_default?(key)
    end

    # need_resolved (ADR-0011) fires once resolution actually succeeds — never
    # on the raising unmet-need path, which never resolved anything.
    # `via:` names the rung that answered — :provisioner, :inline (a block at the
    # call site), :declared (the macro's block), or :raw (the `name!` method).
    # `provided:` is the same fact asked as a predicate, and stays because
    # listeners written before the rung had a name still read it.
    # `inline:` is a second, independent fact `via:` cannot carry alone: whether
    # a block was given at *this* call site, regardless of which rung actually
    # answered. A provisioner rung (a bench stand-in or archetype, say) can
    # answer ahead of an inline block that would have shadowed a declared
    # default — `via: :provisioner` either way — so a listener asking "was this
    # call site shadowing a declaration" needs this, not `via:`.
    # `need:` is the name; `address:` is the Need asked, whose instance can be
    # a domain id, so a listener reads it and never logs or serializes it.
    # `attempt_ask_count:` is how many times the running stage attempt has now
    # asked this address, and is present only inside an attempt: an ask
    # outside one belongs to no attempt.
    def journey_notify_need(address, via:, inline:)
      value = yield
      journey_notify(:need_resolved, need: address.name, address:,
                                     provided: via == :provisioner, via:, inline:,
                                     **journey_attempt_ask_payload(journey_tally_attempt_ask(address)))
      value
    end

    # How many times the running attempt has now asked `address`; nil outside
    # an attempt, where nothing is tallied.
    def journey_tally_attempt_ask(address)
      asks = @journey_attempt_asks
      asks[address] += 1 if asks
    end

    # The tally rides `need_resolved` only inside an attempt.
    def journey_attempt_ask_payload(count) = count ? { attempt_ask_count: count } : {}

    # One effect's crossing, from the declaration check to the ledger record
    # (ADR-0025). `enacted?`/`enacted_at` build one purely to ask what makes an
    # entry distinct, which is the same question the crossing itself asks.
    def journey_handover(key, args, kwargs) = Handover.new(journey: self, key:, args:, kwargs:)

    # Distinct from `UnmetNeed`, which is a declared need nobody satisfied: this
    # is a key the macro never declared at all (ADR-0006).
    def journey_assert_declared_need(key) = journey_declarations.assert_declared_need(key)

    # Shared validation for at?/past?/ahead_of? (ADR-0002) — same name-universe
    # `journey_known_stage?` already gives to:/through:, so a typo raises the
    # same way it does there.
    def journey_validated_stage(name)
      sym = name.to_sym
      raise StageError, "unknown stage #{sym.inspect} for #{journey_class_label}" unless
        journey_known_stage?(sym)

      sym
    end

    # First call after arriving at :finished settles quietly (telemetered but
    # unlogged); a repeat call means the caller is driving past a journey it
    # already observed as finished.
    def journey_settle_at_rest
      raise StageError, "traverse on a finished journey (#{journey_class_label})" if @journey_settled

      @journey_settled = true
      journey_notify(:stage_committed, stage: FINISHED)
      FINISHED
    end

  end
  # rubocop:enable Metrics/ModuleLength
end

# At the bottom because each of these reopens or includes `Journey`, so the
# module has to exist first. None of them is registered anywhere: they are
# reachable by the naming convention `by_name` applies, which is the point of
# having one.
require "journeys/propagate_strategy"
require "journeys/return_strategy"
require "journeys/backoff"
require "journeys/retries_guide"
require "journeys/sweep"
require "journeys/test_bench"
