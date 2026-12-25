# ADR-0041 — Enactments are one-way; a result the journey reads is a need or a transact

**Status:** accepted. `transact` is built, and so is the `Journey/EnactmentAction`
cop and the `effect_wrote_state` diagnostic. Every enactment's action follows the rules below.

## Context

[ADR-0006](0006-enactments.md) drew the line between a need and an enactment by the
return value: a call whose return is used downstream is a `need`, and `enact` returns
`nil`. The return value is not the only way out of an action. An action is a method of
the journey, so it can write what it learned into an instance variable, a snapshot
member or a persisted column on the run, emit telemetry about it, loop over a set of
effects, or decide how the run ends. A survey of the fleet's 61 enactments
(2026-10-21) found 15 that kept an outcome that way and 11 that emitted.

Each of those breaks on a path ADR-0006 built. Under an isolated scout
([ADR-0030](0030-a-scout-starts-isolated.md)) the action never runs, so a reader of
what it wrote answers from `initialize`, and a spec reaches neither the result nor the
logic that reports it. Under `unique_by:` elision the action is skipped, so what it
would have written is never written, and a count kept that way under-counts after a
re-drive.

The `enacted` ledger invites the same misreading from the other side: as a record of
what the world did, when it records only what the run handed over.

## Decision

**An enactment hands something to the world and returns `nil`. Its record is "we
tried, and when".** Its action body:

- **writes no journey state**: no instance variable, no snapshot member, no persisted
  column on the run;
- **emits no telemetry**: an emit about the result belongs in the stage, which reads
  the result as a need; one about the handover is a listener on `:effect_enacted`
  ([ADR-0011](0011-listeners-describe-never-decide.md)), or nothing where
  `:effect_enacted` already says it;
- **never loops over effects**: a loop over effects lives in a stage;
- **has no `rescue`**: a failure raises out of the handover, which leaves no ledger
  entry, for the stage to rescue or `fail_on` to classify. A refusal is never recorded
  as a handover;
- **never ends its own run** with `fail!` or `abandon!`: only a stage decides how the
  run ends, and `fail!` may also come from its entry seam
  ([ADR-0003](0003-terminality-is-declared.md)). Abandoning another run is an ordinary
  handover;
- **is one statement**, ideally one call to one collaborator.

**A result the journey reads is a need or a `transact`.** A value, a report, a count,
or only "yes, it was done": if the journey reads it, it came back from the world, and
an enactment is the call nothing comes back from.

- A **need** is asked again each attempt, and the framework never records its answer
  ([ADR-0038](0038-instance-identity-and-freshness.md)). Its default may act on the
  world to get the answer, as a paid completion does, so long as asking again does no
  harm: every attempt repeats it. A completion's answer is episode-derived, and a stage
  never puts it in a member that persists ([ADR-0008](0008-snapshots.md)).
- A **`transact`** is answered once per address for the life of the run. Its address is
  the docket's `unique_by:`, as an enactment's is, and without one its name alone. The
  first ask runs the effect, and the ledger records the answer beside the handover's
  time; a retry or a resume returns the recorded answer instead of repeating the
  effect. The answer rides the ledger into the run's row, so it is small and never
  episode-derived: ids, counts, flags, or a small report built only of those. `as:` is
  required to say its type, its address carries no content either, and the events a
  `transact` fires must not carry the answer. Keeping transcript text out of the answer is the author's duty,
  checked in review, and review reads every `as:` type a `transact`
  declares. A declaration-time floor refuses a free-form `as:`, but no mechanism can
  tell an id from episode text. An answer its `as:` does not admit is the one refusal a
  ledger records: the effect already ran, so the handover is recorded with no answer
  and every later ask snags rather than repeating it. The snag cannot clear itself, so
  a journey that must not retry it forever ends the run with `fail_on`.

