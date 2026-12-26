# ADR-0028 — A starting state is earned by walking; every seam has one bench

**Status:** accepted — its walk-state names, default, and checkpoint-lookup scope are
revised by [ADR-0030](0030-a-scout-starts-isolated.md), including which retraces record
trials (see the note under Decision); amended 2026-10
(a travelog body runs only when
retraced) and on 2026-10-20 by [ADR-0040](0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md) (the archetype rung declines a `Time`); the ladder order, passthrough's single-seam meaning, and trial recording
(renamed by ADR-0030) stand as decided here.

## Context

A journey's seams — needs, enactments, excursions — resolve across stages, not in one
call, so testing one demands either driving the whole process by hand for every scenario
(slow, and every spec re-derives its own path to the stage it actually cares about) or
each spec inventing its own ad-hoc fixture assembly to fake a starting state (fast, but
answerable to nothing: a hand-assembled starting state can silently drift from anything a
real walk would actually produce, and nothing catches it drifting).

A second gap ran alongside the first: proving a production default actually runs — the
real registry-backed collaborator, the real enactment, the real excursion — needed a
different test shape than proving a journey's own logic (mock everything, assert on the
call), and the two shapes lived in separate files (`type: :journey` for logic, `type:
:model` carve-outs for defaults) with no single place that could say, for the whole atlas
of journey classes, which stage of which class had never been proven either way.

An earlier design (`2026-09-09-shakedowns-design.md`) answered the second gap — a stage
is the unit of verification, a default is exercised once, in the stage that resolves it —
but built it on hand-declared **waypoints**: literal starting states, one per spec,
disconnected from any real walk. This ADR replaces that with the mechanism actually
built: a starting state is not declared, it is walked to.

## Decision

**A starting state is earned by walking; every seam has one bench.**

- **`Journeys::TestBench`** is the one test outfit a journey class's stories are told
  against: a provisioner ladder, an intercepting enactor, a fresh courier, a virtual
  clock, and a journal — derived from the ambient outfit, never built from nothing
  ([ADR-0013](0013-outfits-are-derived-never-manufactured.md)). Usable from a REPL, a
  rake task, or any test framework; no RSpec, no Rails constant named at load time
  ([ADR-0023](0023-the-framework-host-boundary.md)).
- **The ladder** answers a need in order, each rung the last resort of the one before
  it: passthrough (an opened seam's own production default, credited by the sweep),
  provided (an example's or a travelog's own `provide`), registry (a group-level `provide`,
  falling through to the file's and spec support's own standing layers), default (the class's own block,
  requiring the walk still open), archetype (a slot-appropriate stand-in built from the
  need's declared shape), stand-in (a recording null that journals what it was asked). A
  provision answers regardless of the walk's mode; only the real default is gated on it
  still being open.

  > **Amended 2026-10-20:** the archetype rung declines a need declared `as: Time` (or a
  > subclass of `Time`), because that archetype's example is the process's own clock,
  > which an isolated spec never reads ([ADR-0040](0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md)). The need falls to the stand-in, whose
  > crossing records the declined archetype so its finding says how to state the need.
- **A travelog** is a named story of one walk of a journey class — what it provides,
  where it traverses, the checkpoints it lays down — declared once and replayed by every
  example that needs that same starting state, rather than reassembled by hand each
  time. A travelog may branch from another at a stage or a checkpoint. **Retrace**
  replays a travelog to a named stage or checkpoint and hands back the walk standing
  there, shutting it there so the target stage itself runs under interception; the
  mechanism this ADR is named for.
- **A trial is recorded only once the walk is shut.** A bare retrace with no target runs
  the walk wide open all the way to `:arrive`, proving the whole pipeline stands up
  end to end, but records zero trials for any stage — replay steps are the road a walk
  travels, not the rehearsal a trial is standing in for. This is what makes the sweep's
  accounting trustworthy rather than merely optimistic: an example that never actually
  shut the walk at the stage it claims to prove earns no credit for it, loudly.

  > **Amended 2026-10-17:** since [ADR-0030](0030-a-scout-starts-isolated.md) a scout
  > starts isolated, so a retrace's replay is isolated too and records a trial for every
  > stage it concludes. A bare retrace walks the whole travelog isolated and records a
  > trial per stage; only the replay of a `retrace(integrated: true)` and a bare `traverse!`
  > with no scout record none. Where this bullet and the consequence below say a bare
  > retrace records zero trials, ADR-0030 governs.

- **Passthrough** opens exactly one seam at a time so its production default runs for
  real — the registry-backed collaborator, the real enactment, the real excursion —
  credited by the sweep as a passed-through edge; every other seam on that trial stays
  intercepted, which is what keeps a passthrough example from becoming an unintentional
  integration test of everything else on the stage.
- **The sweep** accounts for the whole atlas: every stage with no shut trial, every
  need/enactment/excursion never passed through, every journey with no full walk to
  `:finished`. It runs in report mode by default; `JOURNEY_SWEEP=strict` (opt-in, never
  the default) turns any finding into a failure.
- **A travelog body runs only when a retrace walks it**
  (amended 2026-10), inside
  the example retracing it, so it may read that example's `let`s and helpers directly;
  `start { … }` is how a body builds its own subject. A branch names its parent and its
  branch point (`from:`, `at:`), and `retrace(to:)` finds a checkpoint by walking the
  travelog in play.
- **The standing outfit** is the kit a bare journey — one no walk of an example ever
  retraces — wears: provisions that raise on anything left unprovided, an enactor that
  intercepts every handover, the bench's clock. It is the same bench a walk derives from,
  not a separate mechanism, so a provision written before any retrace answers a bare
  traversal exactly as it answers a walk's own ladder.

## Consequences

- One shape covers a journey's own logic (mock every seam, assert on the call) and a
  production default (open exactly one seam, prove it runs) — the `type: :journey` /
  `type: :model` split, whose only purpose was reaching a default by hand, is gone.
- The atlas is exhaustively accountable: the sweep states, for any journey class,
  exactly which stage or seam has never been proven either way — a claim no ad-hoc
  fixture-per-spec harness could make, because nothing recorded what a spec actually
  exercised versus what it merely assumed.
- A journey's own spec reads as a story — provide, traverse, checkpoint — rather than a
  fixture assembly, which is what makes retracing to any checkpoint cheap enough that
  stage-by-stage coverage is the path of least resistance rather than a chore bolted on
  after the fact.
- The "trial only recorded once shut" rule is not a decoration: it caught two real bugs
  during the rollout itself (`CriteriaDrafting`, `ListenerSurveyJourney`), both a
  wide-open `retrace(:default)` with no `to:` recording zero trials while an agent's own
  report claimed the stage was covered. The sweep's refusal to credit an open trial is
  exactly what turned a silent gap into a loud, catchable one.
- A starting state that drifts from what a real walk produces cannot happen by
  construction: there is no hand-assembled waypoint to drift, only a checkpoint a real
  walk actually reached.
