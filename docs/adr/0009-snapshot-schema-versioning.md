# ADR-0009 — Snapshot schema versioning: restore never guesses

**Status:** accepted

## Context

Snapshots outlive the classes that captured them: a run can snag across a deploy
that reshapes what its journey snapshots. A restore that guessed at a stale shape
would corrupt state silently, at the worst possible moment — mid-resume, in a
background job.

## Decision

Every snapshot carries the schema version of the class that captured it, and restore
dispatches on it:

```ruby
snapshot_version 2
snapshot_upcast(from: 1, to: 2) {|members| members.merge(thing: normalize(members[:thing])) }
```

- `snapshot_version N` declares (inherited; a subclass may bump independently;
  undeclared reads as 1). Bump whenever a member's presence or format changes.
- `snapshot_upcast(from:, to:)` registers a **single-step** transform over the
  captured members Hash; `to:` must be exactly one above `from:`, and restore chains
  consecutive steps (1→2→3) automatically.
- Dispatch, through one chokepoint shared by the in-memory restore path and the
  haven's own: equal → restore unchanged; bridgeable gap → run the chain; missing
  step, or a stored version newer than the class's own → raise
  `Journeys::SnapshotVersionMismatch` (a `StageError`) **before any ivar is touched**.
  A version mismatch the haven meets on restore is classified as that row's own
  fault (`FaultyRecordError`), the same as any other restore fault.
- Durable journeys stamp a `snapshot_schema_version` column (default 1, not null)
  on every boundary write and check it on load. It is not a snapshot column, so the
  purge never clears it.
- **A snapshot with no members skips the gate**: a version stamps what members
  *mean*, so with none there is nothing to misinterpret — which keeps every
  already-finished row loadable after a bump, and stops an upcaster from
  manufacturing data over an empty hash.

## Consequences

- A version-stranded run fails loudly and diagnosably instead of restoring garbage:
  the haven classifies the mismatch as that row's own `FaultyRecordError`, `JourneyJob`
  reports it and ends the run by column write, and a later redelivery finds it `over?`
  rather than retrying a mismatch no retry can fix. A run whose class answers
  `journey_retried_by_sweep?` is reported and left in flight instead, for the
  retention sweep to report again until it is repaired.
- The upcaster registry is the deliberate, reviewable place shape migrations live —
  a chain of small steps rather than one clever transform.
- Forgetting the bump is the anti-pattern: changing what a member captures without
  `snapshot_version` + `snapshot_upcast` trades a named error for silent corruption.

## Addendum: an additive accumulator may be guarded instead of versioned

A member added later needs no `snapshot_version` bump or upcast when all of these hold:

- it is a numeric accumulator, only ever added to (a call count, a token count);
- `initialize` seeds it at its identity element (0, or nil read as 0);
- its "didn't exist yet" state, nil after a restore (which skips `initialize`), means
  the same as that identity element.

The accumulator guards its own read, `@count = @count.to_i + n`, so a snapshot captured
before the member existed starts from nothing instead of raising. Nothing is guessed:
the stale state and the seed state are the same value, and an upcast would only restate
what `.to_i` already says at the read site. Every writer and reader of such a member
must go through the guard.

Any other new member (a non-additive value, one whose absence differs from its seed, a
changed format) still takes the bump and the upcast. Retrofitting a guarded member to
the versioned mechanism stays possible.
