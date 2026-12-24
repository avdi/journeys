# frozen_string_literal: true

module Journeys
  module Journey
    # Where a journey is, and how it gets to the next place (ADR-0025): the **log** of
    # completed stages, the **cursor** it will attempt next, the program counter
    # the cursor falls back to, and the provisional next a running stage may set.
    #
    # These four were always one thing — every one of them changes together, on
    # commit — and the rules over them are the pattern's least obvious: a
    # provisional next commits only if the stage completes (ADR-0002); completing an
    # itinerary stage advances the counter, while completing a diversion leaves it
    # where the cursor last stood, so the diversion falls through rather than
    # rewriting the plan (ADR-0002); and the counter is derivable from the log, which
    # is why it is not a snapshot field.
    #
    # The plan is asked for, never held: `itinerary` is an overridable instance
    # method, so a journey that computes its plan gets the same answers here.
    class Position
      def initialize(plan:)
        @plan = plan
        @log = []
      end

      attr_reader :log

      def cursor = @cursor ||= @plan.call.first

      # No argument reads; an argument provisionally stages `name` as the next
      # stage, committed only if the running stage completes.
      def stage_next(name)
        target = name.to_sym
        raise StageError, "stage :finished is reserved" if target == FINISHED

        @provisional_next = target
      end

      def started? = @log.any?

      def finished? = cursor == FINISHED

      def at?(name) = cursor == name

      # Log-based, not counter-positional (ADR-0002): the log tolerates repeats
      # (ADR-0002), so a stage diverted back onto reads `past?` and `at?` at once — the
      # cursor sits on it again, and its earlier completion is still on the
      # record.
      def past?(name) = @log.include?(name.to_s)

      # One transition, all four fields: the completed stage joins the log, the
      # counter advances past it, and the cursor takes the provisional next if a
      # stage set one, else the counter.
      def commit(completed)
        @log << completed.to_s
        advance_counter(completed)
        @cursor = @provisional_next || @counter
        @provisional_next = nil
        @cursor
      end

      # A stage that snagged or declared failure never had its redirect
      # honored: the cursor holds where it is, so a retry re-runs the same stage.
      def discard_provisional = @provisional_next = nil

      # Restoring is the log plus the cursor; the counter is re-derived, which is
      # what lets a journey restored while diverted fall through to the itinerary
      # position the cursor never left.
      def restore(cursor:, log:)
        @cursor = cursor
        @log = log.dup
        @counter = derived_counter
        self
      end

      private

      # ADR-0002 program-counter fall-through: completing an itinerary stage moves the
      # counter to the entry after it; completing a diversion leaves it where the
      # cursor last stood on the itinerary.
      def advance_counter(completed)
        plan = @plan.call
        index = plan.index(completed)
        @counter =
          if index
            plan[index + 1] || FINISHED
          else
            @counter || plan.first
          end
      end

      # The log fully determines the counter: the successor of the last
      # on-itinerary entry IS the live counter, which is why the counter is not a
      # Snapshot field.
      # :reek:FeatureEnvy — a walk over the plan is what the derivation is.
      def derived_counter
        plan = @plan.call
        last_on_itinerary = @log.map(&:to_sym).reverse.find { plan.include?(_1) }
        return unless last_on_itinerary

        plan[plan.index(last_on_itinerary) + 1] || FINISHED
      end
    end
  end
end
