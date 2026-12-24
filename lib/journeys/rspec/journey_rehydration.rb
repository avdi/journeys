# frozen_string_literal: true

# Spec setups manufacture "before" states through the snapshot layer: reach a
# journey state once, then assert against a fresh instance rebuilt from that
# state, so every such example also exercises capture/restore.
#
# All synthesis goes through the official rehydration mechanism — a
# `Journey::Snapshot` fed to `from_snapshot` for in-memory journeys, row state
# fed to `find` for ActiveRecord ones. No helper pokes journey internals.
# Setups that genuinely want to WALK a live journey to a point use the core
# `traverse(to:/through:)` targets instead of these helpers.
# :reek:DataClump — the snapshot-state tuple is the shared vocabulary here.
module JourneyRehydration
  # In-memory journeys: rebuild through the detached Snapshot value.
  def rehydrated(journey) = journey.class.from_snapshot(journey.snapshot)

  # ActiveRecord journeys: rebuild through the persisted row.
  def refound(journey) = journey.class.find(journey.id)

  # Builds a journey parked at `stage_name` as though it had genuinely walked
  # there, through the framework's own `Waypoint`. Members are given in their
  # captured (snapshot-data) form. For AR journeys pass the record's column
  # attributes via `attributes:`.
  # :reek:BooleanParameter — mirrors the Snapshot failed flag.
  # :reek:UtilityFunction — a helper over the framework's parking contract.
  def staged_at(klass, stage_name, members: {}, error: nil, failed: false, attributes: {})
    Journeys::Journey::Waypoint
      .new(members:, error:, failed:, attributes:)
      .park(klass, stage_name)
  end

  # The pair to staged_at: performs exactly the parked stage through the
  # machinery, with ordinary commit/snag and fall-through semantics.
  def run_stage(journey) = journey.continue
end
