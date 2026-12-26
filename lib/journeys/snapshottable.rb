# frozen_string_literal: true

module Journeys
  module Journey
    # The journey's own snapshot protocol: assembling its registers into a
    # detached `Snapshot` value, rendering that as the plain hash a store or a
    # parent journey can serialize, and writing it back on restore.
    #
    # The mixin survives ADR-0025 because these four are what a *host* answers for —
    # nesting guarantee 3 makes `#to_journey_snapshot` part of the member
    # protocol, so another journey's snapshotter calls it. The capture/restore
    # ladders that used to live here are a `Journey::Snapshotter`, which is where
    # the rungs and their rules belong.
    module Snapshottable
      def journey_snapshotter = @journey_snapshotter ||= Snapshotter.new(journey: self)

      def journey_snapshot
        klass = self.class
        snapshotter = journey_snapshotter
        Snapshot.new(
          cursor: journey_cursor, log: journey_log.dup.freeze,
          error: snapshotter.capture_value(journey_error),
          failed: journey_failed?, members: snapshotter.captured_members.freeze,
          version: klass.snapshot_version,
          enacted: journey_enacted.dup.freeze,
          wait: journey_wait&.detached,
          next_leg: journey_relay.named
        )
      end
      alias snapshot journey_snapshot

      # Journeys are themselves snapshot members (nesting guarantee 3):
      # a plain string-keyed hash any store can serialize.
      # :reek:FeatureEnvy
      def to_journey_snapshot
        snap = journey_snapshot
        { "cursor" => snap.cursor.to_s, "log" => snap.log.to_a,
          "error" => snap.error, "reason" => journey_error.is_a?(Symbol), "failed" => snap.failed,
          "members" => snap.members.transform_keys(&:to_s),
          "version" => snap.version, "enacted" => snap.enacted.to_data,
          "wait" => snap.wait&.to_data }
      end

      # Restore dispatches on the snapshot's schema version (ADR-0009): a version
      # matching this class's current snapshot_version restores unchanged; a
      # bridgeable gap runs the members Hash through the registered
      # snapshot_upcast chain first; an unbridgeable one raises
      # SnapshotVersionMismatch before any ivar is touched.
      def journey_restore_snapshot(snap)
        journey_position.restore(cursor: snap.cursor&.to_sym, log: snap.log)
        journey_restore_outcome(error: snap.error, failed: snap.failed, wait: snap.wait)
        @journey_enacted = EnactedLedger.from_data(snap.enacted)
        journey_relay.restore(snap.next_leg)
        members = self.class.journey_upcast_snapshot_members(snap.members, from: snap.version)
        members.each do |name, data|
          instance_variable_set(:"@#{name}", journey_snapshotter.restore_member(name.to_sym, data))
        end
        self
      end
    end
  end
end
