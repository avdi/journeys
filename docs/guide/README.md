# Journeys — The Guide

Every feature of the framework, in reading order, each with working examples and the
way it is tested. The [README](../README.md) motivates the whole thing;
the [ADRs](../adr/README.md) hold the decisions each chapter leans on; the
[glossary](../glossary.md) defines the vocabulary; and
[Is it a floor polish, or a dessert topping?](../patterns.md) places the whole thing against
the patterns you already know — coroutine, actor, saga, state machine — and says where each
resemblance stops.

When a term in this vocabulary is renamed, the chapter that teaches the new term
records the one it replaced and when — the chapters otherwise describe the design as
it stands, so a superseded name is the deliberate exception.

A recurring theme in the testing sections: journey specs are **straight-line,
deterministic, fully isolated, and fast** — no mocks, no spies, and usually no
stubs. Inputs are `provide`d, effects are read off a manifest, time moves only when
the spec says so. If a spec for a journey needs a mock, a seam is missing.

## Reading order

1. [Journeys and stages](01-journeys-and-stages.md) — declaring a process, and the
   module an application's journeys include; when to reach for a journey at all,
   including when no user is watching
2. [Driving and predicates](02-driving-and-predicates.md) — traverse, continue,
   targets, and asking where a run is
3. [Outcomes](03-outcomes.md) — snags, failures, `fail_on`, `abandon!`
4. [Needs](04-needs.md) — every world input through one seam
5. [Enactments](05-enactments.md) — every outbound effect declared, mediated,
   recorded
6. [Excursions](06-excursions.md) — driving sub-journeys
7. [Condition handling](07-condition-handling.md) — what a child's trouble means to
   its owner
8. [Guides](08-guides.md) — retries and other flow-changing middleware
9. [Detachments](09-detachments.md) — N children in flight, all awaited
10. [Succession](10-succession.md) — `relay`: handing work on
11. [Outfits](11-outfits.md) — the execution bundle, and the fiber outfit
12. [Mail](12-mail.md) — journeys talking to each other
13. [Waiting](13-waiting.md) — waits, wakes, and the concierge
14. [Snapshots and persistence](14-snapshots-and-persistence.md) — surviving process
    boundaries
15. [Listeners and telemetry](15-listeners-and-telemetry.md) — observation
16. [Testing](16-testing.md) — the `type: :journey` harness in full
17. [Guardrails](17-guardrails.md) — short stories: a journey that looks fine,
    the spec that catches its mistake, and the fix
18. [But what do I do with all these service objects?](18-where-behaviour-goes.md) —
    a short course in object design, with journeys as one tool among several: values,
    functions, policies and processes, worked through real examples
19. [Extracting an excursion](19-extracting-an-excursion.md) — moving a chapter out of
    a long journey into a child its parent holds, worked through `EpisodeImport`'s
    cover-artwork chapter

## Where the real examples live

The worked example set is the podcast host's: `EpisodeImport` (the flagship: needs,
enactments, excursions, resume boundaries, a chartered journey), `AccountPurge`
(chartered obligations), `SubscriptionCancellation` and `CancellationCascade` (a
synchronous cancellation handing on a durable abandon-then-purge cascade),
`FeedReconciliation`, `ListenerSurveyJourney` (durable authority),
`lib/journeys/retries_guide.rb` (a guide written as a journey), and
`Transcription::BenchmarkRun` (an in-memory journey: an evaluation over a reference
set, with no account and no row). The framework's specs pin every behavior described
here.
