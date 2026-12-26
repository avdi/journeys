# ADR-0008 — Snapshots: state round-trips, control re-derives — and content lives in flight

**Status:** accepted

## Context

Journey stages pass work forward through instance variables — the composed-method
pattern. A `JourneyJob` resuming a persisted run in a fresh process finds every ivar
nil; without a principled capture/restore story, resumption would force every journey
to abandon implicit ivar-passing for explicit parameter threading. Separately, those
ivars can hold episode-derived content, and a host's privacy floor may forbid that
content ever resting in a store the host owns.

## Decision

**`snapshot` declares which domain ivars round-trip across a process boundary**,
alongside the four framework registers:

```ruby
snapshot :heuristic_candidates, :reconciliation   # plain data, verbatim
snapshot normalized_episodes: { persist: false }          # in flight only, never a column
snapshot retrieval: AudioRetrieval                      # rich object via Archetype.for
snapshot items: [ShowNote]                          # array-of, element-wise
snapshot subscription_event: { capture: ->(e) { e&.id },     # custom lambdas — the escape hatch
                          restore: ->(id) { id && SubscriptionEvent.find_by(id:) } }
```

`#snapshot` returns a **frozen, detached** `Journeys::Snapshot` (cursor, log, error,
failed, enacted, members, version); `Class.from_snapshot` builds a **fresh**
instance without running `initialize`. Capture and restore each run an ordered ladder
of affordances, most-specific first — class override → declared lambda →
`to_journey_snapshot`/`from_journey_snapshot` → Archetype codec
([ADR-0024](0024-archetypes.md)) → verbatim. A keyword member's non-Hash value is
sugar for `archetype:`, resolved through `Archetype.for`. A journey is itself a valid
snapshot member (its `to_journey_snapshot` wraps `#snapshot`), which is what lets a
mid-flight child cross a boundary as a declared member.

**The rule of the split:** *state round-trips, control re-derives.* The program
counter is derived from the restored log; a resumed stage re-runs from the top and
re-states its own needs, wakes, and appetites. Caches and recreatable work may be
lost; anything a later stage cannot recompute, and did not declare, is a latent bug
waiting for its first resume — declare it.

**Content lives in flight; only identifiers persist.** Members holding episode-derived
content are `persist: false`: capture omits them from every snapshot, so no store
ever writes them even where a same-named column exists. Every
register and persisted column holds names and ids, never payloads. The rule is not
"minimize what's stored" — content has no business surviving a stage boundary at all;
only what identifies it does. (This is why a restored transcription result carries its
telemetry but no response text, and why re-deriving costs one re-billed call on a
narrow window rather than verbatim bodies at rest for the life of every snagged
run.)

> **Amended 2026-10-21:** the `enacted` register also holds a `transact`'s answer
> beside its handover time: ids, counts, flags, or a small report built only of those,
> typed by `as:`, and never episode-derived. It is a recorded answer, not a payload, and
> run anonymization empties it with the rest of the register. See
> [ADR-0041](0041-enactments-are-one-way.md).

**Mid-flight state lives exactly as long as resumability**, which ends at
`finished?`, at a declared failure, or at abandonment — the store drops it at that
boundary ([ADR-0010](0010-persistence-is-an-observation.md)); no class hand-clears
its own columns in `arrive`. Telemetry columns are separate and survive. The purge
derives its reach from `journey_snapshot_members.keys & column_names` with **no**
`persist:` filter, so a later flag-first refactor can never silently narrow what a
purge reaches.

This is a rule about what a column is *for*, not about which write path filled it.
It was once phrased as a property of snapshot columns because `snapshot` was the
only declaration there was — but a field whose only reader is the stage that
consumes it is mid-flight state however it got onto the row, and left undeclared it
outlives the run by accident rather than by decision. **A field declared
`ending: :clear`** ([ADR-0034](0034-a-journey-is-durable-where-its-class-has-a-haven.md))
is such a field, and the haven empties it at the same boundary — to the field's own
default rather than to `nil`, since one of them is `NOT NULL` and a haven that
raised there would break `abandon!` for every run of that class.

```ruby
field :source_episodes, default: [], ending: :clear   # the input a resumed run re-fetches from
field :note, ending: :clear                         # the words the one sending stage consumes
```

**Amendment: a bounded third case for content in a column.** The write rule above
says content never reaches a column. `note` makes that false — it is the user's own
prose, it must survive the enqueue that separates the form from the sending stage,
and it cannot be a snapshot member: members are captured from `@note`, which a field
setter never assigns, so declaring it as one would write `"null"` into the
mail body at the first stage commit. The narrow case this admits is: **content that
cannot be re-derived, is read by exactly one stage, and is declared a field with
`ending: :clear` so its life ends with the run's.** It is not a licence to keep
content that could have been re-derived — that is still `persist: false`.

## Consequences

- Stage bodies keep reading `@retrieval` and `@completion` after a process boundary;
  resumption costs a declaration, not a rewrite.
- Cross-process resumability is bounded by what a snapshot may carry: stages
  depending on `persist: false` content must guard for restored-empty state and
  divert back to re-derive (the `EpisodeImport` resume-boundary pattern).
- An undeclared ivar a later stage depends on silently vanishes on restore — the
  known failure mode; the fix is always a `snapshot` declaration.
- Changing what a member captures requires a version bump —
  [ADR-0009](0009-snapshot-schema-versioning.md).
