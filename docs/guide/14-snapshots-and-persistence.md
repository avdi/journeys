# 14. Snapshots and persistence: surviving process boundaries

Stages hand work forward through plain ivars. `snapshot` declares which of those
round-trip across a process boundary, alongside the four framework registers —
*state round-trips, control re-derives*
([ADR-0008](../adr/0008-snapshots.md)).

## Declaring members

```ruby
snapshot :heuristic_candidates, :feed_reconciliation_id  # plain data, verbatim
snapshot transcript_text: { persist: false },            # content: in flight only
         prompt_messages: { persist: false }
snapshot download:      AudioDownload,                   # rich object via Archetype.for
         record:        Transcriber::TranscriptRecord,
         drafted_notes: [ShowNote]                       # array-of, element-wise
snapshot subscription_event: {                           # custom lambdas — the escape hatch
  capture: ->(event) { event&.id },
  restore: ->(id) { id && SubscriptionEvent.find_by(id:) }
}
```

A keyword member's non-Hash value resolves through `Archetype.for`
([ADR-0024](../adr/0024-archetypes.md)); domain objects that shape their own
serialization implement `#to_archetype`. Journeys are snapshot members already
(a mid-flight child crosses as a declared member). `#snapshot` returns a frozen
value; `Class.from_snapshot` builds a fresh instance without running `initialize`.

**Content lives in flight; only identifiers persist.** `persist: false` members are
omitted from every snapshot and never written even if a column exists —
which is why a stage entered on a resumed run whose content member is gone guards
and diverts back to re-derive:

```ruby
stage def transcribe
  return stage :fetch_audio if restored_without_audio?
  need(:@transcript_text) { … }
end
```

**Versioning** ([ADR-0009](../adr/0009-snapshot-schema-versioning.md)): when you
change what a member captures — shape, rename, codec — bump and bridge:

```ruby
snapshot_version 2
snapshot_upcast(from: 1, to: 2) {|members| members.merge(notes: normalize(members[:notes])) }
```

Restore dispatches on the stored version and **never guesses**: equal restores,
bridgeable gaps chain single-step upcasts, anything else raises
`SnapshotVersionMismatch` before touching an ivar. Member-less snapshots skip the
gate, so finished rows stay loadable after a bump.

## Going durable

```ruby
class EpisodeImport
  include Podhost::ActiveModelJourney
  # …
end

run = EpisodeImport.new(account_id:, source_episodes:)
run.launch                     # the haven lodges it, then the outfit's launch strategy → JourneyJob
```

