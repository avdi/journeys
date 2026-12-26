# ADR-0011 — Listeners describe; they never decide

**Status:** accepted — the policy first decided here, that a raising listener stops the
run and quarantine is a production opt-out, was replaced in 2026-09 by isolating every
observer and giving the persistence listener a slot of its own; the events, the additive
scopes, the live-payload rule, and the reporting discipline stand as decided here.

## Context

The machinery once reached observers through three ad-hoc surfaces: a blank
after-stage hook (overridden for persistence), a per-journey observer list (ridden by
the verification instrument), and inline `emit("journey.*")` telemetry calls
hard-coded into the stepping path. Each consumer bolted observation on differently,
and one bug class kept recurring: a listener that raised from inside a stage was
written into `#error` as though the business had snagged — a retry then re-ran the
stage, listener bug and all.

## Decision

**Observation is one orthogonal layer.** A listener is any callable —
`listener.call(event, journey, **payload)` — notified at boundaries and
resolution/enactment moments, never arbitrary mid-stage points. Events:
`stage_started`, `stage_committed`, `stage_snagged`, `stage_waiting`,
`journey_failed`, `journey_abandoned`, `journey_finished`, `need_resolved`,
`effect_enacted` (the effect name, plus the live payload, which nothing emits: a
consumer that wants enactments counted emits the effect name and the identifier the
payload was keyed on, never a payload value),
`effect_elided`, `excursion_started`/`excursion_ended`, and the mail events.

- **The registers are the journey's own first-person account**; `journey_do_stage`
  is their only writer. A listener reads that account and never writes it. A
  listener's return value is discarded.
- **A payload is the live handover, never a copy.** `effect_enacted` hands over the
  very args and kwargs the enactor received, and `excursion_started` a class-form
  child's construction arguments; the copy is the test harness's manifest entry
  ([ADR-0006](0006-enactments.md)). A listener reads a payload during the event and
  keeps names out of it: it mutates nothing, and it neither retains, logs, nor forwards
  a payload, which carries what a stage handed the world — an episode body, a raw audio file, an
  item derived from one. That is the rule the quarantine report already follows in
  naming rather than handing over, and copying at the handover instead would cost every
  production handover for values no mapped telemetry emits.
- **Three additive scopes** — the outfit's shared list, the journey's own, and a
  drive's `listeners:` — all fire together, read live on every notification.
  Attaching one never silences another.
- **Every observer is isolated, and its defect costs a counted incident and nothing
  else.** An audience notifies each observer through a `QuarantinedListener`, so one
  that breaks reaches neither the run nor the observers behind it: the failure is
  counted as a `journey.listener_quarantined` warning and handed to the standard error
  funnel. Order therefore decides nothing about who hears about a defect, which is the
  point — the order is the ambient set's, and an ambient listener is the one a journey
  never chose. What the quarantine deliberately does not answer for still stops the
  notification where it is raised: an interruption, and a diagnostic's own
  `StageError`. `within:` is the half isolation cannot answer for itself, a wall-clock
  cap for a listener that hangs rather than raises, and a host names it where it
  wraps.
- **The scribe is the one listener whose failure is the run's, and it goes first.**
  Persistence is an observation ([ADR-0010](0010-persistence-is-an-observation.md)),
  and the listener that writes a run down is handed to its audience as the scribe
  rather than added to a listener scope. It is notified ahead of every observer, so a
  boundary is durable before anyone is told about it; its `StoreError` passes through
  unwrapped, so a store failure is never relabeled a listener bug; and anything else
  it raises is a `ListenerError` (a `StageError`), which can never fold into a snag —
  "the listener broke" and "the business snagged" are different incidents. A journey
  nobody writes down has a scribe that does nothing.
  A refused write therefore ends the notification, and no observer is told a stage
  committed that the row denies — which is the same lie in the other direction. The
  store failure is counted where a store failure is answered: `JourneyJob`'s retry
  path, as `journey.retries_exhausted` once the retries run out.
