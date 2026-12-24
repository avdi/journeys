# frozen_string_literal: true

require_relative "journey_test_bench_qualifiers"

# Matchers over the journal; none reads an instance variable of the
# journey. `be_at_<stage>`, `be_snagged`, `be_finished`, `be_failed` and
# `be_waiting` need no matcher of their own — they already read the
# journey's own predicates through RSpec's built-in `be_x` → `x?` sugar.
module JourneyTestBenchMatchers
  # `have_needed(:key)` or `have_needed(:key, id)` (`HaveNeededMatcher`).
  def have_needed(*address) = HaveNeededMatcher.new(Journeys::Journey::Need.coerce(*address), self)

  # `have_enacted(:key)` — the enactment was filed, under any instance;
  # `have_enacted(:key, id)` or `have_enacted("key[id]")` — that one handover
  # (ADR-0038), its instance the `unique_by:` discriminator as the ledger
  # keys it (`Effect`). The address narrows first: `.with(*args, **kwargs)`
  # matches the filed payload exactly, `.including(**subset)` some of its
  # keywords, and `.once`, `.exactly(n).times` and `.never` count the
  # matching filings of that address. Reads the journal's own crossings for
  # a journey a scout of this example retraced, or the enactor's manifest
  # directly for one no scout here ever touched (a bare traversal under the
  # standing outfit). A filed payload is the manifest's copy, so an identity
  # matcher (`be(item)`) never matches it; `==` does. A failure lists every
  # filing of the name, an instanced one under its written address.
  class HaveEnactedMatcher < CountedMatcher
    # One filing as a failure lists it, read from a journal crossing or a
    # manifest entry alike. A bare one is listed by its payload alone.
    #
    # :reek:NilCheck — a nil instance is the bare name.
    Filing = Data.define(:effect, :args, :kwargs) do
      # A provided transact's crossing also names the provision that answered
      # it, which is no part of the filing.
      def self.journaled(crossing) = new(effect: crossing.address, **crossing.payload.slice(:args, :kwargs))

      def self.filed(entry)
        new(effect: Journeys::Journey::Effect[entry.name, entry.instance],
            args: entry.args, kwargs: entry.kwargs)
      end

      delegate :name, :instance, to: :effect
      def payload = [args, kwargs]
      def labelled(payload_wording) = instance.nil? ? payload_wording : "#{effect.printed} #{payload_wording}"
    end

    def initialize(effect, example)
      super(effect.name)
      @effect = effect
      @example = example
    end

    private

    def verb = "enacted"

    def named = @effect.instance ? @effect.printed : super

    def records = recorded.select {|filing| @effect.covers?(filing) }

    def recorded
      scout = @example.journey_bench_scout_for(@subject)
      scout ? journaled_filings(scout.journal) : manifest_filings
    end

    def payload_of(filing) = filing.payload

    def describe_record(filing) = filing.labelled(super)

    def journaled_filings(journal) = journal.enacted(@name).map {|crossing| Filing.journaled(crossing) }

    def manifest_filings
      enactor = @subject.journey_enactor
      unless enactor.is_a?(Journeys::Journey::PassthroughEnactor)
        raise "have_enacted requires the journey's enactor to be a " \
              "Journeys::Journey::PassthroughEnactor (got #{enactor.class}); use it inside " \
              "a type: :journey example"
      end
      enactor.manifest.select {|entry| entry.name == @name }.map {|entry| Filing.filed(entry) }
    end
  end

  def have_enacted(*address) = HaveEnactedMatcher.new(Journeys::Journey::Effect.coerce(*address), self)

  # `have_excursed(:key)` — an excursion under that name crossed, any of
  # them. `.with(*args, **kwargs)` matches a child's own construction
  # arguments exactly, apart from the keywords the framework adds itself
  # (`FRAMEWORK_KWARGS`); `.including(**subset)` matches some of its
  # keywords. Only a class or declared form carries construction arguments,
  # driven or canned; against a block or bare form, `.with` and `.including`
  # raise and point at the child itself.
  class HaveExcursedMatcher < PayloadMatcher
    # A promoted (`excursion def name!`) child is also constructed with its
    # parent, which no spec author passes.
    FRAMEWORK_KWARGS = %i[journey_promoter].freeze

    def initialize(name, example)
      super(name.to_sym)
      @example = example
    end

    def matches?(journey)
      @subject = journey
      refuse_block_form! if @payload.narrows? && records.any? {|payload| block_form?(payload) }
      super
    end

    private

    def verb = "excursed"

    def ignored_keys = FRAMEWORK_KWARGS

    def records = @example.scout_of(@subject).journal.crossings(kind: :excursion, key: @name).map(&:payload)

    def payload_of(record) = [record[:args] || [], record[:kwargs] || {}]

    # :reek:NilCheck — a block or bare form's payload carries `nil` for both
    # `:args` and `:kwargs`, driven or canned; that is how it differs from a
    # class or declared form constructed with no arguments at all (`[]` and
    # `{}`).
    def block_form?(payload) = payload[:args].nil? && payload[:kwargs].nil?

    def refuse_block_form!
      raise ArgumentError,
            "have_excursed(#{@name.inspect}).with and .including read the class/declared child's own " \
            "construction kwargs; this excursion carried no construction arguments (the block or bare " \
            "form, which handed over a child built elsewhere) — assert on " \
            "journal.excursed(#{@name.inspect}).payload[:child] instead"
    end
  end

  def have_excursed(name) = HaveExcursedMatcher.new(name, self)

  # `have_received_mail(matching = nil)` — did this journey claim mail matching,
  # read off the scout's own journal.
  class HaveReceivedMailMatcher
    def initialize(matching, example)
      @matching = matching
      @example = example
    end

    def matches?(journey)
      @journey = journey
      @example.scout_of(journey).journal.received(@matching).any?
    end

    def failure_message = "expected #{@journey.class} to have received mail matching #{@matching.inspect}"

    def failure_message_when_negated
      "expected #{@journey.class} not to have received mail matching #{@matching.inspect}, but it did"
    end
  end

  def have_received_mail(matching = nil) = HaveReceivedMailMatcher.new(matching, self)

  # `have_posted_mail(matching = nil)` — did this journey post mail matching,
  # read off the scout's own journal.
  class HavePostedMailMatcher
    def initialize(matching, example)
      @matching = matching
      @example = example
    end

    def matches?(journey)
      @journey = journey
      @example.scout_of(journey).journal.posted(@matching).any?
    end

    def failure_message = "expected #{@journey.class} to have posted mail matching #{@matching.inspect}"

    def failure_message_when_negated
      "expected #{@journey.class} not to have posted mail matching #{@matching.inspect}, but it did"
    end
  end

  def have_posted_mail(matching = nil) = HavePostedMailMatcher.new(matching, self)

  # `have_emitted("event.name", level:, handled:, exception:)` — read from
  # the application's own `telemetry_events` reader, never the outfit: `emit`
  # inside a journey goes through the host's own telemetry facade, not a
  # listener the journal watches. The keywords narrow the events first, each
  # by `===` (so `exception:` takes a class or a matcher, and an explicit
  # `nil` asks for no exception). `.with(**attrs)` matches an event's
  # attributes exactly, apart from the envelope the application declared
  # alongside its reader; `.including(**subset)` matches some of them; the
  # counts count the matching events. Events are the example's, not the
  # journey's: a count includes a sibling journey's events under the same
  # name.
  class HaveEmittedMatcher < CountedMatcher
    # The default for a keyword the spec left out, told apart from an
    # explicit `nil`.
    UNFILTERED = Object.new.freeze

    def initialize(name, **filters)
      super(name)
      @filters = filters.reject {|_field, expected| expected.equal?(UNFILTERED) }
    end

    def with(**attrs) = narrowed_by(Payload::Exact.new([], attrs, ignoring: ignored_keys))

    private

    def verb = "emitted"

    def subject_wording = "telemetry"

    def ignored_keys = JourneyTestBenchSupport.telemetry_envelope

    def recorded = JourneyTestBenchSupport.telemetry_events_named(@name)

    def records = recorded.select {|event| narrowed_to?(event) }

    def narrowed_to?(event) = @filters.all? {|field, expected| expected === event.public_send(field) }

    def payload_of(event) = [[], event.attrs]

    def named = @filters.empty? ? super : "#{super} (#{Payload.wording([], @filters)})"

    def describe_record(event)
      "level: #{event.level.inspect}, handled: #{event.handled.inspect}, " \
        "exception: #{event.exception.inspect}, attrs: #{event.attrs.inspect}"
    end
  end

  # `have_emitted` reads the application's telemetry, which no journey or bench
  # state is needed to see, so it is included in every example type (below),
  # not only `type: :journey`.
  module Emission
    def have_emitted(name, level: HaveEmittedMatcher::UNFILTERED, handled: HaveEmittedMatcher::UNFILTERED,
                     exception: HaveEmittedMatcher::UNFILTERED)
      HaveEmittedMatcher.new(name, level:, handled:, exception:)
    end
  end
end
