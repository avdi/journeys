# frozen_string_literal: true

module Journeys
  module Journey
    # A named, literal starting state: the snapshot members a journey holds when
    # it reaches a point on its itinerary, and (for a durable journey) the
    # column attributes its row carries.
    #
    # **Declared, never derived.** A waypoint is written down, not obtained by
    # walking the stages before it — `park` refuses one that names a member
    # the journey does not declare.
    #
    # `members` is the snapshot's own word for the same thing, and shadowing
    # Data's reader keeps one vocabulary.
    # rubocop:disable Lint/DataDefineOverride
    Waypoint = Data.define(:members, :attributes, :error, :failed) do
      # :reek:LongParameterList — one keyword per channel a starting state has.
      # :reek:BooleanParameter — mirrors the Snapshot failed flag.
      def initialize(members: {}, attributes: {}, error: nil, failed: false) = super

      # A journey standing exactly here, built through the class's own parking
      # contract — the public snapshot restore for an in-memory journey, a real
      # row for a durable one.
      def park(journey_class, stage)
        assert_declared_members!(journey_class)
        journey_class.journey_park(self, stage.to_sym)
      end

      # The completed itinerary prefix a journey parked at `stage` would have
      # behind it. `:finished` parks a fully walked journey.
      # :reek:FeatureEnvy — reading the plan is what the prefix is cut from.
      def log_through(itinerary, stage)
        plan = itinerary.map(&:to_sym)
        return plan.map(&:to_s) if stage == FINISHED

        index = plan.index(stage) || raise(
          ArgumentError,
          "#{stage.inspect} is not on the itinerary #{plan.inspect}"
        )
        plan.first(index).map(&:to_s)
      end

      private

      # A member the class never declared would restore into an ivar nothing
      # reads, silently standing a journey in for a stage that never saw it.
      # :reek:FeatureEnvy — the declared set is the class's to answer for.
      def assert_declared_members!(journey_class)
        declared = journey_class.journey_snapshot_members.keys
        undeclared = members.keys.map(&:to_sym) - declared
        return if undeclared.empty?

        raise ArgumentError,
              "#{journey_class} declares no snapshot member #{undeclared.first.inspect}; " \
              "it declares #{declared.inspect}"
      end
    end
    # rubocop:enable Lint/DataDefineOverride
  end
end
