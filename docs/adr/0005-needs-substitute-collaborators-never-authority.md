# ADR-0005 — Needs: every world input crosses a seam — and seams substitute collaborators, never authority

**Status:** accepted

## Context

This is the input half of
[ADR-0026](0026-every-input-and-output-is-named.md); enactments
([ADR-0006](0006-enactments.md)) are the output half.

The testing north star is a journey testable with **no mocks, no stubs of
class/module methods, no fiber-local overrides**: line up inputs, step it, read
state. That requires every input from the world — a DB find, a transcription completion, a
feature-flag read, `Time.current` — to arrive through one substitutable channel. The
prior idiom (an `attr_writer` + resolving-`initialize` + `||=` reader per
collaborator) was hand-rolled, unenumerable, and broke on `find`-resumed runs whose
`initialize` never ran.

Substitutability cuts both ways. An audit round found the same defect four times in
different clothes: an *obligation* placed above a surface built for *substitution*.
A cancellation resolved through the provisioner reported success while writing no
CANCELLED row; a subscription check reachable through synthesized excursion names could be
swapped out wholesale; a purge's target set resolved as a need let a provided `[]`
silently narrow a delete.

## Decision

**A `need` is a value the journey reads from the world, routed through the
provisioner.** Two forms, one seam:

- **Class macro** for whole-journey collaborators —
  `need(:note_repository) { Podhost.note_repository(account_id:) }` registers
  the need and defines a private reader that asks it on every call. A need is read
  when a stage first asks it; nothing resolves it ahead of that stage, and nothing
  holds the answer unless the journey says where.
- **Inline** for a one-stage world read —
  `@candidates = need(:candidates) { note_repository.including_drafts }`. An
  `@`-prefixed name (`need(:@eml) { … }`) assigns the ivar while keying the need on
  the bare name.

> **Amended 2026-10-23:** a whole-journey collaborator is a companion, not a need:
> `companion(:note_repository) { … }` defines the private reader, resolves through
> the outfit's companion registry on first use, and is never snapshotted. The class macro `need` names a fact the journey reads from the world
> ([ADR-0037](0037-needs-are-facts-companions-are-how-they-are-answered.md)).

**The block is the production default**, not a fallback for a broken provisioner.
Resolution ladder: provisioner's answer → inline block → registered macro block →
the raw `name!` method ([ADR-0007](0007-the-mediation-convention.md)) → raise
`Journeys::UnmetNeed` (a `StageError`: a missed input seam is a logic error the
snag path never swallows). A **provisioner is anything answering `[](name)`** — a
plain Hash qualifies — and **`nil` from a provisioner means unprovided**: a Hash
answers `nil` for every key it was never given, and treating that as a provision
would silently swallow a default, including one that writes a durable record. A need
whose value may legitimately be nil says so in its own block. `as:` tags a need with
an Archetype ([ADR-0024](0024-archetypes.md)) for metadata; resolution does not
validate against it. `charter :needs` holds a journey to its declared key set, for journeys that want it.

> **Amended 2026-10-19:** a need address is asked once per stage attempt; a second ask in the same attempt is the `need_reasked` diagnostic ([ADR-0038](0038-instance-identity-and-freshness.md)). A read stays live across attempts, because a retry or a resume is a new attempt, and a value that must be live on every read is a fresh need.

**Seams substitute collaborators, never authority.** Subscription, entitlement, identity —
anything that must hold *no matter who is driving* — never rests on a need, a
synthesized excursion name, or any other provisioner-addressable path. Only the fact
of subscription crosses one, and the duty of refusing never rests on it. Enforcement lives
**below the seam** ([ADR-0039](0039-a-gate-applied-to-every-access-sits-in-front-of-the-resource.md)):
`AccountServicesFactory` wraps every transcriber and the note repository in a subscription
check made at use (`complete`, `store`, `confirm`, `mark_updated`), so a collaborator
held since before a cancellation still refuses after. A journey reads subscription as a
fact, `need(:subscription_live)`, for an early exit and honest telemetry. Likewise a
purge's scope is an obligation: its id queries live inside the enact's own action,
never behind a need.

> **Amended 2026-10-21:** a seam is a substitution point for specs and configuration,
> not a trust boundary: production drives with the `NullProvisioner`, so a need's
> default is its production answer. Authority still never rests on a seam, for a
> different reason: a refusal is enforced where every access passes
> ([ADR-0039](0039-a-gate-applied-to-every-access-sits-in-front-of-the-resource.md))
> because callers multiply and a collaborator held since before a cancellation goes
> stale, and it must hold for every one of them. Subscription, entitlement and identity are
> unchanged. A duty's scope (a purge's, a retention sweep's) may be an ordinary need.
> Its default always has a seam test, a `type: :model` example running it against
> real rows, and separately the strict sweep reports a need no example passed through. This
> withdraws the sentence above that puts a purge's scope inside the enact's action and
> never behind a need. A purge's manifest stays closed (`charter :enactments`). See
> [ADR-0041](0041-enactments-are-one-way.md).

> **Amended 2026-10-24:** a need being provisionable is not a security concern, so no
> journey read has to be unprovisionable; subscription gating lives in a decorator of the
> companion, and every world read a journey makes is a need
> ([ADR-0044](0044-a-companion-is-how-a-fact-is-answered-never-a-way-to-read-the-world-unseen.md)).

## Consequences

- `type: :journey` specs `provide` instead of mocking, and default to raising on any
  unprovided need — a missed seam fails loudly instead of quietly reaching the world
  (see the [testing guide](../guide/from-scratch/03-needs-companions-and-the-bench.md)).
- Reaching `Podhost.foo(...)`, `Time.current`, or a flag read directly from a
  stage body is a smell; route it through `need`.
- A provisioner cannot deliberately provide `nil` — the accepted trade for
  fail-closed defaults. Callers wanting "nothing" provide a sentinel or null object.
- Every journey with a subscription check keeps a `type: :model` spec driving the real
  subscription check its effects cross: the adapter's `complete`, or the repository's
  `store`/`confirm`. The provisioner seam is how the journey specs run at all, so the
  check must be proven below it.