- **What a quarantine may swallow is one list**, `Journeys::Quarantinable`, asked by
  both halves of it — the wrapper and the report. The question it settles is *was this
  process asked to stop*: a signal, a `SystemExit`, a worker's shutdown where its
  adapter raises one, and the timeout a host raises out of `Exception` directly
  (`Rack::Timeout::RequestTimeoutException`) all get past, because a quarantine that
  swallowed one would keep work alive that was asked to stop. Everything a listener can
  break on by itself is inside: a `StandardError`, a `ScriptError`, and the
  `SystemStackError` of a listener that re-enters itself. The `StageError` family is
  outside for the interruption's reason rather than the defect's: misuse of the
  machinery stops the program, and a diagnostic told to raise is a listener working, so
  a strict posture's `Complaint` and the test step cap still stop a run.
What a quarantine reports *around* the failure is names, never objects: `journey:`
is the journey's own `journey_reference` — carrying the same join key its telemetry
events do, so an incident and that run's event trail can be joined — and
`listener:` its `Journeys.listener_reference`, because a run in flight holds episode in
plain ivars and a listener may hold a store that holds the run. The payload never
goes. The exception itself does go, because a tracker without one has no backtrace
and no grouping — and its message is prose this framework did not write, from code that
was just handed a live payload, so the funnel is a leak surface a host owns
scrubbing on. Isolation makes that per event rather than once per run, which is the
cost a host is choosing when it installs a reporter.
The report is attempted twice and then given up on, since a raise
  while reporting would be the interruption the quarantine exists to prevent.
- **`TelemetryListener` is the standard listener**, installed ambiently at boot; it
  maps outcome events onto an injected telemetry adapter (never reaching for the
  facade itself) and is configured by elision — `muted_stages:`, `redacted_keys:`
  (default `[:error]`, since a plain error value may carry episode content;
  `exception:` is never elided, and says only its class name unless the
  journey's class opts out with `error_message_as_trouble_reference? = false`,
  since exception text can quote episode content), `level_threshold:`.
  Journeys never emit the machinery's lifecycle telemetry inline; they emit
  only their own domain events.
- **Diagnostics are listeners, not machinery conditionals** — a warning is an
  observation with an opinion. Diagnostics warn, never raise; a strict bundle may
  raise in test, where a raise is the point (the test step cap —
  [ADR-0019](0019-mail.md) — is this rule in action). In production they are
  tallied, so a repeat costs the log a count rather than a line
  ([ADR-0043](0043-production-diagnostics-are-tallied-not-silent.md)). Those raises are
  `StageError`s, so the quarantine lets them past; what isolation answers for is a
  listener's *defect*, and the harness's own instruments — the bench's journal and
  scout — are isolated like anyone else's. A harness whose instruments are exempt
  from the machinery it is evidence about is evidence about the harness, so a
  defect in one is chased through the report rather than a raise at the site.
- Crosscutting behavior that **changes flow** is never a listener; that is a guide
  ([ADR-0015](0015-guides.md)).

## Consequences

- Persistence ([ADR-0010](0010-persistence-is-an-observation.md)), telemetry,
  verification, and future span/OTel consumers all plug into one seam.
- A walk is readable off `stage_committed`/`stage_snagged` — subscribe to the pair
  and you see every stage attempted, in order.
- Hosts choose their diagnostic posture by attaching listeners, without forking the
  machinery.
- Durability does not queue behind observation. The write for a committed stage is
  taken before any observer hears about the boundary, so a stage whose side effects
  have already landed — a transcription call billed, a charge recorded — cannot end up on a
  row that denies it, and no resume re-enters it because a watcher broke.
- A host attaching a listener that breaks changes what the run reports and never what
  the run costs, so nobody has to audit an observer for whether its defects are safe.
  An observer that *interrupts* — a signal, a shutdown, a diagnostic raising on
  purpose — still stops the notification it was raised in, which is what those
  exceptions are for.
