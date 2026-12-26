# ADR-0023 — The framework/host boundary: Journey owns its own tree

**Status:** accepted

## Context

Journey ships as the `journeys` gem (with `Archetype` and the disposability module as
siblings), and a host application supplies persistence and defaults around it. Without a
stated line, every question about what belongs to the framework and what belongs to the
application could stay unanswered, because nothing made anyone answer it.

## Decision

**A filesystem boundary as a forcing function**: the framework lives in
`lib/journeys/`, so every reach across the line shows up as a reach.

What the line means in practice:

- **The core is pure Ruby.** Plain `Journey` runs with no Rails, no database, no
  facade. The framework defines the store *protocol*; `ActiveModelJourney`,
  `ActiveRecordHaven`, and `JourneyJob` are the host's concretization, on
  the app side ([ADR-0033](0033-a-durable-journey-is-persisted-by-a-mapping-to-its-row-or-record.md)).
- **The ambient-default surface is Journey-owned.** The outfit seed replaced the
  facade's per-seam ambient reaches ([ADR-0013](0013-outfits-are-derived-never-manufactured.md));
  the host application's job is providing strategies at entry points, plus three boot calls:
  one kitting the seed with its telemetry listener, one naming where a quarantined
  listener's failure goes, and one pointing `Journeys.clock` at `Time.current` so
  the host's configured time zone governs every stamp a journey produces.
- **No framework component hard-codes the facade.** The telemetry listener takes an
  injected adapter; framework code hand-rolls its own camelization rather than
  buying ActiveSupport for one word; every timestamp is read through
  `Journeys.clock`, which defaults to Ruby's own `Time.now` rather than Rails'
  `Time.current`.

  > **Amended 2026-10-20:** `Journeys.clock` is the framework's own stamps (`enacted_at`, `ended_at`). An application's need defaults read `Time.current`; the host application points `Journeys.clock` at `Time.current`, so the two agree in production. See [ADR-0040](0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md).

  > **Amended 2026-10-21:** the framework's own stamps (`enacted_at`, `ended_at`) read `Journeys.now` (the ActiveRecord haven's; the memory haven's follow the concierge); `wake_at` is judged by the concierge's `now`. `Journeys.clocked` binds a clock for a block, fiber-locally, over the process-wide `Journeys.clock`. See [ADR-0040](0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md) §5.
- **Journey → Archetype is a real inter-gem edge**, kept soft
  ([ADR-0024](0024-archetypes.md)); the remaining named host dependencies
  (telemetry mixin, default launch strategy, the funnel a quarantined listener's
  failure goes down) are known, listed, and shaped for the same injected-adapter
  answer when a host demands it. Each is a framework-owned default a host
  assigns over at boot — `QuarantinedListener.report` says its own trouble on
  stderr until the host application hands it `QuarantineReport`
  ([ADR-0011](0011-listeners-describe-never-decide.md)).
- Project-local enforcement (the lifecycle-super cop, the journeys review guidance)
  travels with the framework.

## Consequences

- "Is this framework or app?" is answered by which tree the file lives in, and a new
  coupling is visible in the diff that introduces it.
- Hosts other than Podhost are a require away: adopting the gem is a
  namespace-and-gemspec exercise, not an untangling.
