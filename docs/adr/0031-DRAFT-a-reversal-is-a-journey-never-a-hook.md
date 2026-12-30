# 0031-DRAFT — A reversal is a Journey, never a hook

> **DRAFT — UNRESOLVED AND NON-NORMATIVE.**
>
> This is not an ADR and records no decision. The number 0031 is reserved only so
> discussions can refer to this draft consistently. The document captures incomplete
> design work; it does not define supported behavior, authorize implementation, or
> settle the durable-input and lifecycle questions it raises.

## Existing constraints

The draft status applies to the reversal design, not to existing privacy and data
lifecycle requirements. Those requirements retain their authority independently of
this document:

- Raw episode bodies, prompt content, paraphrases, and other user-readable
  episode-derived values are never retained as reversal state.
- Any persisted episode-derived identifier, instruction, register, member, or run is
  sensitive derived data with bounded retention and must participate in subscription
  cancellation, user-data purge, host-account purge, and anonymization.
- Purge never waits for or launches a reversal. It abandons affected runs and clears
  Podhost-owned user-derived instructions and references immediately.

## Context

A Journey may hand effects to systems that cannot join one transaction. When later
work fails, the business may sometimes need counter-effects: remove a created item,
release a reservation, or refund a charge. Saga literature usually calls these
*compensations*.

The tempting framework API is a `compensate` hook beside `enact`, run automatically
when a journey fails or is abandoned. That shape conflicts with decisions the
framework already makes:

- A reversal is itself multi-step, non-transactional work that may snag, wait, fail,
  and need idempotency. [ADR-0001](0001-a-process-is-a-journey.md) says that work is
  a Journey, not a callback.
- Failure does not imply reversal. Keeping completed effects or counteracting some
  of them is a business decision made per failure reason
  ([ADR-0003](0003-terminality-is-declared.md)).
- A listener describes an outcome; it does not decide to launch more work
  ([ADR-0011](0011-listeners-describe-never-decide.md)).
- `relay` follows a cleanly committed stage. It does not start a next leg from a
  failed run ([ADR-0016](0016-relay.md)).
- The `enacted` ledger records handover, not delivery, and holds identifiers rather
  than payloads ([ADR-0006](0006-enactments.md)). No reversal mechanism can infer
  stronger delivery guarantees from it.

The issue discussion produced two incompatible ways to supply a reversal with its
durable input:

1. **Read the forward run's `enacted` ledger.** Add an entry reader and treat each
   discriminator as the handle needed to counteract that effect.
2. **Record reversal instructions as the forward run acts.** Add a fifth register
   (proposed as `cairns`) containing an inverse enactment name and scalar arguments;
   a reversal journey retraces those instructions.

The first reuses the existing register but cannot represent a scalar the inverse
needs when that scalar is not the discriminator. The second records the forward
run's fuller knowledge, but adds a durable register and leaves important lifecycle
questions unanswered.

## Working direction

**The current direction is not to add a `compensate` hook, automatic
reverse-on-failure or reverse-on-abandonment behavior, a relay from a failed run, or
a generic reverser.**

When the business requires counter-effects, they are modeled as a separate,
ordinary Journey: a **reversal**. Its stages declare and mediate their own effects,
its own ledger records what it handed over, and an owner explicitly decides whether
and when to drive it after interpreting the original run's outcome.

*Reversal* is the project term for what Saga literature commonly calls
*compensation*, adopted 2026-09-16. The term emphasizes that the counter-effect is
a new recorded process; it does not erase or roll back the original handover.

This proposal does **not** choose how a reversal receives its durable instructions.
No framework API or persistence change should land until a production reversal
provides a concrete case and these questions are resolved:

- **Source of truth:** the forward run's ledger entries, or a distinct register written
  by the forward run?
- **Missing arguments:** if the inverse needs scalars beyond the discriminator,
  are they re-derived as needs, added as declared ledger scalars, or recorded in
  the distinct register?
- **Idempotency across reversal instances:** how does a second reversal of the same
  run avoid performing the same counter-effect again?
- **Partial reversal and unknown outcomes:** how does the same reversal recover when
  a worker dies after a counter-effect succeeds but before its boundary write? The
  design needs durable per-effect progress and world-side reconciliation through a
  stable provider idempotency key or replay key. Skipped, missing, malformed, and
  failed instructions must be recorded and counted rather than disappearing inside
  a batch that appears complete.
- **Payload checking:** if instructions are recorded during the forward run, how
  are their keywords checked against the reversal enactment at that point?
- **User scope:** where does a reversal get the `account_id` needed to resolve
  user-scoped collaborators?
- **Durability:** is the reversal a durable journey; if so, which haven owns
  its row and how is it resumed? Its lifecycle must satisfy the existing constraints
  above.
- **Launch and retry policy:** is the reversal excursed inline or launched through a
  launch strategy; which errors remain retryable, what bounded backoff applies, how
  is exhaustion counted, and which owner can observe the terminal result?
- **Lifetime:** how long do reversal instructions survive before the existing purge
  requirements clear them? A later owner-driven reversal cannot depend on
  Podhost retaining a reference derived from the forward run, or a user-linkable one, after
  purge.
- **Vocabulary and API:** if the distinct register wins, do `cairn`, `cairns`, and
  `retrace` describe the final interface without colliding with test-bench retrace?
- **Storage cost:** is duplicating one scalar instruction per effect justified for
  runs with hundreds of discriminated handovers?

### A first case, where every effect is in one database

An application built undo and redo of a user's own edits as reversals, on the released
gem and with no change to it. Every effect of the forward run and of the reversal was a
write to the database that also stores the runs, so the caller opened one transaction
around each run. For that case only, it answered:

- **Source of truth and missing arguments:** a field of the forward run, holding each
  changed record as it was before and after. The ledger was not enough: it names what
  was handed over, not the values to put back.
- **Idempotency across reversal instances:** the reversal's row references the run it
  reverses, under a unique index. The reversal sets that field in its last stage. A
  refused run is lodged before it is over, so a field given at the start would meet the
  index before a stage could refuse.
- **Unknown outcomes and partial reversal:** the transaction leaves all of it or none.
- **Records changed since:** the reversal's first stages compare each record with the
  "after" values, and `fail!` before the first effect if one differs. Payload checking was
  not addressed: nothing checks the instructions when the forward run records them.
- **Durability:** a reversal is durable, with a haven of its own. Undo and redo share
  their stages through an abstract journey that is not durable, and each declares its
  own fields. A durable parent would have made both one family, stored as one kind.
- **Reversing a reversal:** redo reverses the run of the undo. Putting the values back
  needs no rule of its own. Which undo may still be redone does: only one newer than the
  last forward change.

None of this settles the case the draft is about: effects in systems that cannot join
the transaction. The questions above stay open for it.

## Expected consequences if adopted

- A failed or abandoned journey remains over and disposable. Reversal never means
  stepping the original run again.
- The owner keeps the business decision. Neither `fail!`, `abandon!`, a listener,
  nor `JourneyJob` launches a reversal.
- An excursed reversal's failure is ordinary Journey trouble available through the
  existing excursion and outcome machinery. An independently launched reversal's
  ownership and observability remain part of the launch decision.
- Any selected mechanism must satisfy the existing privacy and lifecycle constraints
  above.
- `unique_by:` should use a stable identifier that can address the affected
  world-side thing later when one exists. This is useful independently of which
  reversal design wins, but it is advice rather than a promise that every effect is
  reversible.
- Implementation remains deferred until the first production reversal supplies a
  case against which the competing designs and unresolved lifecycle questions can
  be tested.
