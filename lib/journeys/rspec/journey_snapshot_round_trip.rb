# frozen_string_literal: true

module Journeys
  module Journey
    module Diagnostics
      # A resting state's snapshot must survive capture -> restore ->
      # re-capture unchanged: a member that drifts on its own round trip is a
      # resumability bug in a framework whose whole point is resumable
      # processes. Fires on every halt (`:stage_committed`, `:stage_snagged`,
      # `:journey_failed`, `:stage_waiting`) and diffs the two snapshots with
      # `super_diff` where the suite has it.
      #
      # A class that declares no snapshot members has nothing to check, and
      # stays silent. An `ActiveRecord`-backed journey is checked too:
      # `Snapshottable` captures and restores every member through
      # `instance_variable_get`/`_set` rather than through a column accessor,
      # so `from_snapshot`'s bare `allocate` — never running `initialize` — is
      # exactly as safe there as anywhere else.
      #
      # `super_diff` is optional and loaded only to print a divergence: a
      # suite without it reads the two snapshots whole.
      # Registers itself on `Diagnostics.registry`, so a host that wears
      # `:strict` (the test bench's own posture) picks it up without the
      # posture being redeclared.
      class SnapshotRoundTripListener
        RESTING_EVENTS = %i[stage_committed stage_snagged journey_failed stage_waiting].freeze

        def initialize(mode: :warn) = @mode = mode

        # :reek:ControlParameter — a listener is handed every event and answers
        # for one, which is the protocol rather than a branch on a flag.
        # :reek:FeatureEnvy — deciding whether this journey is in scope is
        # entirely about the journey and its class.
        def call(event, journey, **_payload)
          return unless RESTING_EVENTS.include?(event)
          return if journey.class.journey_snapshot_members.empty?

          check(journey)
        end

        private

        def check(journey)
          snapshot = journey.snapshot
          round_trip = journey.class.from_snapshot(snapshot).snapshot
          before = normal_form(snapshot)
          after = normal_form(round_trip)
          return if before == after

          Diagnostics.complain(Finding.of(journey, diagnostic: :snapshot_round_trip,
                                                   message: divergence(journey, before, after)), mode: @mode)
        end

        # An `error` compares through a normal form so a re-raised snag does
        # not diverge on object identity. `wait` needs the same treatment —
        # `Wait` defines no `==`, so two restores of the same wake would
        # otherwise diverge on nothing but being different objects. `enacted`
        # (an `EnactedLedger`) does define `==` well, by content, so it never
        # causes a false divergence on its own — but `SuperDiff.diff` below
        # calls `#inspect` on whatever it cannot diff structurally, and
        # `EnactedLedger` has none of its own, so an *unrelated* diverging
        # member's diff used to print two raw ledger object addresses
        # alongside it, different on every run even when the ledger itself
        # never changed — noise that kept two failures from ever diffing
        # clean. `to_data` is the same plain, comparable form `==` already
        # trusts.
        # :reek:FeatureEnvy — building a snapshot's normal form is entirely
        # about the snapshot's own three identity-sensitive fields.
        def normal_form(snap)
          snap.with(error: normal_error(snap.error), wait: snap.wait&.to_data, enacted: snap.enacted.to_data)
        end

        def normal_error(error) = error.is_a?(Exception) ? [error.class.name, error.message] : error

        # `Snapshot` declares a field called `members`, which shadows `Data`'s
        # own introspection method of the same name — the one `super_diff`
        # reaches for to diff two `Data` objects generically. Handing it each
        # side's `#to_h` instead (unaffected by the shadowing) sidesteps that
        # without writing a diff of our own.
        def divergence(journey, before, after)
          "#{Journey.class_label(journey.class)} does not round-trip through its own " \
            "snapshot at #{journey.journey_cursor.inspect} — capture, restore, and " \
            "re-capture should agree. The usual cause is a member's capture:/restore: " \
            "pair that are not true inverses of each other:\n#{difference(before.to_h, after.to_h)}"
        end

        def difference(before, after)
          require "super_diff"
          SuperDiff.diff(before, after)
        rescue LoadError
          "captured: #{before.inspect}\nrestored: #{after.inspect}"
        end
      end

      register :snapshot_round_trip, SnapshotRoundTripListener
    end
  end
end
