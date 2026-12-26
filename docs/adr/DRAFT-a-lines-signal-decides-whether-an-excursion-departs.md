# DRAFT — A line's signal decides whether an excursion departs

> **DRAFT — UNRESOLVED AND NON-NORMATIVE.**
>
> This is not an ADR and records no decision. It carries no number: other ADRs
> are already in flight on unmerged branches, and claiming the next free slot
> here would collide with them. This document gets a number when a design is
> accepted from it — not before. It captures incomplete design work; it
> does not define supported behavior, authorize implementation, or settle the
> vocabulary and open questions it raises.

## Context

[ADR-0015](0015-guides.md) ships exactly one guide, `retries:`, and the framework
so far has no standing, cross-run resilience state: a guide governs one excursion
and does not descend, there is deliberately no standing guide slot
(`lib/journeys/outfit.rb`), journeys are disposable, and a class never declares
its own guides. A circuit breaker is the
obvious next guide, and it is also the obvious case a naive guide cannot express:
a breaker's whole point is state that outlives any one excursion and is shared
across every caller of the same route, which a per-excursion guide instance
cannot hold and a child's own class must not (self-wrapping, ADR-0015's own
rule).

The [Outfit](0013-outfits-are-derived-never-manufactured.md) already distinguishes
**choices**, fixed at derivation, from **scopes**, live tree-spanning state a
derivation inherits unless it replaces it — the listener list, the courier, the
concierge. The shape under discussion puts a breaker's state in a new scope of
that kind, and keeps the guide itself per-excursion: the guide names the scope,
waits on it, and reports outcomes to it, rather than holding any state of its
own.

## The vocabulary debate

Every term in this design's public surface is undecided, and the design
discussion argues four full vocabularies against each other without settling on
one:

| Vocabulary | Shared state | Per-excursion grant | Three signal states | Failure count | Recovery wait | Rate spacing | Concurrency limit |
|---|---|---|---|---|---|---|---|
| **Line** (the issue's own proposal) | `Lines` / `Line` | `line:` | `:clear` / `:caution` / `:danger` | `danger_after:` | `caution_after:` | `headway:` | `capacity:` |
| **Air traffic** | `Destinations` / `Destination` | `clearance:` | `:none` / `:flow_control` / `:ground_stop` | `ground_stop_after:` | `flow_control_after:` | `in_trail:` | `gates:` |
| **Sea traffic** | `Harbours` / `Harbour` | `harbour:` | `:open` / `:pilotage` / `:closed` | `closes_after:` | `pilotage_after:` | `sailing_interval:` | `berths:` |
| **Circuit breaker, straight** | `Breakers` / `Breaker` | `breaker:` | `:closed` / `:half_open` / `:open` | `failure_threshold:` | `reset_timeout:` | `rate_limit:` | `bulkhead:` |

None is marked accepted. Each has a real, self-reported weakness:

- **Line** is railway signalling read from the operator's seat rather than the
  traveller's — a departure from every other term in the glossary, which the
  thread's own preamble flags as the test every rewrite must pass, incumbent
  included.
- **Air traffic** gives "ground stop" — the only candidate with a real-world
  referent that predicts *hold, don't cancel* for free — but the keyword names
  the grant rather than the shared thing (`clearance: :cdn` reads as
  "clearance for the CDN" only once the reader already knows the value is a
  destination), and "gates" is good English but the wrong ATC term for
  concurrency.
- **Sea traffic** gives "closed" landing on *stop*, which every reader already
  predicts, and the cheapest state names of the four — but the causal story is
  backward: harbours close for weather, not because the last five ships failed,
  where the breaker's real "why" (the destination is unwell) is exactly what the
  air vocabulary gets for free.
- **Breaker, straight** costs nothing to teach the framework's actual reader and
  is maximally greppable against the industry's own literature — but it is the
  only vocabulary where "closed" means healthy, breaking the glossary's own
  opening promise that everyday sense predicts the mechanism, and it borrows a
  default (fail fast) that this design deliberately does not follow: a durable
  run parks for free, so waiting at the tripped state — `open`, `danger`,
  `ground_stop`, or `closed`, depending on the vocabulary — is the intended
  behavior, not a departure needing a special case.

Whichever vocabulary is chosen, the row-by-row shape is the same: one shared,
named, outfit-scoped state; a per-excursion wait/depart/arrive/fail protocol; a
signal with three positions, a count-based trip, a timed recovery admitting one
probe, and two independent optional terms for spacing and concurrency.

## Sketch: the shape common to every vocabulary

Using the issue's own `line:` naming for concreteness (not because it is chosen):

- A **scope** (`Lines`, holding named `Line`s) lives on the outfit, declared once
  where it is shared — host boot or a spec's `outfit_with(lines:)` — and named at
  each call site (`excurse(Child, line: :cdn)`).
- A **guide** (`LineGuide`) is per-excursion and disposable. It decides *whether
  the child runs now* — the same axis `RetriesGuide` decides for *whether it runs
  again* — waits on the line's signal, takes a slot on departure, and reports the
  child's declared outcome (`ChildFailed`, never a snag) back to the line before
  re-raising it unchanged. The default under a closed signal is to wait, not
  fail, because a durable run parks for free; `at_danger: :fail` is available for
  callers that must answer now.
- A **wake** (`LineWake`) makes the line's admission readable by `wait`, and
  offers a job-backed concierge a bookable `wake_at` when the signal's own timer
  determines it (recovery lifting), or a poll cadence when only an arrival can
  free the slot (capacity).
- Two further terms are independent of the signal and of each other: a rate
  spacing between departures, and a concurrency limit on simultaneous occupants.
  Both are properties of the shared line, not of the caller.

## Open questions

Beyond the vocabulary itself, the issue records five further open questions,
none of which this document resolves:

- Does the shared scope's own name (`lines`, matching the `listeners` pattern of
  naming a slot for what it holds) win over a name that states the relation more
  directly, at the cost of adding a term whose only job is to be a `Hash`?
