# ADR-0010 — Persistence is an observation

**Status:** accepted; amended by
[ADR-0033](0033-a-durable-journey-is-persisted-by-a-mapping-to-its-row-or-record.md)
(the store is a mapping written per data-access layer, and the load path is its
restore)

## Context

Durability could have been baked into the machinery (every journey knows how to save
itself) or bolted on per class (each journey hand-writing column updates). The first
couples a pure-Ruby core to ActiveRecord; the second scatters the boundary rule
([ADR-0004](0004-a-boundary-is-a-consistency-point.md)) across the fleet and lets a
save site drift outside outcome application — which shipped, once, as an after-stage
`ensure` that projected mid-stage state.

## Decision

**All persistence mapping is from snapshots, and the wiring is a listener.**

- `include Podhost::ActiveRecordJourney` is **sugar over observation**: all it
  contributes is a `Journeys::PersistenceListener` watching its own journey, plus AR
  ergonomics — identity, finders, `launch`, the `after_find` load path. The machinery
  holds no persistence knowledge.
- The listener subscribes to the **outcome events**, which is what places the write
  inside outcome application: a journey at rest is always durable (every commit and
  snag writes); a stage that escapes without an outcome writes nothing.
- It is the audience's **scribe** rather than one of its listener scopes
  ([ADR-0011](0011-listeners-describe-never-decide.md)): notified ahead of every
  observer, so a boundary is durable before anyone is told about it, and keeping the
  failure semantics observation gave up — a refused write is a `StoreError` for
  whoever owns retries, not a counted incident.
- Every write rides `#snapshot` through a **store** (`Journeys::Store::ActiveRecord`)
  mapping registers onto ordinary columns — `log` (JSON), `cursor` → `stage`,
  `error` → `error_message`, `failed`, `enacted` — and each declared member with a
  same-named column as JSON. Projection stays columnar so reporting can query run
  tables. A member with no matching column stays in-memory only.
- **The store, not the journey, ends resumability**: arrival and abandonment take the
  members-blanking write ([ADR-0008](0008-snapshots.md)).
- A store failure escapes as `StoreError`; staleness (`lock_version`) as
  `StaleStoreError`, which `JourneyJob` retries — re-`find`, exit if the winner
  finished, resume from the winner's boundary otherwise
  ([ADR-0004](0004-a-boundary-is-a-consistency-point.md)); and one row's own
  refusal as `FaultyRecordError`, which a batch skips. The ActiveRecord
  concretization classifies reads the same way (`journey_read`), since a row can
  be refused on the way back in as well as out.
- Async dispatch is `.launch`, which routes through the outfit's launch strategy and
  enqueues the shared `Journeys::JourneyJob` (find → `traverse!`). A bespoke job
  class re-creating the run bypasses the seam and duplicates the machinery.
- **A strategy arranges the run or raises `LaunchRefused`.** Saving and arranging are
  two acts and the second fails on its own, so a strategy that answers falsely leaves
  a caller unable to tell a scheduled run from an abandoned one — and telling the user
  their work has begun is the caller's next move. Truthiness is deliberately *not* the
  signal: a strategy returning nil has not lied, and one queue adapter's `false` is an
  artifact of that adapter rather than the protocol. `ActiveRecordJourney#launch`
  saves, arranges, and only then yields to the caller, so the input a run was built
  from is released against an arranged run rather than a merely durable row; a refused
  launch ends the run there with `:launch_refused`, because nothing
  scans for saved-but-unenqueued rows and one left untouched reads as in flight.
- **`reload` does not refresh the registers** — `after_find` does. A journey whose
  row changed underneath keeps stale in-memory registers; load a fresh instance when
  the question is what the row now says.
- **Table ownership:** a table the host application creates has its migrations in host
  `db/migrate`, `FeedReconciliation`'s table included. A host migration on a
  table some host may keep elsewhere, were one to touch such a table
  (`podhost_note_records`), would ask `table_exists?` before touching it.

The store protocol (`write` / `write_without_members`) is the framework's; the AR
store and `ActiveRecordJourney` are the host's concretization, on the app side of the
line ([ADR-0023](0023-the-framework-host-boundary.md)).

## Consequences

- A plain `Journey` is testable with no database anywhere; persistence is a growth
  direction (swap the include), transparent to most clients.
- An alternate store is a store swap, not a rewrite.
- Nothing mid-stage is ever projected, by construction — the placement requirement is
  satisfied by *what the listener subscribes to*, not by discipline at save sites.
- Growing a run onto `ActiveRecordJourney` extends its lifetime, which drags in the
  durable-authority rule — [ADR-0022](0022-durable-journeys-need-durable-authority.md).
