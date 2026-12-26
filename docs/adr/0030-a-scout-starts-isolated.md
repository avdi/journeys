# ADR-0030 — A scout starts isolated; integration is asked for, never inferred

**Status:** accepted; amended 2026-10
(a branch names its parent; checkpoint names are per travelog)

## Context

[ADR-0028](0028-a-starting-state-is-earned-by-walking.md) named the bench's two walk
states `open` and `shut`, and drew the line between them at whether a stage boundary
had been crossed shut: `Retrace` replayed a travelog toward its target with the walk
open the entire way, then shut it once the target was reached. `open?` gated the
provisioner's `:default` rung; `shut?` gated which enactments the enactor let run.

Two problems surfaced once the suite was large enough to show them:

- **The names carried no meaning.** "Open" and "shut" say nothing about what a reader
  should expect a stage to do — a developer meeting `walk.open?` for the first time
  has to go read the provisioner and the enactor to find out it means "real
  collaborators answer here." The guide's own promise, restated in its README, is that
  journey specs are "straight-line, deterministic, fully isolated, and fast" — a word
  the mode itself never used.
- **The default ran backwards from that promise.** `TestBench#retrace`'s replay ran
  open regardless of whether a target was given, so the ordinary case — `retrace(to:
  :download)`, reaching a checkpoint to stand on before the actual thing under test —
  silently ran every need's real default and every enactment on every stage crossed on
  the way there. [ADR-0028](0028-a-starting-state-is-earned-by-walking.md) itself
  states passthrough's purpose as opening "exactly one seam at a time... which is what
  keeps a passthrough example from becoming an unintentional integration test of
  everything else on the stage" — but during replay, the walk was wide open on every
  seam, on every stage run, whether or not anything asked for it. The single documented
  exception — a bare `retrace` with no target, deliberately proving the whole pipeline
  stands up end to end — had become indistinguishable, at the code level, from every
  ordinary targeted retrace reaching for a starting state.

An hour tracing this against a real spec confirmed it concretely: `retrace(:default, to:
:charge)` ran a real payment call on the way to `:charge`, with nothing in the spec
asking for that to happen.

## Decision

**A scout starts isolated. Nothing runs against a real collaborator unless something
in the spec says so, in a name a reader can see.** The class itself is renamed from
`Walk` to `Scout` in the same stroke: a scout is sent out isolated by default and asked,
by name, to bring back real contact — the noun the isolation guarantee wants, where
"walk" named only the traversal. The verb stays: a scout still walks a travelog to a
checkpoint.

- **The mode is a boolean, named for the guarantee it makes, not the mechanism behind
  it:** `Scout#isolated?` / `Scout#integrated?` (the latter simply `!isolated?`).
  `isolate!` and `integrate!` are both live, callable at any point in a scout's life —
  a genuine toggle, not the one-way ratchet `shut!` used to be. Nothing about a
  travelog or a `continue` requires the mode to move in one direction only.
- **Every scout starts isolated**, full stop. There is no heuristic — not the presence
  of a `to:`, not whether the travelog is `:default` — that flips a scout to
  integrated on its own. Integration is always a name written down: `scout.integrate!`,
  or `retrace`'s own `integrated:` keyword.
- **`retrace(integrated: true)`** governs the replay only — whether the journey's
  needs and enactments run for real on the way to wherever `to:` (or the travelog's own
  end) stops it. `retrace` always hands back an isolated scout once it returns,
  regardless of the replay's own posture. Continuing integrated past that point is its
  own, separate statement:

  ```ruby
  scout = retrace(to: :charge)
  scout.integrate!
  scout.continue        # this stage runs for real — visible at the call site
  ```

- **No third mode.** `passthrough` already opens exactly one named seam — need or
  enactment — independent of the scout's own state
  (`Scout#passthrough` forwards the same names into both the provisioner and the
  enactor; `Enactor#passes_through?` checks the named set regardless of `@scout.mode`).
  Anything short of "everything unnamed runs for real" is what `passthrough:` is for;
  the scout itself only ever needs to answer one question.

  > **Amended 2026-10-22:** process time is not a scout mode either. A
  > `type: :journey` example never moves it, whatever its scouts' mode; a
  > `type: :model` example's only clock is the process's
  > ([ADR-0040](0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md) §5, §6).
- **Checkpoint and stage resolution is scoped to one travelog — the one in play, never
  searched for across travelogs.** `retrace`'s `travelog:` keyword names it,
  defaulting to `:default`; `to:` is resolved only against checkpoints that travelog
  lays down. A checkpoint belonging to a different travelog is invisible to a bare
  `to:` — reaching it requires naming its travelog explicitly through `travelog:`.
  A branch names its parent travelog (`from:`), so no lookup answers across
  travelogs, and checkpoint names are scoped to the travelog that lays them down.
- **The positional `target` argument retires.** `retrace(:a_merge, to: :ready_to_apply)`
  becomes `retrace(travelog: :a_merge, to: :ready_to_apply)`; a bare `retrace(:name)`
  becomes `retrace(travelog: :name)` when `:name` is a declared travelog, or
  `retrace(to: :name)` when it is a checkpoint the `:default` travelog itself lays
  down, or a stage — a checkpoint another travelog lays down needs that travelog named
  too: `retrace(travelog: :owner, to: :name)`. Landed the same day as the rest of this
  decision, across all 533 call sites the suite had; see the
  [roadmap](../roadmap.md#landed) for the mechanics.

## Consequences

- Everything [ADR-0028](0028-a-starting-state-is-earned-by-walking.md) decided about
  the provisioner's ladder order, `passthrough`'s single-seam meaning, and "a trial is
  recorded only once the scout is [isolated]" stands unchanged — only the names, the
  default, and the checkpoint-lookup scope move. Where this ADR and 0028's prose on
  walk state disagree, this one governs.
- A retrace reaching a checkpoint is now exactly as isolated as continuing past it —
  the passthrough promise 0028 states in prose finally holds during replay, not just
  after arrival.
- Reversing the default is a real behavior change, not a rename: any existing retrace
  that quietly depended on a real default or a real enactment firing during replay
  will now diverge or raise. Migrating the call sites this decision touches requires
  running the full suite with the new default first and reading every failure, rather
  than assuming the fix is always "add `integrated: true`" — a failure may instead be
  showing a need that was never actually provided anywhere, or an enactment nothing
  ever intended to run for real.
- `Walk` is gone from the codebase; every reference — the class, its specs, the guide,
  the glossary — now reads `Scout`. "Walk"/"walking" survive as the verb for the act of
  stepping a travelog through its paces, which [questions.md](../questions.md) settled
  separately: the noun changed, the verb didn't.