- Do individual line/breaker/etc. declarations belong on the outfit (state) or on
  a class-level registry (terms), the way `Journeys.guide` and `Wake.register`
  register classes rather than instances?
- What should a parked concurrency-limit wait offer a job-backed concierge, given
  that no `wake_at` exists until some other occupant arrives — a poll cadence, as
  sketched, or should a capacity wait present as `:stuck` instead, with capacity
  documented as a fiber-outfit-only term?
- Is exactly one probe admitted during recovery always correct, or does a real
  line eventually need a configurable probe count?
- Is a child's own declared-failure mechanism (`fail_on`, ADR-0003) the right
  place to say "this trips the line" — coherent with "a child declares its own
  bodies," but it means every owner sharing that child must accept the same
  declaration, including one that would rather retry the underlying snag itself?

## What blocks implementation

No production adapter call in Podhost has yet needed this: nothing in
`lib/journey` today counts cross-run failures against a provider, and no
provider outage has forced the question past the design stage. Absent that
pressure, three things need deciding before any framework API or persistence
change lands:

- **The vocabulary**, from the table above or another rewrite entirely — it
  determines the name of every class, method, keyword, and glossary entry the
  implementation introduces, and this project treats naming as load-bearing
  enough to write ADRs and glossary entries about it.
- **The five open questions** above, each of which changes the scope's shape or
  the guide's contract rather than being an incidental implementation detail.
- **A concrete case.** A production excursion to a provider that actually fails
  in the way this design exists to hold back would settle several of the open
  questions by example rather than by further argument, the same way ADR-0031
  defers the reversal design to a first production reversal.

## Expected consequences if adopted

- Circuit breaker, bulkhead, and rate limiting resolve to three terms of one
  scope rather than three separate mechanisms, with the guide staying per-
  excursion and the state living where ADR-0013 already puts tree-spanning
  state.
- The default response to a tripped line is to wait, not to fail — consistent
  with every other durable-journey default in the framework, and a deliberate
  departure from the industry pattern's own fail-fast default.
- A child class declares what trips a line (via its own declared-failure
  reasons); the owner declares which line. Neither declares the other's
  concern.
- Nothing here authorizes a `compensate`-hook-shaped guide, a listener that
  trips a line, state held on the concierge, or a per-call threshold — the same
  kind of shape this project has already ruled out for adjacent designs, for
  parallel reasons.
