# ADR-0032 — The root of a drive is named on every event it causes

**Status:** accepted

## Context

[ADR-0011](0011-listeners-describe-never-decide.md) gave every event the join key of the
journey it is about. A child journey keys to itself, so the events that matter most for
cost and quality — `transcription.*`, the rowless children of an episode import — could
not be selected by the run that caused them. A completion is not even an excursion: the
adapter traverses it bare inside a stage body, so nothing threaded through an excursion
reaches it.

## Decision

Every event emitted while a drive is in progress carries the root's join key as
`root_journey:` / `root_journey_id:`, beside the key of the journey it is about. The root
is the first journey whose stage is running on the fiber, and its own events carry it too,
so "everything this run caused" is one predicate.

`journey_do_stage` names the root for the duration of the outermost stage
(`Journeys.in_flight`); a drive nested inside it only yields, and the outermost exit clears
the root, including on a throw or a raise. Emitters read it at emit time
(`Journeys.root_for`): the `Telemetry` mixin, the `TelemetryListener`, and the two emitters
that reach the adapter directly (`QuarantineReport` and the store's unregistered-reason
count). A caller that passes `root_journey:` or `root_journey_id:` names the root whole, as
it does `journey:`.

## Consequences

- The root is a property of the drive, held in fiber storage as a small mutable cell
  (`FlightCell`) that names the root journey. It is not stored on a child, not a snapshot
  member, and not on the outfit, which is shared across threads. A child restored from a
  snapshot finds the root because it is driven again inside its parent's stage.
- The cell holds the journey rather than its identity, so events after the root's first
  save carry its row id.
- The outermost `in_flight` makes the cell; a nested one only yields. On the outermost
  exit, including a throw or a raise, the cell is cleared and fiber storage reset.
- Fiber storage is copied shallowly into a fiber or thread created inside a stage, so every
  copy shares the one cell. A guest fiber minted inside a stage inherits the root while the
  stage runs. A thread or fiber that outlives the stage finds the cell cleared: it names no
  root, its `root_in_flight` is nil, and it does not hold the run in memory.
- A journey driven outside any stage, such as a relay's successor, starts a flight of its
  own.
- A cleared cell counts as no drive, so a straggler that drives a journey of its own after
  the stage exits starts a flight of its own and names that journey as root. An unawaited
  guest that outlives its parent's outermost stage does the same and names itself root.
- A thread that calls a nested `in_flight` while the stage is live yields on the shared
  cell, so if it outlives the stage it loses the root when the stage exits.
- An event emitted outside any stage names no root: an `abandon!` from a caller, a mail
  posted from outside a drive. The job's own events run outside a stage and name their run
  as root explicitly.
- Crossing a queue boundary from inside a run would need a column to carry the root; no
  such launch exists.
- A span tree (span id and parent span id) can be built on top of this without undoing it.
