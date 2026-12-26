# ADR-0043 — Production diagnostics are tallied, not silent

**Status:** accepted. `Diagnostics::Finding`, the `:tally` mode and the `:guarded`
posture are built. Choosing to wear `:guarded` in production is each host's decision.
Podhost hosts choose it with `Podhost.journey_diagnostics`, and the host application
counts each reported finding as `journey.diagnostic_found`, by its fingerprint and count.

## Context

[ADR-0011](0011-listeners-describe-never-decide.md) makes a diagnostic a listener with
an opinion. It warns and never raises; a strict bundle raises in test. Until now
production wore nothing, for two reasons. A diagnostic costs an event handler on every
resolution and every handover. And a warning fires once per occurrence, so a defect on
a hot path says the same line as often as the path runs.

The second reason is the one that keeps the first cost from being worth paying. A
stage that asks one need twice inside a 100-item loop is a real defect, and a cheap one
to fix once someone is told about it. Under `:warn` it prints one line for every run
that reaches it. At ten thousand runs a day that line buries everything else in the
log, and the reporter that receives it may bill for each one. Saying nothing hides a
defect production has found. Saying everything means nobody reads any of it.

## Decision

**A production posture tallies each diagnostic finding by its fingerprint. It reports
the first occurrence in full, and then a count at every tenfold repeat.**

- **A diagnostic finds a `Finding`, not a sentence.** It has four names and a message:
  `diagnostic` (the name it is registered under), `journey` (the class label), `stage`
  (where the cursor stood), `subject` (the need or effect it is about), and the
  `message` a person reads. `Diagnostics.report` is handed the `Finding`. A `Complaint` carries it as
  `#finding`. `Finding#to_s` is the message, so the default report prints the same line
  `:warn` always printed.
- **The fingerprint holds names only.** `Finding#key` is the four names: never an
  address instance, never an answer, never anything a journey was handed. The message
  may still describe an instance, by its length or as an Integer id written out, but it
  is never what a repeat is recognized by.
- **`subject` is a declared name or a fixed token, so the bound is code-sized by
  construction.** A need or effect name reaches `subject` only when the journey's class
  declares it. Anything else, such as an undeclared effect or a need asked inline on a
  class that has not chartered its needs, becomes `:undeclared`. `enact` and `need`
  accept a name built at run time, and such a name may have come from what the journey
  was handed. It still appears in the message, but never in the fingerprint. So how many distinct fingerprints a process
  can see depends on its code (diagnostics × journey classes × stages × need and effect
  names) and never on its traffic. A new user, a new message, or a new run adds no
  fingerprint. Every bound below depends on this invariant, and the specs prove it at
  the listener: runs that each re-ask under their own instance share one fingerprint.
- **`:tally` is the third mode,** beside `:raise` and `:warn`. A finding goes through
  `Diagnostics.throttle`, one `RepeatThrottle` for the process, keyed on the
  fingerprint. The first occurrence reports with `suppressed` zero. The 10th, 100th,
  1,000th and so on report with the count suppressed since the previous report, and
  `Finding#to_s` adds `(n more since last report)`. What is still pending at a graceful
  exit is warned on stderr by fingerprint alone. The throttle is per process because
  a posture hands fresh listeners to every outfit that wears it, while a fingerprint's
  repeats span all of them.
- **`:guarded` is the posture that tallies.** It holds `no_shadowed_needs`,
  `undeclared_edges` and `need_reasked`. The whole cost of each
  is an event handler and a lookup in the class's declarations. Two diagnostics stay
  out on cost:
  - `effect_wrote_state` takes two pictures of the journey around every action.
  - `step_cap` counts stage attempts in one listener instance. On the process-wide
    outfit it would count the whole process's attempts instead of one run's. A long
    mail loop is also a legitimate production shape.

  `:production` stays empty and quiet. `:development` still warns on every occurrence,
  and `:strict` still raises.

This amends ADR-0011's "warn, never raise" to read: **warn, never raise; and in
production, tally.**

### Why decades and counts

The cadence counts occurrences. It reads no clock, and it does not sample or refill a
token bucket.

- **A count is exact and costs no clock.** Ten thousand runs of a 100-ask loop find
  one re-ask each, so they report five times (the 1st, 10th, 100th, 1,000th and 10,000th
  occurrence), and each report says how many it stands for. The same 100 re-asks, each under an instance of its own, across 30 runs
  are 30 findings and two reports.
- **Sampling loses the first occurrence,** and the first occurrence is the one an
  operator needs in full.
- **A time window or token bucket needs a clock,** and a clock in the machinery is a
  clock a spec has to own ([ADR-0040](0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md)).
  Counting needs none, so ADR-0040 asks nothing of this design. If a time window is
  ever added, it reads `Journeys.clock` and its specs move time with `elapse`.
- **Decades grow logarithmically.** A defect that never gets fixed still costs the log
  one line per tenfold growth, and the count in that line is a usable signal of how
  hot the path is.

### Privacy

The fingerprint's members are names or fixed tokens, so a host may forward them
anywhere it forwards a class name. The `message` goes to stderr, a spec failure, or a
host's own `Diagnostics.report`, and to nowhere else. A telemetry event for a finding
carries the fingerprint and the count and never the `message`. A diagnostic sets
`stage` from the cursor's name and `subject` from a declared name, never from the
address it printed.

Under `:guarded`, a first occurrence's message prints an Integer instance as written
(`summary[4711]`), as `:warn` always has. That is consistent with the policy that an
Integer instance is a domain id, never content. A String instance is described only by
its length.

## Consequences

- A host can wear diagnostics in production without being flooded. The number of
  lines a defect can cost depends on the code, and the specs show the arithmetic.
- `Diagnostics.report=` hooks receive a `Finding`. A hook that only interpolated or
  printed its argument behaves as before, and one that called String methods on it
  reads `finding.message`.
- Specs isolate the tally with `Diagnostics.throttling_with(RepeatThrottle.new) { }`,
  the twin of `reporting_to`, and the suite's reset seeds a fresh throttle per example.
- A diagnostic added later passes its need or effect to `Finding.of` as `need:` or
  `effect:`, and `Finding.of` decides whether the name is declared. A diagnostic that
  sets `subject` itself to an instance or a run-time name would turn the code-sized bound
  back into a traffic-sized one.
- `RepeatThrottle` tracks at most `MAX_TRACKED` fingerprints. Past that bound it forgets
  quiet ones first, then the oldest, and warns that one's pending count instead of
  losing it.
