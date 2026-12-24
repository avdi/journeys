# frozen_string_literal: true

module Journeys
  module Journey
    # Everything a journey *class* declared, and the rules about declaring
    # (ADR-0025): the itinerary and its diversions, the needs, companions,
    # enactments, and excursions, the snapshot members and their schema
    # version, the declared terminal errors, the charter switches, and the
    # one-shot `docket`.
    #
    # One object rather than a dozen class ivars, because the class side kept
    # re-deriving the same two rules for each registry: **declarations are
    # inherited by copy** (a subclass starts from its parent's and diverges), and
    # **an option nobody reads is a silent failure**. Holding them here means the
    # macros in `Journey::ClassMethods` shrink to what only they can do — parse a
    # declaration's arguments and define methods — and hand the rest over.
    #
    # The owner is held for one reason: every rule this object enforces fails
    # with a message that has to name the class that broke it.
    #
    # :reek:TooManyInstanceVariables — the registries are the state; a class's
    # declarations are genuinely this many separate things.
    # :reek:TooManyMethods — a reader plus a rule per registry.
    # :reek:DataClump — (key, entry) is what a registry write *is*, once per
    # registry, and bundling it would name the pair without adding a thing.
    class Declarations
      # A journey mixed into a class that never got the DSL still resolves needs
      # and enacts; it simply has nothing declared to hold it to.
      def self.undeclared = @undeclared ||= new(owner: nil).freeze

      # :reek:ManualDispatch — a plain Ruby `respond_to?` check in place of
      # ActiveSupport's `try` (ADR-0023): a superclass outside the DSL answers
      # no declarations to inherit.
      def self.for(owner)
        superclass = owner.superclass
        inherited = superclass.journey_declarations if superclass.respond_to?(:journey_declarations)
        fresh = new(owner:)
        inherited ? fresh.inherit(inherited) : fresh
      end

      NEED_OPTIONS = [:as, :fresh, :ivar, *NeedDeclaration::SHARED_DEFAULT].freeze
      COMPANION_OPTIONS = %i[optional].freeze
      RECEIVE_OPTIONS = %i[matching].freeze

      attr_reader :stages, :diversions, :needs, :companions, :enactments, :excursions, :receives,
                  :snapshot_members, :terminal_errors, :upcasters,
                  :chartered_enactments_required_by, :chartered_needs_required_by,
                  :chartered_companions_required_by

      def initialize(owner:)
        @owner = owner
        @stages = []
        @diversions = []
        @needs = {}
        @companions = {}
        @enactments = {}
        @excursions = {}
        @receives = {}
        @snapshot_members = {}
        @terminal_errors = TerminalErrors.new
        @upcasters = {}
        @enactments_chartered = false
        @needs_chartered = false
        @companions_chartered = false
      end

      # **Declarations are inherited by copy**: a subclass starts from its
      # parent's and diverges. Every declaration but an excursion's is a value,
      # so a subclass's re-declaration replaces its own copy and never touches
      # the parent's; excursion entries are copied so merging onto one never
      # writes through. Paperwork in flight (the docket) is deliberately not copied — it
      # is transient.
      # :reek:FeatureEnvy — copying is inherently about the other side.
      def inherit(other)
        @stages = other.stages.dup
        @diversions = other.diversions.dup
        @needs = other.needs.dup
        @companions = other.companions.dup
        @enactments = other.enactments.dup
        @excursions = other.excursions.transform_values(&:dup)
        @receives = other.receives.dup
        @snapshot_members = other.snapshot_members.dup
        @terminal_errors = other.terminal_errors.dup
        @snapshot_version = other.snapshot_version
        @upcasters = other.upcasters.dup
        @enactments_chartered = other.enactments_chartered?
        @needs_chartered = other.needs_chartered?
        @companions_chartered = other.companions_chartered?
        @chartered_enactments_required_by = other.chartered_enactments_required_by
        @chartered_needs_required_by = other.chartered_needs_required_by
        @chartered_companions_required_by = other.chartered_companions_required_by
        self
      end

      # ── Registries ─────────────────────────────────────────────────────────

      def need(declaration)
        key = declaration.name
        claim_name(key, :need)
        @needs[key] = declaration
      end

      def declares_need?(key) = @needs.key?(key)

      # Whether `key` is declared `fresh:`, so every ask of it is a new
      # question, asked only through `need_fresh`.
      def fresh_need?(key) = declares_need?(key) && @needs.fetch(key).fresh

      # The default blocks the needs run, their own or ones they share
      # through `default_of:`, and the needs those chains end at, resolved
      # against the needs as they stand (ADR-0040).
      def need_defaults = NeedDefaults.new(needs: @needs, owner: @owner)

      def companion(declaration)
        key = declaration.name
        claim_name(key, :companion)
        @companions[key] = declaration
      end

      def declares_companion?(key) = @companions.key?(key)

      # A name is a need or a companion, never both (ADR-0037). An `@`-form need
      # defines no reader, so the fabricator cannot see the clash; it is
      # refused here, before a declaration authors anything.
      def claim_name(key, claimant)
        holder = name_holder(key) || claimant
        return if holder == claimant

        name = key.inspect
        raise StageError,
              "#{claimant} #{name} on #{Journey.class_label(@owner)}: " \
              "#{name} is already a #{holder}; a name is one or the other"
      end

      # What was declared for `key`, or a blank declaration standing in for a
      # name nothing declared. The stand-in is never stored.
      def enactment(key) = @enactments.fetch(key) { EnactmentDeclaration.new(name: key) }

      # `enactment`, for a handover an instance of the class `by` makes, whose
      # stand-in refuses a name outside the grammar as a `StageError`.
      def handed_over_enactment(key, by:)
        @enactments.fetch(key) { EnactmentDeclaration.handed_over(key, by:) }
      end

      # Stores a finished declaration under its name; `enactment` is the read side.
      def enact(declaration) = @enactments[declaration.name] = declaration

      def declares_enactment?(key) = @enactments.key?(key)

      def raw_enactment_name(key) = :"#{key}!"

      def guaranteed_enactments
        @enactments.filter_map {|key, declaration| key if declaration.guaranteed }
      end

      def excursion(key, entry) = @excursions[key] = entry

      def declares_excursion?(key) = @excursions.key?(key)

      # A declared appetite for mail (ADR-0019). They are **not** chartered: a receive is
      # an appetite, not an obligation, and `guaranteed:` has no analogue here.
      # They register so the verification instrument and the ADR-0011 diagnostics can
      # see them — a dead receive declaration is reportable the way a dead
      # enactment is.
      def receive(declaration) = @receives[declaration.name] = declaration

      def declares_receive?(key) = @receives.key?(key)

      # What was declared for `key`, or a blank declaration standing in for a
      # name nothing declared. The stand-in is never stored.
      def receive_declaration(key) = @receives.fetch(key) { ReceiveDeclaration.new(name: key) }

      # Declares `name` a snapshot member, or layers `options` over what an
      # earlier declaration of it (here or in an ancestor) said.
      def snapshot_member(name, options)
        key = name.to_sym
        member = @snapshot_members.fetch(key) { SnapshotMember.new(name: key) }
        @snapshot_members[key] = member.declare(options)
      end

      # ── Snapshot schema version (ADR-0009) ──────────────────────────────────────

      # With no argument, the effective version: this class's own declaration,
      # else whatever the ancestry declared, else 1 when nothing ever did.
      def snapshot_version(value = nil)
        @snapshot_version = value if value
        @snapshot_version || 1
      end

      def upcaster(from:, to:, &block) = @upcasters[[from, to]] = block

      def upcaster_between(from, to) = @upcasters[[from, to]]

      # ── The charter (ADR-0006) ────────────────────────────────────────────────

      def charter_enactments! = @enactments_chartered = true
      def charter_needs! = @needs_chartered = true

      # Chartering companions refuses the ones already declared open, and
      # `refuse_open_companion!` refuses each one declared after.
      def charter_companions!
        @companions_chartered = true
        @companions.each {|key, declaration| refuse_open_companion!(key, declaration.surface) }
      end

      def refuse_open_companion!(key, surface)
        return unless @companions_chartered && surface.open?

        raise ArgumentError,
              "#{@owner} charters its companions, so companion #{key.inspect} must declare " \
              "queries:/commands:/transactions: (ADR-0044)"
      end

      def enactments_chartered? = @enactments_chartered
      def needs_chartered? = @needs_chartered

      def companions_chartered? = @companions_chartered

      def require_chartered_enactments(imposer) = @chartered_enactments_required_by = imposer
      def require_chartered_needs(imposer) = @chartered_needs_required_by = imposer
      def require_chartered_companions(imposer) = @chartered_companions_required_by = imposer

      # Required-but-unchartered is caught on the first drive, naming the class
      # that imposed the requirement.
      def assert_charter_required!
        assert_chartered(@chartered_enactments_required_by, @enactments_chartered, :enactments)
        assert_chartered(@chartered_needs_required_by, @needs_chartered, :needs)
        assert_chartered(@chartered_companions_required_by, @companions_chartered, :companions)
      end

      # Enforcement is set arithmetic (ADR-0006): every name a declaration
      # guarantees must be in the ledger at the moment success is recorded.
      def assert_promises_kept(enacted)
        unfulfilled = guaranteed_enactments.reject {|key| enacted.include?(key) }
        return if unfulfilled.empty?

        raise UnfulfilledEnactment.new(klass: @owner, names: unfulfilled)
      end

      def assert_declared_enactment(key)
        return unless @enactments_chartered
        return if @enactments.key?(key)

        raise UndeclaredEnactment,
              "#{@owner} enacted #{key.inspect}, which its charter does not declare"
      end

      # Distinct from `UnmetNeed`, which is a declared need nobody satisfied:
      # this is a key the macro never declared at all.
      def assert_declared_need(key)
        return unless @needs_chartered
        return if @needs.key?(key)

        raise UndeclaredNeed,
              "#{@owner} resolved need #{key.inspect}, which its charter does not declare"
      end

      # ── The docket (ADR-0007) ─────────────────────────────────────────────────

      # A single slot, deliberately: sticky docket state would be `private`-style
      # spooky action at a distance, and adjacency is what makes the Sorbet
      # version of this tolerable rather than mysterious. Transient — a subclass
      # copies declarations, never paperwork in flight.
      #
      # `spelling` is the macro the author actually typed — `docket` or its alias
      # `options` — carried so every error about the paperwork uses the word on
      # the page. Being told "leftover docket" after writing `options` would make
      # the alias a trap rather than the kindness it is meant to be.
      def queue_docket(options, spelling: :docket)
        reject_double_docket(options, spelling)
        @queued_docket = options
        @docket_spelling = spelling
        nil
      end

      def scope_docket(options)
        outer = @docket_scope
        @docket_scope = (outer || {}).merge(options)
        yield
        nil
      ensure
        @docket_scope = outer
      end

      def consume_docket
        queued = @queued_docket || {}
        @queued_docket = nil
        (@docket_scope || {}).merge(queued)
      end

      # A macro that carries no options of its own must not silently swallow
      # paperwork meant for the declaration it composes with: in
      # `enact stage def sweep!` the mediating macro is the one that reads the
      # docket, so putting it innermost is the fix the message names. The
      # *scoped* form is deliberately broad and passes through untouched.
      # :reek:NilCheck — no docket queued and an empty one are the same case
      # here, in place of ActiveSupport's `blank?` (ADR-0023).
      def reject_queued_docket(macro)
        queued = @queued_docket
        spelling = docket_spelling
        @queued_docket = nil
        return if queued.nil? || queued.empty?

        raise ArgumentError,
              "#{spelling} #{queued.keys.inspect} was queued before `#{macro}`, which carries no " \
              "options — declare the mediating macro innermost (`stage enact def name!`) so " \
              "the #{spelling} reaches it"
      end

      # Checked at the first drive rather than at a class-body end hook, so no
      # `method_added`/`TracePoint` machinery is needed to notice paperwork that
      # never reached a declaration.
      # :reek:NilCheck — no docket queued and an empty one are the same case
      # here, in place of ActiveSupport's `blank?` (ADR-0023).
      def assert_docket_consumed!
        queued = @queued_docket
        return if queued.nil? || queued.empty?

        raise StageError,
              "#{@owner} has a leftover #{docket_spelling} #{queued.keys.inspect} — it annotates " \
              "the next declaration, and no declaration followed it"
      end

      # Defaults for a journey whose class never queued one, so the fallback word
      # is the canonical one rather than nil.
      def docket_spelling = @docket_spelling || :docket

      # ── Declaration options ────────────────────────────────────────────────

      # An option nobody reads is the same silent failure the macros exist to
      # end — and with `docket` in play, one queued for an `enact` can land on a
      # `need` instead — so an unrecognized one raises where it was written.
      def validate_need_options!(name, options)
        reject_unknown_options("need #{name.inspect}", options, NEED_OPTIONS)
      end

      def validate_companion_options!(name, options)
        reject_unknown_options("companion #{name.inspect}", options, COMPANION_OPTIONS)
        reject_ivar_companion!(name)
      end

      def validate_receive_options!(name, options)
        reject_unknown_options("receive #{name.inspect}", options, RECEIVE_OPTIONS)
      end

      # Every stage a fault, store fault, or charter may name: the itinerary as
      # declared so far, system stages included, plus the diversions.
      def declared_stage_names
        [:embark, *@stages, :arrive, *@diversions].map(&:to_sym)
      end

      private

      # :reek:FeatureEnvy — the refusal is the name's to answer for.
      def reject_ivar_companion!(name)
        return unless name.to_s.start_with?("@")

        raise ArgumentError,
              "companion #{name.inspect}: a companion is read through its reader; " \
              "it has no @ form"
      end

      def name_holder(key)
        holder, = { need: @needs, companion: @companions }.find {|_, registry| registry.key?(key) }
        holder
      end

      # :reek:FeatureEnvy
      def reject_unknown_options(declaration, options, known)
        unknown = options.keys - known
        return if unknown.empty?

        raise ArgumentError,
              "#{declaration}: unknown option(s) #{unknown.inspect}; known options are #{known.inspect}"
      end

      # :reek:ControlParameter — the requirement and the fact are what it weighs.
      def assert_chartered(required_by, chartered, axis)
        return unless required_by && !chartered

        raise StageError,
              "#{@owner} must charter its #{axis} — `charter :#{axis}` — required by #{required_by}"
      end

      # :reek:FeatureEnvy — the message is about the two dockets, not about self.
      # :reek:NilCheck — no docket queued and an empty one are the same case
      # here, in place of ActiveSupport's `blank?` (ADR-0023).
      def reject_double_docket(options, spelling)
        pending = @queued_docket
        return if pending.nil? || pending.empty?

        raise ArgumentError,
              "#{spelling} #{options.keys.inspect} follows an unconsumed #{docket_spelling} " \
              "#{pending.keys.inspect} on #{@owner} — a #{spelling} annotates the next declaration"
      end
    end
  end
end