> **Amended 2026-12-25:** a stage may ask a `transact` its class does not declare,
> inline: `transact(:charge_card, as: Symbol, amount_cents:) {|amount_cents:| … }`.
> The ask is its own declaration. It has no docket, so it is addressed by the name
> alone; its `as:` is judged by the same floor, where the stage asks it and not when
> the class loads, and a refused type is a `StageError`. Only `as:` is read inline,
> since `to:` is a common payload keyword. A charter refuses it as it refuses any
> undeclared enactment, so review still reads every `as:` a chartered journey holds.

> **Amended 2026-10-22:** a `transact` answers with a **receipt**, and declares its
> inputs as an enactment does. This supersedes the transact bullet above on its
> vocabulary and on why a receipt is small; the persistence-boundary rules it
> states still apply. The API keeps `answer` as its term (`TransactAnswer`,
> `transact_answers`); the docs say receipt.
>
> - **A need answers with the world's state; a transact answers with a receipt**: the
>   record of an attempt — what was handed over, when, and what the store reported.
>   The world cannot re-tell a receipt (`FeedReconciliation`'s `TransitionCounts` are
>   facts about the store at the moment of the call), which is why it is recorded with
>   the handover. Receipts are small because a receipt records an attempt: ids,
>   counts, outcomes. The persistence-boundary rules apply to it as they do
>   everywhere else.
> - **The vocabulary.** On `enact` and `transact`, `given:` (or `from:`) annotates the
>   action's keyword inputs, checked at the handover before the address is taken or
>   the effect runs; `as:` (or `to:`) names a transact's receipt type and is required.
>   An `enact` has no receipt and refuses `as:` and `to:`. Each pair is one option
>   spelled two ways, refused when written both ways, and a refusal names the word
>   the author wrote, as `docket` and `options` do. Needs keep `as:`. This
>   repository writes transacts `from:`/`to:` and enacts `given:`:
>
>   ```ruby
>   docket unique_by: ->(items:) { items.map(&:id).sort.join(",") },
>          from: { items: Archetype([ShowNote]) }, to: TransitionCounts
>   transact def confirm_items!(items:) = …
>   ```
>
> - **Types resolve through `Archetype.for`** ([ADR-0024](0024-archetypes.md)): the
>   receipt type and every input annotation. The receipt types admitted today, an
>   Integer, a Symbol tag, or a small `Data` report of Integers and flags, are an
>   admission policy over the resolved archetype, not a type system of their own.
>   `transact_answers(:name)` stays the one way to read receipts back.
>
> **Future direction, not built.** A receipt could be written to an implicit snapshot
> member named after the transact, keyed by its `unique_by:` address, and resolved
> through the snapshot member ladder ([ADR-0008](0008-snapshots.md)): the archetype's
> codec, or capture and restore lambdas that persist an id and read the object again
> on replay. Receipts would then be versioned under
> [ADR-0009](0009-snapshot-schema-versioning.md)'s upcasters, and the ledger would hold
> only handovers; the receipt would move out of it. Open before that is built: the bench's `have_enacted` and `provide` would
> need reworking; a `persist: false` receipt must be refused on a transact, since a
> handover whose receipt is gone would repeat its effect silently (that is a need);
> the implicit member's name could collide with the journey's own instance
> variables; and address-keyed receipts inherit `unique_by:`'s rule that a key is a
> String, an Integer or a Symbol.

| | `need` | `enact` | `transact` |
|---|---|---|---|
| Returns | the answer | `nil` | the receipt |
| On a retry or resume | asks again | elided by the ledger, under `unique_by:` | the recorded answer |
| Recorded | nothing | "we tried, at T" | "we tried, at T, and it answered R" |
| On the bench | answered by a spec | intercepted | answered by a spec |

A `transact` is for an effect whose repetition would do harm; a need serves everything
a repeat does not hurt. Its guarantee is the ledger's: an effect that lands and then
loses its process before the boundary save is repeated when the run is reloaded, so
an effect that must never repeat also carries a key its collaborator recognizes, as
`UsageAccount`'s replay key does. **One `transact` is one round trip**, and its body
follows the action rules above: a loop inside one makes a batch one ledger entry.

