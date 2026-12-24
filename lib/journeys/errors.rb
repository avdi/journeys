# frozen_string_literal: true

require "json"
require "journeys/class_label"

module Journeys
  # The framework's own exception vocabulary. Two families, and which one an
  # error is in decides everything about how the machinery treats it:
  # `StageError` descends from `ScriptError`, so the stage body's
  # `rescue StandardError` never sees it and no retry ever swallows it —
  # misuse of the machinery is a bug in the program, not an outcome of the run.
  # The `StandardError` pair below are the two the failure path *is* meant to
  # see.
  #
  # The names-never-contents promise these messages keep covers the *message*.
  # `ChildFailed` holds the child, `JourneyError` the value, and `ListenerError`
  # the listener — which for a scribe is a store holding the run — so a host
  # whose error reporter serializes an exception's ivars re-opens what the
  # messages close.
  # :reek:TooManyConstants — an exception vocabulary is a list of names.
  module Journey
    # What a trouble value says about itself in a message. An exception message
    # is the one string that reaches an error tracker verbatim, and a provider's
    # refusal can quote the request it refused, which is the episode's transcript — so a value
    # names itself only where naming itself is safe by construction.
    #
    # A Symbol names itself only when `nameable_reason?` vouches for it: a
    # Symbol can be built at runtime from anything, so the host application
    # answers with the reasons it registered, and any other Symbol names its
    # type. `true`, `false` and `nil` are the no-argument `error!`/`fail!`
    # defaults. A Numeric is an id or a count, which a report needs to be worth
    # reading (ADR-0011). Everything else names its type.
    #
    # The store's `error_message` column keeps the prose. That column is the
    # user's own row, two clocks empty it — the purge and the retention sweep —
    # and a host reads it back to say what happened; a tracker has no such
    # reach. The propagate path stores a child's own reason rather than this
    # wrapper, which is how the prose still gets there.
    def self.trouble_reference(value)
      case value
      when Symbol then symbol_reference(value)
      when Numeric, TrueClass, FalseClass, NilClass then value.inspect
      else Journey.class_label(value.class)
      end
    end

    # Which Symbols a raised message may name. With nothing installed, every
    # Symbol; an application whose runs can end on runtime-built Symbols
    # installs its registry here.
    def self.nameable_reason?(symbol) = nameable_reason_check.call(symbol)
    def self.nameable_reason_check = @nameable_reason_check || ->(_symbol) { true }

    def self.nameable_reason_check=(predicate)
      @nameable_reason_check = predicate
    end

    # How an ending is told apart from another by what a caller does about it.
    # A defect wants a fix, a transient failure may want a retry, a client error
    # wants the caller to change what it asked for, and a cancelled run failed
    # without fault — its mandate was withdrawn and nobody is told. The
    # family belongs to the reason a run ended on, not to an exception class:
    # the same exception is terminal in one journey and a retryable snag in
    # another, and only the journey that declares the ending knows which.
    FAMILIES = %i[client transient defect cancelled].freeze

    # What an ending nobody registered a family for is: an exception register, or
    # a Symbol the application does not vouch for, is a fault nobody classified.
    DEFECT = :defect

    # Which family a reason answers to, or nil for anything the application has
    # not registered. With nothing installed, none: the framework knows the
    # families and none of the reasons.
    def self.reason_family(value) = value.is_a?(Symbol) ? reason_family_check.call(value) : nil
    def self.reason_family_check = @reason_family_check || method(:no_family)
    private_class_method def self.no_family(_symbol) = nil

    def self.reason_family_check=(lookup)
      @reason_family_check = lookup
    end

    # The family an ending's value belongs to: its registered reason's, or a
    # defect for anything else — including a family the installed lookup made up,
    # so an event or a level never meets one the framework does not know. What a
    # failed journey, the error it raises and the event it emits answer with.
    def self.family_of(value)
      family = reason_family(value)
      FAMILIES.include?(family) ? family : DEFECT
    end

    def self.symbol_reference(symbol) = nameable_reason?(symbol) ? symbol.inspect : Symbol.name

    # What a listener says about itself where it is not the subject: what it is
    # and where it was written, never what it holds. A listener may hold a
    # store, and a store holds the run.
    #
    # A lambda's class alone says nothing, so its source location is the half
    # worth keeping.
    # :reek:ManualDispatch — only a callable carries a source location, and
    # asking is how one method names both a lambda and an object listener.
    def self.listener_reference(listener)
      kind     = listener.class
      location = listener.source_location if listener.respond_to?(:source_location)
      [Journey.class_label(kind), Journey.source_label(location)].compact.join("@")
    end

    # What an id may look like. A host supplies the id half through
    # `journey_identity`, and it travels to a third party in every event and in
    # an exception message nothing purges — so it is bounded here rather than
    # type-checked. A type admits any content; this admits an identifier.
    ROW_ID = /\A[\w-]{1,64}\z/
    private_constant :ROW_ID

    # The value, if it is shaped like a row id: an Integer, or a String or
    # Symbol `ROW_ID` admits. Nil for anything else, so a value that could
    # carry content is never recorded as an identifier.
    def self.row_id(value) = (value if value in Integer | ROW_ID)

    # How a run is named in an event, a report or a message. The class half is
    # read off the class, which cannot lie and cannot raise. The id half is
    # rebuilt rather than forwarded: a Hash pattern tolerates keys it did not
    # name, so validating a host's hash and passing it on would carry whatever
    # else is in it.
    # No run names no run: a caller with nothing in hand would otherwise be
    # handed `journey: "NilClass"`, a key that looks plausible and joins to
    # nothing.
    def self.identity_of(journey)
      return {} unless journey

      { journey: Journey.class_label(journey.class), **row_id_of(journey) }
    end

    # The join key plus the position, for a report — which has room for it, and
    # where a reader expects one. The cursor, not the stage an event is about: a
    # commit notifies after the position moved, so the two differ exactly where
    # a report is most read. A String, because a Symbol does not survive the
    # JSON a subscriber writes.
    def self.reference_of(journey)
      return {} unless journey

      identity_of(journey).merge(cursor: journey.journey_cursor.to_s)
    end

    # The same key read out of a reference hash, by a reporter that never holds
    # the run it is naming.
    def self.identity_from(reference)
      case reference
      in { journey: String | Symbol => name } then { journey: name.to_s, **identified_row(reference) }
      else {}
      end
    end

    # The same identity rendered for a message, which has one string to spend:
    # `Podhost::EpisodeImport#42`, and the class alone for a run with no
    # row. One identity, two renderings — a message and a payload — so a
    # message and an event never disagree about which run they mean.
    def self.run_label(journey)
      identity_of(journey).values_at(:journey, :journey_id).compact.join("#")
    end

    # What a reporter is handed in place of an error that was raised inside a
    # `rescue`. Ruby chained the rescued error onto it as `cause`, and a tracker
    # walks `cause` and ships the rescued error's message, which may quote episode
    # content. A cause cannot be cleared on a raised exception, so the reporter
    # gets a twin that was never raised: same class, message and backtrace, no
    # cause. `allocate` skips the constructor, so no adapter's signature has to
    # be known. The twin drops instance state (a reader such as `errno`,
    # `receiver` or `code` answers nil) and `backtrace_locations`.
    #
    # A class that computes its message from ivars its constructor set, whether
    # the twin's message then raises or reads differently, or one whose
    # `allocate` is undefined, cannot be twinned. It is stood in for by a
    # `RuntimeError` naming the class, with the original backtrace: a report
    # that says what failed and where beats one that is never made. Never
    # raises a `Quarantinable` trouble, so a hand-off can call it without a
    # rescue of its own.
    def self.detached(failure)
      twin_of(failure, saying: failure.message)
    rescue *Quarantinable::FAMILIES
      stand_in_for(failure)
    end

    # The same twin with its message withheld: it says only its class label,
    # what `trouble_reference` would name it by. For a reporter whose failure
    # was raised from code that handles episode-derived content, where the
    # message may quote that content and the class is all a tracker needs to
    # group it.
    def self.unquoted(failure)
      twin_of(failure, saying: class_label(failure.class))
    rescue *Quarantinable::FAMILIES
      stand_in_for(failure)
    end

    # Exceptions Ruby's own interpreter builds by quoting whatever object was
    # in scope when it raised — never prose a stage, a provider, or an
    # adapter chose to write. `FrozenError` names the frozen receiver;
    # `NameError` names the receiver a lookup failed against (`NoMethodError`
    # and `NoMatchingPatternKeyError` are subclasses needing no entry of
    # their own — the latter via `NoMatchingPatternError` below); `KeyError`
    # names the key a `Hash#fetch` missed on, which is the key itself when
    # episode-derived content keys a Hash; `NoMatchingPatternError` names the
    # value a `case ... in` failed to match. A stage mutating a frozen transcript
    # body, fetching a normalized field by a key built from the transcript, or
    # pattern-matching over normalized transcript fields, raises one of these with
    # that content sitting in `#message` — not because anyone meant to put it
    # there, but because the VM did. No journey can opt back into trusting
    # these: there is no message here anyone wrote on purpose.
    #
    # `IndexError` is deliberately not here: `Array#fetch` quotes only the
    # numeric index and the array's bounds, never an element's content.
    # `JSON::ParserError` belongs for the same reason as the rest: it exists
    # to say where `JSON.parse` choked, which it does by quoting the input
    # that choked it — echoed provider output included.
    # `JSON::GeneratorError` is the encoding side of the same pair: a binary
    # string that cannot be transcoded raises it quoting the byte that
    # failed (`"\xFF" from ASCII-8BIT to UTF-8`), and it also holds the whole
    # offending value (`invalid_object`).
    # `Encoding::UndefinedConversionError` and `Encoding::InvalidByteSequenceError`
    # each name the single byte or codepoint a transcode choked on
    # (`"\xFF" from ASCII-8BIT to UTF-8`, `U+00E9 from UTF-8 to US-ASCII`,
    # `"\xFF" on UTF-8`) — narrower than the others (never the surrounding
    # content, since Ruby already reduces it to one quoted byte or a
    # codepoint number), but the same rule as the rest: nobody authored this
    # message, the interpreter composed it by quoting whatever it found,
    # wherever a normalized transcript field is re-encoded. The two are siblings
    # under `EncodingError`, neither a subclass of the other, so both need
    # their own entry — a valid source character with no destination
    # mapping raises the first, a malformed source byte (the more common
    # shape for mis-declared transcript charsets) raises the second.
    #
    # Checked and left out, each confirmed against current Ruby (3.3)
    # rather than assumed: a `TypeError` from an implicit-conversion failure
    # (`"x" + 5`, `Integer(nil)`) quotes only class names ("no implicit
    # conversion of Integer into String"), never a value, so it carries no
    # content to redact. `Date::Error` (`Date.strptime`/`Date.iso8601` on an
    # unparseable string) answers the fixed message "invalid date" with
    # nothing quoted at all. `Encoding::CompatibilityError` ("incompatible
    # character encodings: X and Y") and `Encoding::ConverterNotFoundError`
    # ("code converter not found (X to Y)") quote only encoding names, the
    # same as the `TypeError` case. None of the four earns an entry on
    # today's evidence;
    # the errors spec's exhaustiveness group
    # re-checks this list against its curated, actually-triggered probes
    # every run, which is the standing check against drift in either
    # direction — this comment is the review trigger for a *new* candidate,
    # not a substitute for testing one.
    INTERPRETER_QUOTED_ERRORS = [
      FrozenError, NameError, KeyError, NoMatchingPatternError, JSON::ParserError, JSON::GeneratorError,
      Encoding::UndefinedConversionError, Encoding::InvalidByteSequenceError
    ].freeze

    # `Kernel#Integer`/`Kernel#Float` raise a plain `ArgumentError` — built by
    # the interpreter, not authored by a stage — quoting the exact string
    # that failed to coerce: `invalid value for Integer(): "ten minutes"`.
    # `ArgumentError` otherwise covers too much prose a stage or a library
    # chose on purpose (a wrong argument count, an invalid keyword) to
    # redact wholesale, so this matches the interpreter's one quoting shape
    # rather than the class.
    INVALID_COERCION_MESSAGE = /\Ainvalid value for (?:Integer|Float)\(\): /
    private_constant :INVALID_COERCION_MESSAGE

    def self.interpreter_quoted?(error)
      INTERPRETER_QUOTED_ERRORS.any? {|klass| klass === error } || invalid_coercion?(error)
    end

    private_class_method def self.invalid_coercion?(error)
      error.is_a?(ArgumentError) && INVALID_COERCION_MESSAGE.match?(error.message)
    end

    # What a journey's own exception is told to a reporter as: `unquoted` for
    # every journey but one whose class opts out with
    # `def self.error_message_as_trouble_reference? = false`, the same rule
    # `Store.message_for` keeps for its `error_message` column, and `detached`
    # for an opt-out.
    def self.reportable(failure, journey:) = reportable_for(failure, journey_class: journey.class)

    # `reportable` for a hand-off that has the journey's class and no instance,
    # such as a job whose run could not be loaded. A class that cannot be named
    # (nil) has opted out of nothing.
    #
    # An interpreter-quoted error is withheld whatever the class declares: its
    # message was never the journey's to opt back into showing.
    def self.reportable_for(failure, journey_class:)
      withheld = trouble_reference_class?(journey_class) || interpreter_quoted?(failure)
      withheld ? unquoted(failure) : detached(failure)
    end

    # Raw exception text can carry episode content, so a journey that never
    # declares the method reads as true, the same answer a plain `true`
    # declaration would give; only an explicit `false` opts out. Asking what
    # the class answers, not merely whether it responds.
    # :reek:ManualDispatch
    def self.trouble_reference_only?(journey) = trouble_reference_class?(journey.class)

    # :reek:ManualDispatch
    def self.trouble_reference_class?(klass)
      !klass.respond_to?(:error_message_as_trouble_reference?) || klass.error_message_as_trouble_reference?
    end

    # An engine-authored error (a `StageError`, whose message names and never
    # quotes) with its `cause` chain cut and its members kept: Ruby chains an
    # error raised inside a `rescue` onto the one rescued, a tracker walks
    # that chain, and a raised exception's cause cannot be cleared.
    def self.causeless(failure)
      twin_of(failure, saying: failure.message).tap {|twin| copy_state(failure, twin) }
    rescue *Quarantinable::FAMILIES
      stand_in_for(failure)
    end

    private_class_method def self.copy_state(from, onto)
      from.instance_variables.each {|name|
        onto.instance_variable_set(name, from.instance_variable_get(name))
      }
    end

    # A class that overrides `message` or `to_s` keeps its class, which is
    # what `retry_on` matches on, by saying `saying` through singleton
    # readers; only a class whose `allocate` is undefined falls back to a
    # stand-in (`stand_in_for`), and loses that match.
    private_class_method def self.twin_of(failure, saying:)
      twin = failure.class.allocate.exception(saying)
      twin.set_backtrace(failure.backtrace)
      say_only(twin, saying) unless says?(twin, saying)

      twin.detailed_message
      twin
    end

    private_class_method def self.say_only(twin, saying)
      twin.define_singleton_method(:to_s) { saying }
      twin.define_singleton_method(:message) { saying }
    end

    # The class's own readers may compute from state `allocate` skipped.
    private_class_method def self.says?(twin, saying)
      twin.message == saying
    rescue *Quarantinable::FAMILIES
      false
    end

    private_class_method def self.stand_in_for(failure)
      stand_in = RuntimeError.new("#{class_label(failure.class)} (message unavailable)")
      stand_in.set_backtrace(failure.backtrace)
      stand_in
    end

    # A host's override is a host's to get wrong, and every telemetry event a
    # run emits goes through it with a durable write behind some of them. A
    # contained failure costs the id, never the event. "Contained" is the
    # `Quarantinable::FAMILIES` list: a `StandardError`, a `ScriptError` (a
    # host's unimplemented port verb raises `NotImplementedError`) and the
    # `SystemStackError` of an identity that recurses. That includes a
    # `StageError`, which a listener quarantine lets through: an identity is not
    # a stage, so a `StageError` raised from one costs only the id, not the run.
    # Control flow is outside it: an `Interrupt` or a `SystemExit` that lands
    # while the host's method runs is the caller's to see, and so is a `Timeout`
    # deadline in its default form (`Timeout::ExitException`). A deadline that
    # raises a `StandardError` subclass inside the host's method
    # (`Timeout.timeout(n, Timeout::Error)`, Rack::Timeout's errors) is
    # absorbed like any other `StandardError`.
    private_class_method def self.row_id_of(journey)
      identified_row(journey.journey_identity)
    rescue *Quarantinable::FAMILIES
      {}
    end

    private_class_method def self.identified_row(identity)
      case identity
      in { journey_id: } if row_id(journey_id) then { journey_id: }
      else {}
      end
    end

    # Misuse of the journey machinery: unknown stage target, addressing
    # :finished, or driving an already-finished journey. Never caught by the
    # error-handling path (ADR-0003).
    class StageError < ScriptError; end

    # An unsatisfied need with no provision and no default: a logic error, in
    # the StageError (ScriptError) family so the failure path never swallows it.
    class UnmetNeed < StageError; end

    # A need asked at an address the grammar refuses (ADR-0038). It is a
    # defect in the journey's own code, and a retry would build the same
    # address again, so it escapes the attempt. It carries `Address`'s own
    # refusal message, which describes a refused name or String instance by
    # its class and length alone.
    class UnaddressableNeed < StageError
      # Runs the block, raising `Address`'s refusal as this class with
      # `context` before it.
      def self.translate(context = nil)
        yield
      rescue ArgumentError => refusal
        raise self, "#{context}#{refusal.message}"
      end
    end

    # A required companion nothing answered: no outfit answer and no default, or
    # a default that came back nil (ADR-0037). In the StageError family, like
    # `UnmetNeed`.
    class UnmetCompanion < StageError; end

    # A send to a companion that declares its surface, made where the surface
    # does not allow it: a method in none of its lists, a read outside a need
    # default, or an effect outside an `enact`/`transact` action (ADR-0044).
    class UndeclaredCompanionUse < StageError; end

    # A chartered journey handed over an effect nothing declared, or resolved a need
    # the macro never declared (ADR-0006). Both are logic errors, in the same family
    # as `UnmetNeed`: a manifest that is known to be complete is worth having
    # only if breaking it is loud.
    class UndeclaredEnactment < StageError; end
    class UndeclaredNeed < StageError; end

    # Mail that is not `Ractor.shareable?` (ADR-0019): a bug in the sender, in the
    # family the snag path never swallows, because no retry improves it. The
    # shareability check sits at the framework's own `post`, ahead of every
    # courier, so there is no configuration of this framework in which mail is a
    # reference two journeys both mutate — which is also what makes a green
    # spec under the inline courier evidence about a ractor one.
    class UnpostableMail < StageError; end

    # A `wait` keyword naming no wake the registry or the naming convention can
    # find (ADR-0020). A typo'd condition is a logic error, not a wait nobody
    # can satisfy, so it belongs in this family rather than parking the run.
    class UnknownWake < StageError; end

    # A run took more stage attempts than the harness allows (ADR-0019). It carries
    # the tail of the log, because what a loop needs said about it is which
    # stages it was going round.
    class StepCapExceeded < StageError
      attr_reader :cap, :tail

      def initialize(cap:, journey:, tail:)
        @cap = cap
        @tail = tail
        super("#{Journey.class_label(journey.class)} exceeded #{cap} stage attempts; " \
              "last stages: #{tail.join(' → ')}")
      end
    end

    # A journey reached `:finished` without keeping a `guaranteed:` promise
    # (ADR-0006). It fires only on the success path — a snagged, failed, or
    # abandoned run promised nothing. A journey that succeeded without doing
    # what it guaranteed did not succeed; the raise is how anyone finds out.
    class UnfulfilledEnactment < StageError
      attr_reader :names

      def initialize(klass:, names:)
        @names = names
        super("#{Journey.class_label(klass)} finished without enacting " \
              "#{names.map(&:inspect).join(', ')}, which its declaration guarantees")
      end
    end

    # A listener raised (ADR-0011). In the StageError family so it escapes
    # the stage body's `rescue StandardError` rather than being recorded as the
    # journey's own snag — observation describes, it never decides what
    # happened (ADR-0011). Names the listener and event, because "the listener
    # broke" and "the business snagged" are different incidents and a
    # backtrace through `journey_notify` says neither on its own.
    class ListenerError < StageError
      attr_reader :event, :listener

      def initialize(event:, listener:, cause:)
        @event    = event
        @listener = listener
        super("listener #{Journey.listener_reference(listener)} raised on #{event.inspect}: " \
              "#{Journey.trouble_reference(cause)}")
      end
    end

    # What a quarantine answers for (ADR-0011), asked by both halves of it —
    # the wrapper around a listener and the report the failure goes down — so
    # the line is drawn in one place.
    #
    # The question the list settles is **was this process asked to stop**, not
    # whose fault the exception was. An interruption has to get past a
    # quarantine, because a quarantine that swallowed one would keep work alive
    # that was asked to stop: a signal, a `SystemExit`, a worker's shutdown
    # where its adapter raises one (`Sidekiq::Shutdown` is an `Interrupt`), and
    # the timeout a host raises out of `Exception` directly for exactly this
    # reason (`Rack::Timeout::RequestTimeoutException`). Everything a listener
    # can break on by itself is inside — a `StandardError`, a `ScriptError`, and
    # the `SystemStackError` of a listener that re-enters itself. The
    # `ScriptError`s in view are the deploy-shaped ones a listener reaches: an
    # abstract base's `NotImplementedError`, an autoload of a file that will not
    # parse. Each recurs on every event until it is fixed, which is what the
    # count is for.
    #
    # The `within:` cap's own `Timeout::Error` is inside on purpose: it is a
    # `RuntimeError`, and reporting the listener that ran too long is what the
    # cap is for.
    #
    # The `StageError` family is outside, for the same reason interruptions are:
    # misuse of the machinery stops the program, and a diagnostic told to raise
    # is a listener working — a strict posture's `Complaint` and the test step
    # cap are raises that are the point. So an observer raising one does stop the
    # notification, and the observers behind it in that scope are not told.
    module Quarantinable
      FAMILIES = [StandardError, ScriptError, SystemStackError].freeze

      # A Module answering `===` is what `rescue` asks of a matcher, so the one
      # name carries the whole rule to every rescue clause that needs it.
      def self.===(trouble)
        FAMILIES.any? {|family| family === trouble } && !(StageError === trouble)
      end
    end

    # A store refused a boundary write, or a read of a run (ADR-0004).
    # Infrastructure, not a business outcome — so it is in the StageError
    # family rather than something the stage's rescue could fold into a snag,
    # and the row stays at the boundary it last reached rather than being
    # half-updated.
    #
    # `refused_by` is the class of the error the store answered, for a reader
    # that wants to name the refusal. The error itself is not kept as `cause`:
    # a database's or a parser's message can quote the row, and a cause travels
    # to whatever handler the error reaches.
    class StoreError < StageError
      attr_accessor :refused_by
    end

    # The store failure a retry answers: another writer moved the row
    # out from under this run (ADR-0004). Re-`find` and try again — the retried job
    # loads a fresh row, exits if the winner finished it, and otherwise resumes
    # from the winner's boundary.
    class StaleStoreError < StoreError; end

    # The store failure a batch answers: one record's fault rather than the
    # store's. The row cannot be written as it stands (a validation, an aborted
    # save, a value it holds), or cannot be read back into a run (a column that
    # does not parse, a snapshot with no bridge). Trying again refuses it the
    # same way, but the store is still taking every other row — so a batch
    # skips this one and carries on, where a plain `StoreError` stops it.
    class FaultyRecordError < StoreError; end

    # A restored snapshot's schema version (ADR-0009) doesn't match the class's
    # current `snapshot_version`, and no chain of registered `snapshot_upcast`
    # steps bridges the gap. A logic error, in the StageError family so the
    # failure path never swallows it — build-now floor: refuse rather than
    # guess at an incompatible or unbridgeable snapshot shape.
    class SnapshotVersionMismatch < StageError
      attr_reader :found, :expected

      def initialize(klass:, found:, expected:)
        @found    = found
        @expected = expected
        super(
          "#{Journey.class_label(klass)} snapshot version mismatch: found " \
          "#{found.inspect}, expected #{expected.inspect} — register " \
          "snapshot_upcast(from:, to:) step(s) to " \
          "bridge the gap, or the snapshot is unrestorable"
        )
      end
    end

    # Naming a condition strategy nobody registered (ADR-0014) is misuse of the
    # machinery rather than a snag a run could retry past.
    class UnknownConditionStrategy < StageError; end

    # The deployment is wired wrong: nothing a run did, and nothing a retry, a
    # snag or a condition strategy can answer. In the StageError family so no
    # stage rescue folds it into a snag, and apart from StoreError so a job
    # never retries it.
    class ConfigurationError < StageError; end

    # A durable journey class with no haven registered for it (ADR-0034). Raised
    # before a run of it exists — building, finding or excursing to one — rather
    # than at its first write, halfway through somebody else's run.
    class NoHaven < ConfigurationError
      def initialize(klass)
        super("#{Journey.class_label(klass)} has no haven in this deployment: register one " \
              "with Journey.havens.register(#{klass.journey_declarer.name.inspect}, haven)")
      end
    end

    # A child journey that declared failure, raised into its owner's stage body
    # so the owner may `rescue` what the child decided (ADR-0014). Terminal by
    # default in the classifier, which is what keeps the unhandled path exactly
    # what `fail!`'s throw past every rescue used to do.
    class ChildFailed < StandardError
      attr_reader :child, :reason

      def initialize(child:, reason:)
        @child  = child
        @reason = reason
        super("#{Journey.trouble_reference(child)} failed: #{Journey.trouble_reference(reason)}")
      end
    end

    # A `transact` whose answer cannot be returned (ADR-0041): the effect
    # answered something its `as:` (or `to:`) does not admit, or the ledger holds the
    # handover with no answer it can read back. The handover is never repeated,
    # so this is a snag rather than an escape: the boundary save keeps the
    # ledger, and every retry meets the same refusal until the stage, or
    # `fail_on`, decides otherwise. Its message names an answer's class and
    # the address, never the answer.
    #
    # `transact` is the declared name and `refusal` which of `REFUSALS` it
    # met, both code-written Symbols, so a reader can tell a handover whose
    # ledger holds no answer from a recorded answer that no longer decodes
    # without quoting the message.
    class UnanswerableTransact < StandardError
      REFUSALS = %i[answer_refused no_answer_recorded recorded_answer_unreadable].freeze

      attr_reader :transact, :refusal

      def initialize(message, transact:, refusal:)
        raise ArgumentError, "refusal is not one of #{REFUSALS.join(', ')}" unless REFUSALS.include?(refusal)

        @transact = transact
        @refusal  = refusal
        super(message)
      end
    end

    # A launch strategy could not arrange the run (ADR-0010). A strategy either
    # arranges the journey or raises this; answering falsely and leaving the
    # caller to notice is how a saved run goes undriven while the user is told
    # it began.
    #
    # Built through `.for` rather than by hand, so the message carries a journey's
    # identity and never its contents — an exception message is the one string
    # that reaches an error tracker verbatim.
    class LaunchRefused < StandardError
      # Kept as a register as well as rendered into the message, so a report can
      # name why the launch was refused without quoting a string that also
      # carries the run's identity.
      attr_reader :reason

      # `reason:` where the caller can say something more useful than the
      # exception class — which failure it was, and how many attempts it took to
      # give up on it. A caller holding only the exception passes `cause:` and
      # gets the same rendering as before.
      def self.for(journey, cause: nil, reason: nil)
        reason ||= cause ? Journey.trouble_reference(cause) : "the queue refused it"
        new("#{Journey.run_label(journey)} was saved, but #{reason}", reason:)
      end

      def initialize(message = nil, reason: nil)
        @reason = reason
        super(message)
      end

      # What `journey.launch_refused` reports for any refusal: what actually
      # failed — a `before_enqueue` veto's explicit `cause:`, whatever a
      # strategy's own rescue left behind through Ruby's ordinary exception
      # chaining, or the refusal itself when nothing is behind it — and the
      # reason it names. The one formula every reporter of a refusal shares,
      # so naming it once here is what keeps them from drifting apart.
      def telemetry_attrs = { error_class: Journey.trouble_reference(cause || self), reason: }

      # Whether a frame has taken responsibility for counting this refusal as
      # `journey.launch_refused`: true even when that emit failed and only
      # `journey.launch_refusal_unrecorded` went out. The mark travels on the
      # exception itself, so every frame that counts refusals can let a
      # counted one pass through untouched, however many of those frames it
      # leaves through.
      def counted? = @counted == true

      # Marks the refusal as one a frame has taken responsibility for
      # counting, and answers it, so a raiser that counted it itself can
      # build, mark and raise it in one expression.
      def mark_counted = tap { @counted = true }
    end

    # Raised by traverse! when the error register holds a non-exception value.
    #
    # Names the run, because the value is named by type only and a report that
    # cannot be joined to the row holding the prose is a report nobody acts on.
    class JourneyError < StandardError
      attr_reader :value

      def initialize(value, journey: nil)
        @value  = value
        subject = journey ? Journey.run_label(journey) : "journey"
        super("#{subject} error: #{Journey.trouble_reference(value)}")
      end

      # What a caller should make of it without matching on reasons: the family
      # of the reason it carries, or a defect for a value nobody registered.
      def family = Journey.family_of(value)
    end
  end
end