A durable journey is persisted by its haven ([ADR-0033](../adr/0033-a-durable-journey-is-persisted-by-a-mapping-to-its-row-or-record.md),
[ADR-0034](../adr/0034-a-journey-is-durable-where-its-class-has-a-haven.md)): a
`PersistenceListener` handed to the run's audience as its scribe projects `#snapshot`
through the haven's lodging at every **outcome** — so a journey at rest is always
durable, a stage that escapes without an outcome writes nothing, and registers map to
ordinary columns (`log`, `stage`, `error_message`, `abandonment_reason`, `failed`,
`enacted`, `snapshot_schema_version`, the wait's `wake_at`) that reporting can query.
Members with matching columns persist as JSON; the lodging drops member columns at
arrival and abandonment — never hand-clear them in `arrive`. A durable run's row is
written when the run is launched, handed off through its launch strategy, and
never by a stage. Driving a run in place is not launching it: such a run has no
row, and no id, until its first outcome is written.

What the framework handles for you:

- **Resume**: `JourneyJob` does `find` → `traverse!`; `find` restores registers,
  fields and members through the haven, and stage bodies read `@download` as if the
  process boundary never happened. A need is asked again by the first stage that reads
  it. Never write a
  custom job class — `.launch` is the seam.
- **Single-flight**: `lock_version` on the journey tables; a concurrent delivery's
  refused write escapes as `StaleStoreError`, retried by the job — re-`find`, exit
  if the winner finished, resume from its boundary otherwise.
- **Store failures are not stage failures**: `StoreError` is in the `StageError`
  family; the row holds at the last boundary. A row that cannot be written as it
  stands (validation, aborted save, a violated constraint) or read back into a run
  escapes as `FaultyRecordError`, which a batch skips; a store refusing every row
  escapes as plain `StoreError`, which stops it.
- **A refused launch is not a launch**: the lodge and the enqueue are two acts, and
  the second can fail on its own. The strategy raises `Journey::LaunchRefused`
  rather than answering falsely, because a caller redirecting to a status page has
  no other way to learn the run will never move — and `launch` yields to that caller
  only once the launch is *arranged*, so nothing is released against a row that will
  never be driven. Nothing re-launches such a row unless its class answers
  `journey_retried_by_sweep?`: the archive sweep launches that one again, and
  `launch` leaves it pending. For any other, `launch` ends it there with
  `:launch_refused` rather than leaving it to read as in flight
  to the purge, a cancellation, or the sweep.
- **Only `find` restores the registers** — a durable journey holds no stored object
  to reload in place. Call `Klass.find(id)` for a fresh instance when the question is
  what the run now says.
- **A stage name is stored data**: `log` and `cursor` hold the symbol verbatim and
  `Position#restore` takes both as it finds them. Renaming a stage — `depart` to
  `embark` on 2026-09-08, say — strands every run parked under the old name until
  a migration rewrites the stored values.
- **Lifecycle of stragglers**: `ArchiveSweep` abandons runs untouched past the
  resumability window, skipping and reporting a run whose own row it cannot read
  or write, and launches again, never abandoning, a run whose class answers
  `journey_retried_by_sweep?`; the purge abandons in-flight runs first, then nulls
  snapshot columns and the ledger.

Two rules that come with durability: **table ownership** — a table a library
creates, `FeedReconciliation`'s included, has its migrations in that library's
`db/migrate`; a migration on a table some host may keep elsewhere,
were one to touch such a table (`podhost_note_records`), would ask
`table_exists?` before touching it — and
**durable authority**
([ADR-0022](../adr/0022-durable-journeys-need-durable-authority.md)): a durable
journey may act only on authority that survives as long as the run — record it as
a re-checkable event (its id a snapshot member, re-verified where the sensitive
input is re-derived), or keep the journey non-durable.

## Fields: what outlives the run

A `Journey::Durable` class declares two kinds of durable state, and they answer
different questions. **If the run needs it to resume, it is a snapshot member. If
the world needs to know it after the run, it is a field.**

A field declares its default, whether a new run must be given it (`required:`), and
metadata. The framework reads one key itself: `ending: :clear` marks what lived only
while the run could resume, which every ending clears and every haven masks when it
shows the run's storage. Every other key is for the haven that persists the class —
a retention model is an application's, not the framework's. A key names the
capability that reads it (`erasure:` is read by `haven.feature(:erasure)`), and a key
no capability of the class's haven reads is refused when the class is first built or
found.

```ruby
field :account_id, required: true, erasure: :owner         # erasure: is read by ErasingHaven
field :selector_value, erasure: :clear
field :source_episodes, ending: :clear, default: [], erasure: :clear
field :episodes_fetched, :notes_drafted, erasure: :keep

snapshot download: AudioDownload                            # resumability: gone at the ending
```

| | Snapshot member | Field |
|---|---|---|
| Holds | What a stage needs after a process boundary | Who the run was for, what it cost, what it did |
| Lives | Exactly as long as resumability — every ending clears it | Past the ending, unless `ending: :clear` |
| Retention | The ending | Whatever the haven's retention model says, read from the field's metadata |
| Stored as | The capture ladder's output, versioned and upcast | A plain value its haven maps to storage of its own |

Fields and persisted members are declared once, on the declaring journey, and a field
takes no name the class already answers.

A durable run is held by identity. It is never rebuilt from a snapshot or held by
value as another journey's member — that would lodge it afresh and write a second
row — so a parent keeps a durable child's **id** as its member and restores the child
with `find`.

A haven is composed by decoration: a `DelegateClass(Journey::Haven)` that takes the
haven below as `haven:`, answers what it changes, and forwards the rest of the
protocol. The deployment registers the result. Podhost's retention model,
`ErasingHaven`, is how its journeys are registered:

```ruby
Journey.havens.register "Podhost::EpisodeImport",
  ErasingHaven.new(haven: ActiveRecordHaven.new(record: "Podhost::EpisodeImport::Record"))
```

It reads `erasure: :owner | :anonymize | :clear | :keep`, refuses a field without one,
requires exactly one `:owner`, and masks what it anonymizes or clears. Its `erase` —
in Podhost, the account purge that follows a lapsed subscription — asks the haven below
to `redact` an owner's runs, and the host's own check refuses a registration whose
erasure capability cannot erase.

A column a field or member declares is written only by its haven, and a column
the journey never writes (`anonymized_at`, `acknowledged_at`) is the record's own.
The ActiveRecord haven's column audit refuses a table with a column nobody claims,
a declaration with no column, a default the column disagrees with, and a column
that refuses nil behind a field that is not required.

## How it's tested

The round-trip is the spec — capture, rehydrate, keep walking:

```ruby
it "resumes after a process boundary with its members intact" do
  run.traverse(through: :transcribe)

  resumed = described_class.find(run.id)        # fresh instance, restored through its haven
  provide note_repository: repository           # re-provide the world

  resumed.traverse!

  expect(resumed).to be_succeeded
  expect(resumed).to be_past_draft_notes
end
```

`staged_at(Klass, :stage, members: {...})` manufactures mid-flight states through
the public snapshot contract without walking there — a thin wrapper over
`Waypoint#park`, defined in `lib/journeys/rspec/journey_rehydration.rb`.
Real persistence behavior — rollback, purge-cascade completeness — stays
`type: :model`, driving the journey for real.

## Pitfalls

| You wrote | Instead |
|---|---|
| An undeclared ivar a later stage depends on | `snapshot` it — it silently vanishes on restore otherwise |
| Transcript content in a columned member | `persist: false`, and a divert-back guard on the stages that need it |
| Changing a member's captured shape silently | `snapshot_version` bump + `snapshot_upcast` step |
| A custom job class for a durable journey | `.launch` — the job re-creating the run bypasses the seam |
| Clearing snapshot columns in `arrive` | The lodging does it at arrival, failure or abandonment |
| A field only one stage ever reads, left to outlive the run | `ending: :clear` — otherwise it outlives the run by accident |
| `run.reload` to see another worker's progress | `Klass.find(id)` — a durable journey has no row object to reload in place |
| Durable journey, per-request authorization | Record the authority or drop the durability ([ADR-0022](../adr/0022-durable-journeys-need-durable-authority.md)) |
