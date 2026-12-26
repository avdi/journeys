# DRAFT — A held child earns a declaration, and then durability

> **DRAFT — UNRESOLVED AND NON-NORMATIVE.**
>
> This is not an ADR and records no decision. It carries no number; it gets one when a
> design is accepted from it. It extends
> [ADR-0045](0045-a-chapter-leaves-as-a-held-excursion.md), which settles how a chapter
> leaves its journey as a child held by value, with what that ADR leaves unbuilt: a
> declaration for the hold, and the two rungs above it, where the child gets an identity
> of its own and then a table of its own. The guide page is
> [chapter 13 of the advanced part, Moving the chapter](../guide/advanced/13-decomposition.md#moving-the-chapter).

## Context

ADR-0045's held child is hand-written in three places
(`EpisodeImport#read_artwork`, `ArtworkReading#summary_pass`, `FeedReconciliation#apply_results`),
each the same five lines: assign the member before the drive, skip a child that arrived,
`rethread` the inputs that aren't members, drive `on_error: :propagate`, read the
product. The declared-excursion slot ([ADR-0012](0012-excursions.md)) rejoins a snagged
child only when the call passes no arguments, and every held child takes some.

A held child is written and checked only at its parent's boundaries. A child whose
effects aren't safe there, neither idempotent where they land nor claimable against
the parent, needs to write at its own. No chapter extracted so far has needed that.

## Proposal 1: `held:` declares the hold

```ruby
snapshot artwork_reading: ArtworkReading
excursion :artwork_reading, ArtworkReading, held: true

stage def read_artwork
  reading = artwork_reading(run: self, pass_input: summary_pass_input)
  self.summary_failure_kind = reading.artwork_reading.last_summary_failure_kind
end
```

A `held:` excursion is a slot whatever its arguments:

- the first call builds the child from them and assigns it to the member of the same
  name before driving it;
- a later call, in this process or after a restore, hands the same arguments to the held
  child's `rethread` and drives it, so a snag resumes and a restored child gets back
  what its snapshot never held;
- a child that arrived is answered, not driven;
- the drive propagates, so the child's trouble is the calling stage's.

The declaration refuses a `held:` excursion with no by-value snapshot member of its name,
and a child class that doesn't answer `rethread`. `provide artwork_reading:` stands for
the whole child, as it does for any declared excursion.

**Lives in** `ExcursionDeclaration` (`excursion_declaration.rb`, a `held` attribute and
its refusals) and `Journey#journey_drive_excursion` (`journey.rb`), beside the
argument-free slot rejoin.

**Costs every journey:** nothing; it runs only behind a `held:` declaration.

## Proposal 2: rung 4, an identity of its own under the parent's roof

### Address-derived identity

A durable child driven through a held or argument-free declared excursion is identified
by `SlotKey(parent declarer, parent id, address)`. Its haven lodges it under that key,
so lodging twice lands in one place. That removes what
[ADR-0034](0034-a-journey-is-durable-where-its-class-has-a-haven.md)'s by-value refusal
guards against, for slot children only:

- the parent's member holds the key, not the child. `Durable.from_journey_snapshot`
  stops refusing a slot child, and `find`s it by key;
- opening and driving share a stage. A retry finds the same key, so ADR-0012's
  open-then-drive split isn't needed for a slot child, and
  `ReconciliationLink#ensure_feed_reconciliation_id` with `@reconciliation` could go;
- a parent written while it held the child by value **adopts** it on first restore: the
  by-value snapshot is lodged under the key, idempotently, before the parent's members
  restore.

Excursions with per-call arguments that aren't held, detachments and successions keep
assigned ids.

`SlotKey` is a framework value (`lib/journeys/slot_key.rb`), not a GlobalID: a slot child
is found through its parent's haven, never across the host boundary. It enters the
host contract only if a host registers a haven for
a slot child, which then has to take a caller-supplied key.

**The haven protocol changes** (`haven.rb`): `lodge(journey, key: nil)` and
`restore(klass, id)` accept a `SlotKey`. `MemoryHaven` keys its runs by it.
`ActiveRecordHaven` maps it to natural-key columns under a unique index. ADR-0034 gains
"and a slot child's identity is its parent's plus its address".

### The embedded haven

`Journeys::EmbeddedHaven.new(within: "Parent")` lodges a child in a slot of its parent's
storage, keyed by address, under a version of its own, so the child's writes never move
the parent's version. It asks the parent's haven for a `:slots` capability (ADR-0034's
capability lookup) and delegates the storage to it:

- `MemoryHaven` offers `:slots` as a hash beside each run;
- `ActiveRecordHaven` offers it as a JSON column on the parent's table,
  `excursion_slots`, with a version per slot and a conditional update on that version.

**Erasure and purge reach slots.** `redact` and `end_unloadable` on the parent's haven
cover the slot column, a slot child's fields declare erasure like any durable field, and
`ErasingHaven` erases a parent's slots with the parent. This rung can't ship without
that.

**Lives in** `lib/journeys/embedded_haven.rb`, the `:slots` capability in
`memory_haven.rb` and the ActiveRecord haven, and erasure coverage in the erasing haven.

## Proposal 3: rung 5, a table of its own

`Journeys::MovingHaven.new(from:, to:)` reads `to` first, falls back to `from`, and writes
only to `to`. A backfill copies slots into the child's table under the same `SlotKey`.
When no slot is left, the deployment registers `to` alone and a migration drops the
column. It's a decorator in ADR-0034's sense, and serves any haven move.

**Lives in** `lib/journeys/moving_haven.rb`.

## Order of work

1. **`held:`.** Three customers today. Needs nothing else.
2. **Address-derived identity and the haven protocol change**, with ADR-0034 amended.
   `FeedReconciliation` is the customer that would drop its open-then-drive split.
3. **The embedded haven**, memory first, then ActiveRecord with erasure coverage.
   Needs 2, and a chapter whose effects a held child can't make safe.
4. **The moving haven.** Needs 2.

## What would sink it

- **Havens can't take natural keys.** If a deployment's store (a document database, say)
  can't take a caller-supplied key, rung 4 falls back to today's id-member pattern, and
  the parent's code changes when a child turns durable.
- **`rethread` doesn't generalize.** If a held child's non-member inputs can't be named
  as keywords the parent hands back on every call, the declaration covers too few
  children to earn its place.

## Open questions

1. **Does `held:` replace the argument-free slot?** An argument-free declared excursion
   is a held one with no inputs. One rule would do if every slot child is held in a
   snapshot member.
2. **Construction and `rethread`.** Should `held:` build with `new(**args)` and rethread
   with `rethread(**args)`, or require the child's `initialize` to delegate to `rethread`,
   as `ArtworkReading`'s does, so the two can't drift?
3. **A customer for rung 4.** Is there a chapter whose effects are neither idempotent
   where they land nor claimable against the parent? Until one appears, rungs 4 and 5
   stay unbuilt.
