# frozen_string_literal: true

module Journeys
  module Journey
    # Decides how often a repeat of something already reported is worth
    # telling anyone about again. The first occurrence of a key reports in
    # full; every repeat after that is tallied instead, and released as one
    # summary whenever `release_when` answers true for the key's occurrence
    # count so far (2 or more), so something wrong on every event costs the
    # log a handful of lines rather than one per event.
    #
    # A key is any value with value equality that answers
    # `residual_warning(count)`: the line a flush at exit warns with for the
    # repeats still tallied against it.
    #
    # Reached by every thread and fiber a host runs journeys on, so advancing
    # a tally is mutex-guarded. The report a release yields to is called
    # outside the lock, so a slow or blocking reporter never serializes the
    # threads behind it; flushing at exit holds the same discipline,
    # collecting what is pending before releasing the lock to warn about it.
    #
    # Entries live for as long as this throttle does: a tally survives the
    # code it counted, on the expectation that the population of keys is
    # small and reused. `MAX_TRACKED` bounds the damage a caller minting a
    # fresh key per request can do; it does not make minting keys that way
    # correct. Past it, quiet keys are forgotten first, then the oldest key,
    # whose pending repeats are warned about as a flush at exit would.
    class RepeatThrottle
      # Releases on the 10th, 100th, 1000th, ... occurrence. `Integer#digits`
      # keeps it exact at every magnitude: a positive integer is a power of
      # ten exactly when its decimal digits sum to one.
      EVERY_DECADE = ->(occurrences) { occurrences.digits.sum == 1 }

      # Comfortably above every ambient listener this engine or a host boots
      # with — reaching it means something is minting keys it should be
      # reusing instead, not that legitimate use has grown too large.
      MAX_TRACKED = 10_000

      # Releases on every nth repeat: occurrence n + 1, 2n + 1, ...
      def self.every(nth) = ->(occurrences) { ((occurrences - 1) % nth).zero? }

      # How many times a key has occurred since it was first seen, and how
      # many of its repeats are still waiting on a release.
      Tally = Struct.new(:occurrences, :pending) do
        def self.fresh = new(1, 0)

        # The count suppressed since the last release when `release_when`
        # releases this repeat, `:suppressed` otherwise.
        def repeat(release_when)
          self.occurrences += 1
          self.pending += 1
          release_when.call(occurrences) ? release : :suppressed
        end

        def drain = pending.tap { self.pending = 0 }

        private

        # The pending count includes the repeat releasing it; what a release
        # reports as suppressed is everyone *before* it.
        def release = drain - 1
      end

      def initialize(release_when: EVERY_DECADE)
        @release_when = release_when
        @tallies = {}
        @mutex   = Mutex.new
      end

      # Opt-in and separate from `.new`, so a spec building throttles by the
      # dozen adds no `at_exit` hook for each one it never needed. Best-effort
      # by nature, twice over: a hard kill or a crash never runs an `at_exit`
      # hook at all, and whatever is still pending at that point is lost with
      # it — the periodic release is the guarantee that survives that case.
      # And a graceful exit's own flush answers only to stderr, never through
      # a host's funnel: nothing here retains what a repeat carried beyond its
      # key, so there is nothing left to hand a reporter that expects more,
      # and a process already exiting is the last place to trust for a
      # network round trip to a tracker anyway.
      def flush_at_exit
        at_exit { flush }
        self
      end

      # Yields once for a key never seen before, and again on every repeat
      # `release_when` releases, each time with the count suppressed since
      # the last report (nil the first time). Every call in between yields
      # nothing — it still happened, but nobody is told about this one on
      # its own.
      def report(key)
        outcome, evicted = advance(key)
        warn_residual(*evicted) if evicted
        yield outcome unless outcome == :suppressed
      end

      private

      def advance(key)
        @mutex.synchronize do
          next first_seen(key) unless @tallies.key?(key)

          [@tallies[key].repeat(@release_when), nil]
        end
      end

      # The first occurrence, and the key evicted to make room for it with
      # its pending count, if one had to be.
      def first_seen(key)
        evicted = make_room if @tallies.size >= MAX_TRACKED
        @tallies[key] = Tally.fresh
        [nil, evicted]
      end

      def make_room
        evict_quiet
        evict_oldest if @tallies.size >= MAX_TRACKED
      end

      # Cheap and approximate on purpose: dropping every key with nothing
      # pending makes room without picking a single "least recently used" one
      # to evict, at the cost of occasionally reporting a quiet key's next
      # repeat as if it were its first.
      def evict_quiet = @tallies.reject! {|_key, tally| tally.pending.zero? }

      # Every key left has repeats pending, so the oldest is dropped with
      # its count rather than letting the table grow past its bound.
      def evict_oldest
        key, tally = @tallies.shift
        [key, tally.drain]
      end

      # Drained under the lock, since that is where the tallies live; warned
      # about outside it, since a key's warning may run code the lock cannot
      # bound, and one bad warning must not cost every other key's final
      # count.
      def flush = drain_pending.each {|key, count| warn_residual(key, count) }

      def drain_pending
        @mutex.synchronize do
          @tallies.filter_map {|key, tally| [key, tally.drain] unless tally.pending.zero? }
        end
      end

      def warn_residual(key, count)
        Kernel.warn(key.residual_warning(count))
      rescue Quarantinable
        nil
      end
    end
  end
end
