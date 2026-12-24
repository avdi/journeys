# frozen_string_literal: true

module Journeys
  module Journey
    # The fiber outfit's concierge (ADR-0021), and the reactor ADR-0020 said it would
    # be: one desk holding many guests at once, each drive on its own fiber, one
    # clock and one `select` covering all of them.
    #
    # **A park suspends rather than blocks.** The base concierge is alone with
    # one guest, so the only honest thing it can do between steps is sleep. This
    # one has a lobby: a guest that cannot proceed yields its fiber, whoever else
    # can move moves, and the desk waits on the world only when nobody can. That
    # is what the fiber outfit buys — a party of five each waiting five minutes
    # waits five minutes rather than twenty-five, and a member parked on mail is
    # freed by the sibling that posts it rather than by the next round.
    #
    # **Quiescence is by not resuming, and the state model never bends for it**
    # (ADR-0018). A suspension only ever happens at a stage boundary, where
    # `journey_do_stage` has already written the wait to the registers — so a
    # suspended guest's journey reads exactly as it would under the inline loop,
    # and nothing observable lives in a fiber. When the desk runs out of ways to
    # make progress it **unwinds**: every parked guest is resumed with the
    # verdict the base concierge would have given it, every drive returns, and
    # the tree comes to rest exactly where the inline outfit would have left it.
    # Suspension is an optimization over re-entry, never a fifth outcome.
    class FiberConcierge < Concierge
      def initialize
        super
        @lobby = Lobby.new
      end

      # The conveyance's entry point: run one drive as a guest, and hand back
      # what it answered.
      def convey(&body) = attend_to([@lobby.spawn(body)]).first

      # A party's entry point (ADR-0019): every member as its own guest, so a member
      # parked on a wake only a sibling can satisfy is still there when the
      # sibling satisfies it. The block is the caller's own per-member work.
      def abreast(party, &)
        attend_to(party.map {|member| @lobby.spawn(-> { yield(member) }) })
      end

      # The suspension seam (ADR-0020): asked by whoever is driving, at a
      # stage boundary, with the wait already on the register. A guest parks
      # and yields; anyone driving outside the lobby gets the base concierge's
      # answer, which is what keeps a hand-stepped or targeted drive working
      # under a fiber outfit.
      # :reek:BooleanParameter :reek:ControlParameter — the protocol's own flag.
      def attend(wait, blocking: true)
        guest = @lobby.current
        return super unless guest
        return :proceed if wait.due?(now:)

        guest.park(wait, blocking:)
        Fiber.yield
      end

      # How the desk waits on the world for the whole lobby at once, and the
      # place a virtual-clock desk substitutes moving its clock for waiting.
      # Answers whether it actually waited, since a desk with nothing watchable
      # must say so rather than spin.
      # :reek:FeatureEnvy — pooling many guests' offers into one wait is
      # inherently about the desk they were pooled into.
      # :reek:NilCheck — no deadline and no cadence anywhere is `IO.select`'s own
      # "no timeout", and with no handles either it is nothing to wait for.
      def linger(desk, stamped:)
        seconds = desk.timeout(from: now, stamped:)
        if desk.watching_handles?
          IO.select(non_empty(desk.readable), non_empty(desk.writable), nil, seconds)
          return true
        end
        return false if seconds.nil?

        sleep([seconds, 0].max)
        true
      end

      private

      # Sending guests ahead reads the same from inside the lobby and from
      # outside it: a guest waits by yielding its fiber, and the one caller with
      # no fiber to yield runs the desk itself.
      def attend_to(guests)
        host = @lobby.current
        host ? send_ahead(host, guests) : preside(guests)
        harvest(guests)
      end

      def send_ahead(host, guests)
        host.await(guests)
        Fiber.yield
      end

      # The desk's own loop, and the order is the priority: move somebody, wake
      # somebody whose wake came due, wait on the world for everybody, and only
      # then admit there is nothing left to try.
      def preside(goals)
        lobby = @lobby
        until goals.all?(&:done?)
          next if lobby.run_one
          next if lobby.rouse_one(now:)
          next if wait_together
          next if lobby.unwind {|guest| verdict_for(guest) }

          # Unreachable by construction — a guest is running, parked, or waiting
          # on guests that are themselves one of those — and said out loud
          # anyway, because a desk that quietly answered `nil` for a drive still
          # suspended in a fiber would be the one bug with no evidence.
          raise StageError, "the desk has nobody to move and nobody to wake"
        end
        lobby.check_out
      end

      # A drive that said `wait: false` suppresses the wait for everyone, because
      # it asked to be told rather than made to wait.
      def wait_together
        waiting = @lobby.parked
        return false if waiting.empty? || !waiting.all?(&:blocking?)

        waits = waiting.map(&:wait)
        linger(pooled_desk(waits), stamped: waits.filter_map(&:wake_at).min)
      end

      # One desk for the whole lobby: the union of everybody's offers, which is
      # the pooling — the earliest deadline anybody named and every handle
      # anybody is watching, in one wait.
      # :reek:UtilityFunction — a desk is made of the offers, not of the concierge.
      def pooled_desk(waits)
        WakeDesk.new.tap do |desk|
          waits.each {|wait| wait.wake&.offer(desk) }
        end
      end

      # A guest offering nothing anyone could ever watch is stuck — and under
      # this desk that reading is stronger than the base one, because a wait for
      # mail reaches here only once nobody is left who could post it.
      # :reek:UtilityFunction — the verdict is about the guest's own wake.
      def verdict_for(guest) = survey(guest.wait).barren? ? :stuck : :parked

      # A guest's error is the sender's to see, raised where the send happened.
      # :reek:UtilityFunction :reek:FeatureEnvy — collecting what the party
      # brought back is inherently about the party.
      def harvest(guests)
        failure = guests.filter_map(&:error).first
        raise failure if failure

        guests.map(&:value)
      end
    end

    # A virtual clock over the lobby (ADR-0020): it waits by moving its own
    # clock to the earliest deadline anybody offered, which is what waiting means
    # when time is a value. Deterministic and instant — a party of five parked on
    # five-minute wakes settles in microseconds, and the recorded `waits` are the
    # evidence that the desk waited **once** for all of them.
    #
    # It cannot make a handle readable or make mail arrive, so a lobby offering
    # only those is one it declines to wait on, exactly as `TestConcierge`
    # declines every park: the run comes to rest parked, and the spec makes the
    # answer true by hand.
    #
    # Its clock is therefore a `VirtualClock`: handed one that read process time,
    # its waits would have to move the process.
    class TestFiberConcierge < FiberConcierge
      include ClockedConcierge

      VIRTUAL_ONLY = "TestFiberConcierge waits by moving its clock; give it a VirtualClock"

      attr_reader :waits

      def initialize(clock: VirtualClock.new)
        raise ArgumentError, VIRTUAL_ONLY unless clock.is_a?(VirtualClock)

        super()
        @clock = clock
        @waits = []
      end

      # :reek:NilCheck — nothing temporal on offer is a wait a clock cannot make
      # happen, which is a fact about the lobby rather than a gap.
      def linger(desk, stamped:)
        seconds = desk.timeout(from: now, stamped:)
        return false if seconds.nil?

        @waits << seconds
        advance(seconds)
        true
      end

      private

      # Outside the lobby this is the plain test concierge: it never blocks, so a
      # park is observable rather than a delay.
      # :reek:UnusedParameters :reek:UtilityFunction — a desk that never waits
      # has nothing to wait on.
      def wait_out(desk, wait) = nil
    end
  end
end
