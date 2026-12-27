# ADR-0016 — Relay: `relay` hands work on and does not return

**Status:** accepted

## Context

Nesting is `fork`: the parent stays on the stack and waits. A long-lived,
program-shaped journey that moves through phases it will never return through —
authenticate, then gather requirements, then serve — would accumulate a frame per
phase under `excurse`, for parents that exist only to wait on next legs.

## Decision

**`relay` is a tail call between journeys**: this journey hands its remaining work to
a different journey and does not return.

```ruby
stage def authenticate = relay(GatheringRequirements, session:)
```

- The next leg is **provisional until the declaring stage completes** — `stage
  :other` one level up — so a stage that snags after `relay` leaves none behind.
  The previous leg reaches `:finished` normally at the same boundary; no new outcome
  state exists.
- **The conveyance loops onto the next leg.** A journey that finished having handed
  its work on has not stopped — it has moved, and the thing driving it moves with
  it. `traverse` still returns `self`; `traverse!` raises on what the *end of the
  chain* did (`journey_last_leg`), not on the previous leg's clean finish.
- **Fresh log, linked ledger.** The next leg starts a fresh log — `past?(:x)` stays
  "I did this," not "someone in my lineage did this" — while `enacted?` /
  `enacted_at` walk back through `journey_previous_leg`, because an idempotency
  guard that weakens across a relay is not one.
- The next leg inherits the outfit; no frame is added; nobody waits. A tree walk
  renders a relay as a link in a chain, never as a child.
- **Durably, the run that relays names its next leg.** When the relay stage commits,
  the next leg is lodged and its class and id are written to the row that relayed, in
  one transaction where the haven has one; the commit of the stage follows. A run
  loaded after that stage finds its next leg by that name, and the drive that
  finishes it goes on to the leg. A relay stage run again after a crash keeps the leg
  named first, so one relay lodges one leg. `ActiveRecordHaven` keeps the name in a
  `next_leg` text column, which only a journey that relays needs.
- The link back is held in memory only. A next leg loaded by itself has no
  `journey_previous_leg`, and its `enacted?` does not reach the ledger of the leg
  before it — a stated limit.

> **Amended 2026-12-26:** the parts of a relay are **legs** (`journey_next_leg`,
> `journey_previous_leg`, `journey_last_leg`, the `:relayed_to` event), and a durable
> run stores the name of its next leg. A committed relay stage whose process died
> before the next leg was written left a paid order with nothing to fulfil it; the
> stored name closes that. "Segment" is kept for the parts a long journey may one
> day be split into.

## Consequences

- Reach for `relay` when a journey has genuinely finished its own business and
  something else takes over — never to jump stages (that is `stage :name`) and never
  where the parent needs the child's result back (that is `excurse`).
- `past?` stays a local question everywhere; program-trace questions belong to the
  chain, not the log.
