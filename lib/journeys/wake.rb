# frozen_string_literal: true

module Journeys
  module Journey
    # What ends a wait (ADR-0020) — the wake-up call left at the desk.
    #
    # The protocol is three methods, and the middle one is the design:
    #
    #   due?(now:)      required. Does the condition hold at this instant?
    #   offer(desk)     optional in effect. Call back what you have.
    #   description     the rendered, persistable account of the wait.
    #
    # **`due?` is the poll floor and the commit-time check.** It takes `now:`
    # rather than reading a clock, so wakes stay pure values and the clock stays
    # the concierge's — one clock per tree, which is the whole virtual-clock
    # story. **Asking is never taking**: `due?` may peek and may never claim,
    # consume, or perform. A wake that fetched data would be a need wearing a
    # wake's coat.
    #
    # **`offer` is how a wake reaches a real `select` without being required to
    # have one.** It calls back one method per kind of thing an outfit could
    # block on, and offering nothing is legal — that is what makes a park
    # *stuck* rather than broken. Same node-offers/visitor-chooses shape ADR-0018
    # settled for the tree walk.
    #
    # **A relative wake is resolved once, into the Wait** (ADR-0020's anchor
    # rule), which is why nothing here needs to be told an anchor: `wake_at`
    # answers "by when", the Wait stamps that answer at the first park, and
    # every later check reads the stamp. Readiness, never completion — a
    # completion wake would carry an *operation*, and "wait for submitted work
    # to finish" is already spelled `detach`/`rejoin`.
    class Wake
      def self.at(time) = AtWake.new(time)

      def self.after(seconds) = AfterWake.new(seconds)

      def self.mail(matching:, courier:, handle:) = MailWake.new(matching:, courier:, handle:)

      # ── Wakes by name (ADR-0020) ─────────────────────────────────────────────
      #
      # `wait for: 5.minutes` and `wait quota: user` are the same call: an
      # unclaimed keyword names a wake and its value is that wake's one argument.
      # `for:` and `until:` are registry entries like any other rather than sugar
      # over a general form, which is what leaves `wait` with no special cases.
      #
      # Resolution is the ladder every named thing here uses (ADR-0015): the
      # registry first, then the framework's own naming convention — so an
      # application registers `QuotaWake` under `:quota` and its stages say
      # `wait quota: user`, instead of reaching for a constant from inside a
      # stage body.
      def self.registry
        @registry ||= { for: AfterWake, until: AtWake, mail: MailWake,
                        readable: ReadableWake, writable: WritableWake }
      end

      def self.register(name, klass) = registry[name.to_sym] = klass

      def self.resolve(name)
        registry[name.to_sym] || Journey.by_name(name, :Wake) ||
          raise(UnknownWake, "unknown wake #{name.inspect}; known wakes are #{registry.keys.inspect}")
      end

      # A wake class may own its own construction by answering `for_journey`,
      # which is how `wait mail: Confirmation` reaches a courier and a handle the
      # call site never named. Failing that, the keyword's value is the single
      # constructor argument — a multi-argument wake uses the object form and
      # `on:`, the same line `retries: 3` draws against a hand-built guide.
      # :reek:ManualDispatch — the optional hook is precisely what is being asked.
      def self.engage(journey, name, value)
        klass = resolve(name)
        return klass.for_journey(journey, value) if klass.respond_to?(:for_journey)

        klass.new(value)
      end

      # The wake a `wait` call site spelled: `on:` a wake already built, which in
      # practice means a composite, or a wake's own keyword and its one argument.
      # Exactly one condition, because two would read as "or" and a timeout is a
      # wake composed in, never a modifier (ADR-0020). The error names the
      # composed form rather than leaving the reader to guess it.
      # :reek:ControlParameter — a built wake and a named one are the two forms.
      def self.spelled(journey, built, conditions)
        assert_one_condition(built, conditions)
        return built if built

        engage(journey, *conditions.first)
      end

      # :reek:ControlParameter — argument shape is all it weighs.
      private_class_method def self.assert_one_condition(built, conditions)
        stated = conditions.length + (built ? 1 : 0)
        return if stated == 1

        if stated.zero?
          raise ArgumentError, "wait needs a condition: `on:` a wake, or a wake's own " \
                               "keyword (#{registry.keys.inspect})"
        end

        raise ArgumentError, "wait names one condition, not #{stated}: compose them instead — " \
                             "`wait on: Wake.mail(...) | Wake.after(30)`"
      end

      # How a matcher reads in a description, a persisted column, and an event
      # payload. A class says its name; anything else — a lambda, a Regexp, an
      # Archetype — says what it inspects as, which is all a reader gets and all
      # a resumed run needs, since the stage re-states its own appetite.
      def self.describe_matching(matching)
        matching.is_a?(Module) ? matching.name.to_s : matching.inspect
      end

      def self.readable(io) = ReadableWake.new(io)

      def self.writable(io) = WritableWake.new(io)

      # :reek:UnusedParameters — the floor's signature, for subclasses to honor.
      def due?(now:) = raise(NotImplementedError, "#{self.class} must answer due?(now:)")

      # The base offers nothing, so a domain wake that only knows how to be
      # polled is one method away from working — and a wake whose offers no
      # outfit can use is what makes a park stuck rather than broken.
      # :reek:UnusedParameters — an offer nobody makes is the point.
      def offer(desk) = nil

      def description = self.class.name.to_s

      # Due when any member is; offers the union of its members' offers. There
      # is deliberately no `all` — readiness is momentary, so a conjunction over
      # it is a race codified as an API (ADR-0020).
      def |(other) = AnyWake.new([self, other])

      # The instant by which this wake will be due, resolved against the clock
      # it is given, or nil when nothing about it is temporal. This is what a
      # job backend books and what the anchor rule stamps.
      # :reek:UnusedParameters — a non-temporal wake has no answer to give.
      def wake_at(now:) = nil

      # Stable across a re-statement of the same wake, which is what lets a
      # re-entry recognize its own standing wait (ADR-0020).
      def wake_key = description

      # Whether this park is a wait for mail, which is a different thing for a
      # scheduler to do about than a wait for a clock (ADR-0019).
      def mail? = false
    end

    # An absolute instant. It carries its own anchor, so it composes freely and
    # a re-entry can never slide it.
    class AtWake < Wake
      attr_reader :time

      def initialize(time)
        super()
        @time = time
      end

      def due?(now:) = now >= @time

      def offer(desk) = desk.offer_deadline(@time)

      # :reek:UnusedParameters — an absolute wake already knows its own instant.
      def wake_at(now:) = @time

      def description = "at #{@time.iso8601}"
    end

    # A relative interval, resolved against the clock at the **first** park and
    # read from the standing Wait thereafter — a wake that re-anchored on
    # every retry would slide forever and never come due (ADR-0020).
    #
    # It is never due on its own account: the Wait compares the clock against
    # the `wake_at` it stamped, which is where the anchor lives.
    class AfterWake < Wake
      attr_reader :seconds

      def initialize(seconds)
        super()
        @seconds = seconds
      end

      # :reek:UnusedParameters — the anchor is the Wait's, not the wake's.
      def due?(now:) = false

      def offer(desk) = desk.offer_deadline(nil)

      def wake_at(now:) = now + @seconds

      def description = "after #{@seconds}s"
    end

    class IoWake < Wake
      attr_reader :io, :interest

      def initialize(io, interest:)
        super()
        @io = io
        @interest = interest
      end

      # :reek:UnusedParameters — readiness is asked of the handle, not the clock.
      def due?(now:)
        readable, writable = IO.select(*select_sets, nil, 0)
        @interest == :read ? !readable.to_a.empty? : !writable.to_a.empty?
      end

      def offer(desk) = desk.offer_io(@io, interest: @interest)

      def description = "#{@io.inspect} #{@interest}able"

      private

      def select_sets = @interest == :read ? [[@io], nil] : [nil, [@io]]
    end

    # Split from `IoWake` so the naming convention can resolve `readable:` and
    # `writable:` on its own, without the registry having to hold a factory that
    # only exists to fill in an `interest:`.
    class ReadableWake < IoWake
      def initialize(io) = super(io, interest: :read)
    end

    class WritableWake < IoWake
      def initialize(io) = super(io, interest: :write)
    end

    # Mail matching a pattern has arrived (ADR-0019). `due?` is the courier's own
    # peek, which is why asking is never taking: the claim happens after the peek
    # passes, inside the stage, where it can be settled with it.
    #
    # The matcher rides in flight only. A lambda has no column and does not need
    # one — a resumed run re-runs the stage, and the stage re-states its own
    # appetite. State round-trips, control re-derives.
    class MailWake < Wake
      attr_reader :matching, :handle

      # `wait mail: Confirmation` names a matcher and nothing else, because the
      # courier and the handle are the journey's own and no call site should have
      # to say so.
      def self.for_journey(journey, matching)
        new(matching:, courier: journey.journey_courier, handle: journey.journey_handle)
      end

      def initialize(matching:, courier:, handle:)
        super()
        @matching = matching
        @courier = courier
        @handle = handle
      end

      # :reek:UnusedParameters — whether mail is here is not a question for the
      # clock.
      def due?(now:) = @courier.mail?(matching: @matching, by: @handle)

      def offer(desk) = desk.offer_mail(@handle, matching: @matching)

      def description = "mail matching #{Wake.describe_matching(@matching)}"

      def mail? = true
    end

    # Due when any member is (ADR-0020). Its persisted face is the **earliest**
    # deadline among its members — the one offer a job backend can book — and
    # nil when no member is temporal.
    class AnyWake < Wake
      attr_reader :wakes

      def initialize(wakes)
        super()
        @wakes = wakes.freeze
      end

      def due?(now:) = @wakes.any? {|wake| wake.due?(now:) }

      def offer(desk) = @wakes.each {|wake| wake.offer(desk) }

      def wake_at(now:) = @wakes.filter_map {|wake| wake.wake_at(now:) }.min

      def description = @wakes.map(&:description).join(" or ")

      def mail? = @wakes.any?(&:mail?)

      def |(other) = AnyWake.new(@wakes + [other])
    end
  end
end
