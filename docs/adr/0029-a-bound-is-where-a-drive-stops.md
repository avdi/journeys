# ADR-0029 — A bound is where a drive stops

**Status:** accepted

## Context

`Journeys::TestBench::Walk#call` — a listener — used to enforce a bare stage-name
retrace target directly: it threw `:retrace_arrived` on `:stage_committed` once
`journey.cursor` reached the target. That single throw did two separable jobs: it
stopped the drive (unwound out of `InlineConveyance`'s stepping loop, out of
`Drive#steer`/`Drive#run`, out of `journey.traverse`), and it aborted the rest of the
travelog body driving it (unwound past every remaining verb up to `Retrace#run_link`'s
`catch(:retrace_arrived)`).

Job one being done by a non-local exit that originates *inside* `Attempt#commit`'s
notify point cost core traversal two separate fixes during the travelogs rollout, for
two different reasons: `Drive#steer` had to stop using `Enumerator#next` because the
throw could not cross the enumerator's internal Fiber, and `Audience#notify` had to
defer the throw until every listener in a notification had been called, because it
otherwise unwound the listener iteration and silenced whatever came after — a durable
journey's own `PersistenceListener`, in particular. Two fixes for the same shape of
problem, in one rollout, is the pattern repeating rather than a one-off: core paid for
the listener-based mechanism without getting any of its benefits, since a listener
deciding to stop a drive is a shape [ADR-0011](0011-listeners-describe-never-decide.md)
already forbids everywhere else.

The question this ADR settles (`docs/journeys/questions.md`, "Should a retrace target
live at the outfit level instead of a listener's throw?") proposed carrying the target
on the `Outfit` instead. Investigation corrected that framing: an outfit's scopes are
shared by reference into every child a journey excurses
([ADR-0013](0013-outfits-are-derived-never-manufactured.md)'s "choices fix at
derivation; scopes are shared by reference"), and `:arrive` is on every journey's own
itinerary — an inherited bound would stop an excursed child on a stage name that means
something else there, guaranteed, not hypothetically. An outfit's choices also fix at
derivation, while a retrace target changes between the links of one retrace chain;
re-deriving and re-pinning an outfit onto an already-started journey twice per link is
exactly the "manufacturing inside a running program" shape ADR-0013 forbids. A bound
names a place on *this* journey's own itinerary — a fact about one instance's own
cursor, not a collaborator or a scope a subtree shares.

## Decision

**A bound is a named value saying where a drive stops** — `Bound::To` (the cursor
parks on the named stage, about to run it) or `Bound::Through` (the named stage has
just committed, unsnagged). It carries a stage name and nothing else, in the same
family-plus-`.for` shape `TestBench::Expectation` already uses
([ADR-0027](0027-a-many-shaped-input-resolves-once.md)).

- **Bounds come from exactly two places**: the `to:`/`through:` a call site named, and
  the journey's own **standing bound** (`Journey#journey_bound`). `Drive#stopping_bounds`
  merges them into one list, validates every name in one place against
  `journey_known_stage?`, and `Drive#steer` stops at the first step where **any** bound
  holds. **Nearest wins by observation, not arithmetic** — no itinerary index is ever
  compared, so diversions (off the itinerary, no index to compare) and re-entered
  stages (the log tolerates repeats, [ADR-0002](0002-registers-itinerary-transactional-step.md))
  need no special case.
- **A bound does not descend.** `journey_bound` is a journey-instance register — the
  same category as `@journey_waits` and `@journey_drive_listeners`
  (`journey_drive_terms`) — but unlike those, and unlike drive terms generally
  ([ADR-0017](0017-detachments.md)), it does not travel into a child a journey
  excurses. `Excursion#thread_context` copies outfit, provisioner, and enactor onto a
  child with none of its own; it copies no bound, and that omission is structural, not
  a guard bolted on afterward.
- **Listeners describe; bounds decide** ([ADR-0011](0011-listeners-describe-never-decide.md)).
  `TestBench::Walk#call` no longer stops anything: it records trials and notices arrival
  (so the walk's own verbs know to throw once their own drive returns), and that is
  all a listener does anywhere in the framework now.
- **`step`/`continue` has no bound semantics, before or after.** It performs one stage
  unconditionally; it read no `to:` before this change and reads no bound now.
- **What a bound is *not*.** It does not know about checkpoints — a `checkpoint()` is
  a bench verb the travelog body calls by hand, never a traversal event core sees — and
  it does not decide whether a target was "reached": a bare stage reached while snagged
  is not reached, a recorded checkpoint is reached whatever the outcome, and both rules
  stay exactly where they lived, in `TestBench::Retrace`'s own contract check
  (`check_stage!`/`check_contract!`).

## Consequences

- The bench still throws `:retrace_arrived` to abort a travelog body — that job was
  always genuinely a non-local exit and genuinely belongs to the bench — but the throw
  now leaves from `TestBench::Walk`'s own mediated verbs (`traverse`, `continue`,
  `start`) after their own drive has already returned, on the caller's own frame, never
  from inside `Attempt#commit`'s notify point. `Audience#throw_after_notifying`'s
  deferral machinery had no caller left in the framework as of this change, and was
  retired (see below).
- A journey carrying a standing bound takes `Drive#steer`'s enumerator path even when
  the call site named no `to:`/`through:` of its own. Under `FiberConveyance` the
  blockless form returns the *inline* enumerator and bypasses the desk — pre-existing
  for every bounded drive, not reachable from the bench (a bench walk's concierge is a
  `TestConcierge`, which `FiberConveyance#desk` refuses), and production never sets a
  bound, but worth stating plainly rather than letting someone rediscover it.
- Two behavior changes, both spec'd:
  1. A target already satisfied when a link begins now stops that link immediately.
     Before, the listener only fired on a *future* `:stage_committed`, so a link whose
     subject already stood on the target (a child link starting from a `from:`
     checkpoint that happened to be the target) drove straight past it and failed
     "never reached." `target_stage=` now calls the same arrival check `#start`
     already applied for the root case, generalized to every assignment.
  2. Unmediated single-stepping inside a travelog body (`walk.journey.continue`) no
     longer aborts the body — nothing in core throws anymore, so the flag is set but
     nothing unwinds until the next *mediated* verb. A multi-step unmediated drive
     (`walk.journey.traverse`) still *stops* at the bound, because the bound lives on
     the journey itself, not on the call. No travelog body in the suite drove
     unmediated at the time of this change (re-checked immediately before the swap).

## Open question, resolved

`Audience#throw_after_notifying` and its `DEFERRED` machinery had no caller left in the
framework once `TestBench::Walk#call` stopped stopping drives. Retired in a separate,
independently revertable commit: `notify` is now a plain sequential `each`, no deferral
to protect a shape the framework no longer has. A host that writes a listener stopping
a drive with a bare `throw` will silence any listener still to come in that
notification — a plain reading of ADR-0011's "attaching one never silences another" —
but no such listener exists in this codebase today, and the facility is one revert away
from returning if one is ever needed.
