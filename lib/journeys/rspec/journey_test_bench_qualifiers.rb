# frozen_string_literal: true

# The qualifiers the crossing matchers (`have_needed`, `have_enacted`,
# `have_excursed`, `have_emitted`) share, so `.with`, `.including` and the
# counts mean one thing on every matcher that offers them, and the matchers
# built on nothing else. Each qualifier is resolved once, into a small family
# (ADR-0027), and the matcher delegates to whichever member it holds.
module JourneyTestBenchMatchers
  # What a matcher claims about a recorded payload: its positional args and
  # its keywords.
  module Payload
    def self.wording(args, kwargs)
      [*args.map(&:inspect), *kwargs.map {|key, value| "#{key}: #{value.inspect}" }].join(", ")
    end

    # No `.with` and no `.including`: every recorded payload matches.
    class Any
      def matches?(_args, _kwargs) = true
      def narrows? = false
      def wording = ""
    end

    # `.with(*args, **kwargs)` — the whole payload, as RSpec's own `with`.
    # `ignoring:` names keys someone other than the spec's author adds to
    # every payload (the framework, the telemetry envelope); they are left
    # out of the comparison unless the expectation names them itself.
    class Exact
      def initialize(args, kwargs, ignoring:)
        @args = args
        @kwargs = kwargs
        @ignoring = ignoring - kwargs.keys
      end

      def matches?(args, kwargs)
        RSpec::Support::FuzzyMatcher.values_match?(@args, args) &&
          RSpec::Support::FuzzyMatcher.values_match?(@kwargs, kwargs.except(*@ignoring))
      end

      def narrows? = true
      def wording = " with(#{Payload.wording(@args, @kwargs)})"
    end

    # `.including(**subset)` — these keywords, among whatever else; args
    # are not compared.
    class Including
      def initialize(subset) = @subset = subset

      def matches?(_args, kwargs)
        @subset.all? {|key, value| kwargs.key?(key) && RSpec::Support::FuzzyMatcher.values_match?(value, kwargs[key]) }
      end

      def narrows? = true
      def wording = " including(#{Payload.wording([], @subset)})"
    end

    ANY = Any.new
  end

  # How many matching records a matcher claims.
  module Count
    # No count given: at least one. A need's asks are judged by each
    # address's last.
    class AtLeastOne
      def asks_in(journal, need) = journal.last_needed_per_address(need)
      def met?(found) = found.positive?
      def wording = ""
      def outcome(found) = found.zero? ? "found none" : "found #{found}"
      def refuse_negation! = nil
    end

    # `.once`, `.exactly(n).times`, `.never`.
    class Exactly
      def initialize(expected)
        raise ArgumentError, "a count is a whole number of times, got #{expected.inspect}" unless
          expected.is_a?(Integer) && !expected.negative?

        @expected = expected
      end

      # Every ask counts.
      def asks_in(journal, need) = journal.needs(need)

      def met?(found) = found == @expected

      def wording
        case @expected
        when 0 then " never"
        when 1 then " once"
        else " exactly #{@expected} times"
        end
      end

      def outcome(found) = "found #{found}"

      def refuse_negation!
        raise ArgumentError,
              "not_to with a count (#{wording.strip}) is ambiguous; say what you mean with " \
              "to ... .never or to ... .exactly(0).times"
      end
    end

    AT_LEAST_ONE = AtLeastOne.new
  end

  # The count qualifiers, for a matcher holding its count in `@count`. A
  # negated count raises, since `not_to ... .once` could mean "never" or
  # "any number but one".
  module Counting
    def once = exactly(1)

    def exactly(expected) = tap { @count = Count::Exactly.new(expected) }

    def times = self

    def never = exactly(0)

    def does_not_match?(subject)
      @count.refuse_negation!
      !matches?(subject)
    end
  end

  # Which rung answered a need's ask, as `have_needed` claims it, and so
  # whether `.with` can read the value the need's default produced.
  module Rung
    WITH_READS_THE_DEFAULT = ".with reads what the default produced"

    # No rung named: any rung.
    class Any
      def admits?(_rung) = true
      def wording = ""

      def refuse_value_claim!(call)
        raise ArgumentError, "#{call}.with names no rung; #{WITH_READS_THE_DEFAULT}, " \
                             "so claim .and_been_satisfied_by_default before it"
      end
    end

    # `.and_been_satisfied_by_default`: the need's own production block ran,
    # at rung `:passthrough` or `:default`. Every other rung substituted a
    # value in its place.
    class Default
      RUNGS = %i[passthrough default].freeze

      def admits?(rung) = RUNGS.include?(rung)
      def wording = " by default"
      def refuse_value_claim!(_call) = nil
    end

    # `.and_been_satisfied_by_provision(scope = nil)`: an explicit provision
    # answered, at one scope's own rung or, unscoped, the example's or the
    # travelog's. The unscoped form leaves out `:registry`, because it is how
    # an example proves its own provision took effect over a name a group
    # may also provide; admitting the registry would let that pass with the
    # example's `provide` deleted.
    class Provision
      Scope = Data.define(:rungs, :wording)
      SCOPES = {
        nil => Scope.new(rungs: %i[provided travelog], wording: ""),
        example: Scope.new(rungs: %i[provided], wording: " by the example"),
        travelog: Scope.new(rungs: %i[travelog], wording: " by the travelog"),
        group: Scope.new(rungs: %i[registry], wording: " by the group"),
      }.freeze

      def initialize(scope) = @scope = SCOPES.fetch(scope)

      def admits?(rung) = @scope.rungs.include?(rung)
      def wording = " as provided#{@scope.wording}"

      def refuse_value_claim!(call)
        raise ArgumentError, "#{call}#{wording}.with: #{WITH_READS_THE_DEFAULT}, never a provided value"
      end
    end

    ANY = Any.new
    DEFAULT = Default.new
  end

  # `have_needed(:key)` — the need was asked at all, by any instance, at any
  # rung. `have_needed(:key, id)` claims that one instance (ADR-0038).
  # The count says which asks are judged (`Count#asks_in`), and the claim
  # holds when enough of them were answered at a rung the claim admits
  # (`Rung`).
  # `.with(matcher)` only composes with `.and_been_satisfied_by_default`: a
  # rung that substitutes a value journals it, but the provisioner never
  # sees what a production default itself computed, so `.with` reads it the
  # only place it is — the need's own backing ivar, exactly where an inline
  # `need(:x)` or a macro `need(:x)` leaves it. Only a bare ask fills that
  # ivar, so `.with` refuses an instance, and refuses a bare name none of
  # whose asks was bare, as with a fresh need.
  # :reek:TooManyMethods — one method per qualifier, plus the description/
  # failure-message trio every custom matcher provides.
  class HaveNeededMatcher
    include Counting

    # No `.with`: whatever the default produced.
    AnyValue = Data.define do
      def given? = false
      def matches?(_actual) = true
      def wording = ""
    end

    # `.with(expected)`: the value the default left in the need's ivar.
    ExpectedValue = Data.define(:expected) do
      def given? = true
      def matches?(actual) = RSpec::Support::FuzzyMatcher.values_match?(expected, actual)
      def wording = " with #{expected.inspect}"
    end

    def initialize(need, example)
      @need = need
      @example = example
      @rung = Rung::ANY
      @count = Count::AT_LEAST_ONE
      @value = AnyValue.new
    end

    def and_been_satisfied_by_default = tap { @rung = Rung::DEFAULT }

    def and_been_satisfied_by_provision(scope = nil) = tap { @rung = Rung::Provision.new(scope) }

    def with(expected) = tap { @value = ExpectedValue.new(expected) }

    def matches?(journey)
      @journey = journey
      refuse_misplaced_with!
      @count.met?(satisfying.size) && @value.matches?(resolved_value)
    end

    def failure_message = "expected #{described} to have #{description}, but #{outcome}"

    def failure_message_when_negated = "expected #{described} not to have #{description}, but it did"

    def description = "needed #{@need.printed}#{@rung.wording}#{@value.wording}#{@count.wording}"

    private

    def described = @journey.class

    def asks = @count.asks_in(@example.scout_of(@journey).journal, @need)

    def satisfying = asks.select {|crossing| @rung.admits?(crossing.rung) }

    # Lists the asks the count judged, each with the rung that answered it.
    def outcome
      judged = asks
      return "it was never needed" if judged.empty?

      rungs = judged.map {|crossing| "#{crossing.written} via #{crossing.rung.inspect}" }
      "#{@count.outcome(satisfying.size)}: it needed #{rungs.join(', ')}"
    end

    def refuse_misplaced_with!
      return unless @value.given?

      call = @need.reported_call(:have_needed)
      if @need.instance
        raise ArgumentError, "#{call}.with: an instanced ask has no backing ivar; .with reads @#{@need.name}"
      end

      refuse_instanced_asks!(call)
      @rung.refuse_value_claim!(call)
    end

    def refuse_instanced_asks!(call)
      return unless only_instanced_asks?

      raise ArgumentError, "#{call}.with reads @#{@need.name}, which only a bare ask fills, " \
                           "and every ask of it was instanced, as a fresh ask always is"
    end

    def only_instanced_asks? = asks.any? && asks.all?(&:instance)

    def resolved_value = @journey.instance_variable_get(:"@#{@need.name}")
  end

  # A matcher over recorded payloads, narrowed by `.with` or `.including`.
  # A subclass names what it reads (`records`), how one record's payload
  # reads as args and keywords (`payload_of`), and its `verb`.
  class PayloadMatcher
    def initialize(name)
      @name = name
      @payload = Payload::ANY
      @count = Count::AT_LEAST_ONE
    end

    def with(*args, **kwargs) = narrowed_by(Payload::Exact.new(args, kwargs, ignoring: ignored_keys))

    def including(**subset) = narrowed_by(Payload::Including.new(subset))

    def matches?(subject)
      @subject = subject
      @count.met?(matching.size)
    end

    def failure_message
      "expected #{subject_wording} to #{claim}, but #{@count.outcome(matching.size)}#{recorded_wording}"
    end

    def failure_message_when_negated
      "expected #{subject_wording} not to #{claim}, but it did#{recorded_wording}"
    end

    private

    def subject_wording = @subject.class

    def ignored_keys = []

    def claim = "have #{verb} #{named}#{@payload.wording}#{@count.wording}"

    def named = @name.inspect

    def matching = records.select {|record| @payload.matches?(*payload_of(record)) }

    def narrowed_by(payload)
      raise ArgumentError, "give .with or .including, not both" if @payload.narrows?

      @payload = payload
      self
    end

    def recorded_wording
      lines = recorded.map {|record| "  #{describe_record(record)}" }
      lines.empty? ? "; nothing was recorded" : ". Recorded:\n#{lines.join("\n")}"
    end

    def recorded = records

    def describe_record(record)
      args, kwargs = payload_of(record)
      "(#{Payload.wording(args, kwargs.except(*ignored_keys))})"
    end
  end

  # A payload matcher that also counts: `.once`, `.exactly(n).times`,
  # `.never`.
  class CountedMatcher < PayloadMatcher
    include Counting
  end
end
