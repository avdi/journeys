# frozen_string_literal: true

module Journeys
  module Journey
    # What a wake offers a concierge (ADR-0020). One method per kind of thing an
    # outfit could block on, all of them no-ops by default, so a wake calls back
    # whatever it has and a concierge takes only what it can use.
    #
    # It also knows how to turn those offers into the arguments a wait is made
    # of, because that arithmetic is about the offers rather than about the
    # waiting: the concierge orchestrates, the desk answers.
    class WakeDesk
      attr_reader :deadlines, :ios, :cadences, :mail

      def initialize
        @deadlines = []
        @ios = []
        @cadences = []
        @mail = []
      end

      # A nil deadline means "temporal, but the instant is the Wait's stamp"
      # — an unresolved relative wake saying so rather than staying silent.
      def offer_deadline(time) = @deadlines << time

      def offer_io(io, interest:) = @ios << [io, interest]

      def offer_cadence(seconds) = @cadences << seconds

      # Mail is offered for a concierge that can arm a delivery hook — the fiber
      # one, when it comes (ADR-0019). It deliberately does **not** make a desk
      # non-barren: no shipped concierge can wait for mail, and under a
      # synchronous outfit a park on mail nobody else can post *is* a deadlock,
      # which is exactly what stuck means.
      def offer_mail(handle, matching:) = @mail << [handle, matching]

      # Nothing anyone could watch: what makes a park stuck rather than
      # broken (ADR-0020).
      def barren? = @deadlines.empty? && @ios.empty? && @cadences.empty?

      def readable = handles(:read)

      def writable = handles(:write)

      def watching_handles? = !@ios.empty?

      # How long to wait: to the earliest deadline offered (or the Wait's own
      # stamp), else the tightest cadence anyone asked for, else nothing — which
      # is `IO.select`'s own spelling of "no timeout".
      # :reek:NilCheck — the absence of a deadline is the branch, not a gap.
      def timeout(from:, stamped:)
        deadline = ([stamped] + @deadlines).compact.min
        return @cadences.min if deadline.nil?

        [deadline - from, 0].max
      end

      private

      def handles(interest) = @ios.select {|_io, offered| offered == interest }.map(&:first)
    end

    # The Outfit's waiting component (ADR-0020) — the figure the metaphor was
    # missing, as the Courier is for mail. It takes a wake-up call, holds many
    # guests' at once, knows when each comes due, and rouses the sleeper. It
    # does none of the guest's business for it.
    #
    # **It decides *when*, never *what*.** A concierge cannot complete a stage,
    # write a register, or clear an error; all it can ever cause is another step
    # to be attempted, and `journey_do_stage` remains the only writer (ADR-0011).
    # That is what keeps it out of the guide layer's jurisdiction — a guide
    # decides whether and how a child runs again, a concierge only answers
    # whether now is a time.
    #
    # `attend` has **three** answers, not two, and the third is the one a
    # two-valued protocol gets wrong (ADR-0020): `:parked` means *will not* and
    # `:stuck` means *cannot*. Collapsing them would make the test concierge
    # — which declines every park by design — report every patient waiter as a
    # deadlock.
    class Concierge
      def now = Journey.now

      # Blocks honestly between steps, which is where Pause's sleep should have
      # been all along: at a boundary, with the park observable and the reason
      # on the record, replaceable by swapping one Outfit slot. `blocking:
      # false` — the drive said `wait: false` — polls and arranges without
      # sleeping, which is the whole of what that keyword suppresses.
      # :reek:BooleanParameter :reek:ControlParameter — `blocking:` is the
      # protocol's own flag, and declining to sleep is what it selects.
      def attend(wait, blocking: true)
        desk = survey(wait)
        return :stuck if desk.barren? && !wait.due?(now:)

        wait_out(desk, wait) if blocking
        verdict(wait)
      end

      private

      def verdict(wait) = wait.due?(now:) ? :proceed : :parked

      def survey(wait) = WakeDesk.new.tap {|desk| wait.wake&.offer(desk) }

      def wait_out(desk, wait)
        return if wait.due?(now:)

        seconds = desk.timeout(from: now, stamped: wait.wake_at)
        return if seconds&.negative?

        desk.watching_handles? ? select_on(desk, seconds) : sleep(seconds)
      end

      def select_on(desk, seconds)
        IO.select(non_empty(desk.readable), non_empty(desk.writable), nil, seconds)
      end

      def non_empty(handles) = (handles unless handles.empty?)
    end

    # Time as a value a spec moves (ADR-0020): it never advances on its own, so a
    # park is always *observable* and time moves only when something says so —
    # through the same seam production waits through, with no `Time` stubbing
    # anywhere. Held by a concierge rather than mixed into one, because a clock
    # is a collaborator every kind of desk can keep.
    #
    # It starts at a fixed, plainly fake epoch (ADR-0040): a spec that forgot to
    # state its time shows it at a glance, and one that cares says `elapse(to: t)`.
    class VirtualClock
      EPOCH = Time.utc(2000, 1, 1).freeze

      attr_reader :now

      def initialize(now: EPOCH) = @now = now

      # `advance(30)` and `advance(to: t)` are the two arities ADR-0020 settled
      # on; `Elapse` says which was meant.
      def advance(seconds = nil, to: nil) = @now = Elapse.of(seconds, to:).from(@now)
    end

    # A concierge on a clock it is handed (ADR-0020, ADR-0040). It never blocks and
    # never books, so a park is always observable. Any clock answering `now` and
    # `advance` will do, since it only reads the clock and moves it on request.
    #
    # It answers `:parked`, not `:stuck`, for any wake it recognizes: that is
    # the distinction which keeps the stuck report meaningful in the one place
    # it matters most.
    class TestConcierge < Concierge
      include ClockedConcierge

      def initialize(clock: VirtualClock.new)
        super()
        @clock = clock
      end

      # :reek:BooleanParameter :reek:UnusedParameters — a concierge that never
      # blocks has nothing to suppress, and the protocol is the protocol.
      def attend(wait, blocking: true) = super(wait, blocking: false)
    end
  end
end