**A count of handovers is assigned in the stage, from the ledger, never added to.**
`self.items_handed_over = enacted.entry_count(:store_extracted_item)` is the shape;
`+=` inside an action is not. `entry_count` counts a `unique_by:` effect's addresses;
a name-only effect is asked `enacted?`. A count of what the world answered, such as
the writes a store refused, is assigned from recorded `transact` answers, which
`transact_answers(:name)` reads back decoded.

**Anything heavier than "try, and on these errors do that" per item is an excursion**
([ADR-0012](0012-excursions.md)), `excursion def x!` included, not a need or a
`transact` that grows steps, waits or retries of its own.

**`stage enact def` declares a stage that is logically one enactment**, and slots that
stage into the itinerary. Its body is an action like any other and follows every rule
above. A stage that outgrows one handover is a `stage def` calling an `enact def`.

**The ledger names a handover.** `enacted?`, `enacted_at`, `entry_count`,
`unique_by:` elision and `guaranteed:` all answer one question: did this run hand
this over, when, and under which addresses. A transact's receipt is recorded beside
that record and reports what the store said at that call. A name, a scope, a metric
or a comment that reads the ledger says what was handed over ("sent", "handed to the
store"), never what the world did with it ("delivered", "stored"), and a ledger entry
is never evidence of subscription.

`need` and `transact` are the two words for a result the journey reads.

## Consequences

- **Enforcement.** The `Journey/EnactmentAction` cop reads an action's body (one file,
  the body only) and refuses an ivar write, an emit, a loop, a `rescue`, a `fail!` or
  `abandon!` with no receiver or on `self`, and more than one statement. Its message
  for an ivar write is "a result the journey reads is a need, or a transact if
  repeating the effect would be harmful". A block cannot say whether it projects or
  acts, so the cop counts every block given to an iterator as a loop, one over the
  action's own argument included; argument shaping belongs in the docket's
  `payload:`. A site still to reshape can be held in `.rubocop.yml`, naming the issue
  whose reshape removes it; none is held on main. A helper the body calls hides from the cop. What
  such a helper writes is the `effect_wrote_state` diagnostic's, raising under `:strict`
  and warning under `:development`: it pictures the journey's snapshot members, fields
  and instance variables before and after each action that really runs, and reports
  what the action wrote. An application with sites still to reshape holds them, per
  effect and name, by registering a subclass whose `held_writes` names them.
- **`transact` is built**, and the class-side query lists it with the
  enactments ([ADR-0026](0026-every-input-and-output-is-named.md)). A need whose
  default acts on the world is listed with the needs: the declaration says what comes
  back, not what the default does to get it.
- **Purge reaches a recorded answer with the rest of the ledger.** Anonymizing a run
  empties its `enacted` register, so a `transact` answer goes with it, and a purged run
  is over, so nothing replays it. A count that must outlive the purge is assigned to a
  column the anonymization keeps, or emitted, before then.
- **The fleet moves to the rule.** `ArchiveSweep`'s stages own their loops and
  reports, each per-run effect a one-line enactment. `FeedRebuild`'s relaunch and
  `StrandedDraftPublication`'s confirmation become `transact`s. `notes_stored` is
  assigned from the ledger and renamed as a count of handovers. `FeedReconciliation`'s
  transitions become `transact`s, and `dismiss_merged_group!` decides in its stage.
  `EpisodeImport`'s purge stop and listener surveys' sent count already conform.
- **Amended:** [ADR-0003](0003-terminality-is-declared.md) (the entry seam may say
  `fail!`), [ADR-0005](0005-needs-substitute-collaborators-never-authority.md) (a seam
  is not a trust boundary; a duty's scope may be a need),
  [ADR-0006](0006-enactments.md) (the bright line and the ledger),
  [ADR-0026](0026-every-input-and-output-is-named.md) (where a `transact` is listed),
  [ADR-0037](0037-needs-are-facts-companions-are-how-they-are-answered.md) (what "only
  fetches" excludes), [ADR-0038](0038-instance-identity-and-freshness.md) (the
  once-per-lifetime ledger) and
  [ADR-0039](0039-a-gate-applied-to-every-access-sits-in-front-of-the-resource.md)
  (why the check sits at the resource).
