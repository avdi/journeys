# Is it a floor polish, or a dessert topping?

> "So… is it the Actor model?"
>
> *Yeah, pretty much.*
>
> "Is it… a state machine framework?"
>
> *Also yes!*
>
> "A coroutine? A saga? A background jobs framework? Some kind of DI container?"
>
> *Yes. Yes. Most of one. And for anything you turn into a journey, yes.*
>
> "Great, so it's a finite state machine."
>
> *No.*
>
> "…"

It's a floor wax **and** a dessert topping. Journeys implements or supplants a dozen common
application programming patterns in one coherent whole: coroutines and external iteration,
cooperative multitasking, `async`/`await`, promises, structured concurrency, state machines,
the Actor model, sagas, most of a background-jobs framework, dependency injection, and
continuation-passing style. Not by accident and not by ambition — that list is what a
long-running, resumable, effect-having process needs, and a framework that owns the process
has to answer for all of it.

This document is not a compliment, though. Every entry below is written as **what you will
assume** followed by **what is true**, because the useful part is where each resemblance
stops. If you arrive from Temporal, from Erlang, from `asyncio`, or from a saga diagram, you
bring reflexes. Some of them work here. The ones that don't are the reason this page exists —
which is also why it ends with five patterns Journeys deliberately is *not*.

## What is on this list, and what is not

A pattern earns a place here only if a Journey **supplants** it: you would otherwise have
hand-rolled the thing, and now you don't. The status column and the guard clauses that
approximated a state machine, the `Concurrent::Promise` you reached for, the retry
bookkeeping that was almost a saga — those are gone, absorbed, answered by the framework.

Patterns the framework merely **uses** are not here. `embark`/`arrive` are Template Method,
listeners are Observer, the tree walk is Visitor, the outfit is four Strategies in a trench
coat, `NullProvisioner` is a Null Object. Adopting Journeys does not stop you writing any of
those in your own code, so they tell you nothing about what you no longer have to build.

## The short answer

| You might call it | Verdict |
|---|---|
| Coroutine | Yes — `continue` is a resume |
| External iterator | Yes — the conveyance is an `Enumerator`, and driving it by hand is condoned |
| Cooperative multitasking | Yes, under the fiber outfit — and nothing preempts |
| `async` / `await` | Yes, and the suspension is **durable** |
| Promise / future | Yes, but **cold** — `detach` hands back something not yet running |
| Structured concurrency | Yes — `rejoin` awaits every child, including the troubled ones |
| State machine | Yes — the one you were going to hand-roll out of a status column |
| Actor / supervision tree | Half — message queue, selective receive, a real tree; but it neither runs itself nor is supervised |
| Saga | Mostly — no compensation hook today; the reversal design is under review |
| Background job framework | Half — all of the structure, none of the infrastructure |
| Dependency injection container | Yes, for journey code — and it names the outputs too |
| Continuation-passing style | Yes, at the journey boundary: `relay` |
| A finite state machine | **No** |
| A continuation | **No** |
| CSP | **No** |
| A unit of work | **No** |
| A service object | **No**, and this one is the point |

---

# What it is

## Coroutine

**You will assume** the journey runs when you call it.

**What is true:** it runs when something resumes it. `continue` advances exactly one stage
and hands control back; `traverse` resumes until the journey halts. Between two stages the
run is suspended with its state intact — that is the whole shape of a coroutine, and it is
why a stage body can be written as straight-line code that simply stops in the middle.

Under the fiber conveyance the suspension is a real fiber suspension. Under the inline
conveyance it is a loop that returns. The stage body cannot tell the difference, which is
the point of having both. [ADR-0002](adr/0002-registers-itinerary-transactional-step.md),
[ADR-0021](adr/0021-the-fiber-outfit.md)

## External iterator

**You will assume** the framework owns the loop.

**What is true:** you can take it. The conveyance is a stepping generator over the journey,
and holding the enumerator and driving it by hand is **condoned, not a workaround** — it is
how the verification instrument walks a run, and how a spec parks a journey exactly where it
wants to look at it. `traverse(to: :stage)` and `traverse(through: :stage)` are named targets
over the same mechanism.

The difference from Ruby's `Enumerator` is that this one is its own record. An enumerator
forgets what it yielded; a journey's log is a register you can query afterward with `past?`.
[ADR-0002](adr/0002-registers-itinerary-transactional-step.md),
[chapter 2](guide/02-driving-and-predicates.md)

## Cooperative multitasking

**You will assume** something schedules journeys fairly.

**What is true:** nothing preempts anything. Under the fiber outfit, every drive runs as a
**guest** of one reactor desk — the lobby — and a journey yields the desk only at a **stage
boundary**. A stage that blocks the thread blocks every guest, and no scheduler will save
you; the granularity of cooperation is exactly one stage.

That coarseness is deliberate. A stage is the transactional step, so it is also the only
place where suspending is safe, and a scheduler that could interrupt mid-stage would have to
answer questions the register model refuses to ask. In strict test mode a stage that loops
without progressing surfaces as `StepCapExceeded` carrying the log's tail, rather than as a
hung spec. [ADR-0021](adr/0021-the-fiber-outfit.md), [chapter 11](guide/11-outfits.md)

## `async` / `await`

**You will assume** the suspension dies with the process.

**What is true:** it can outlive it. `wait for: 5.minutes` parks the run the way `await`
parks an async function — but a parked journey can be snapshotted, written to a row, and
resumed in a different process an hour later. That is the one thing a JavaScript or Python
coroutine cannot do, and most of what the framework is for.

Two other differences worth carrying:

- **Waiting is not failing.** A parked run has a fourth outcome of its own: *snagged because
  something went wrong; on wait because something has not happened yet.* `waiting?` and
  `waiting_on` answer separately from `error?`.
- **No function coloring.** In a language with `async`/`await`, functions come in two
  "colors" — suspendable and ordinary — and only a suspendable one may call another, so
  marking a single function `async` spreads the mark up the call graph until it reaches
  something able to await. (The term is Bob Nystrom's, from
  [What Color Is Your Function?](https://journal.stuffwithstuff.com/2015/02/01/what-color-is-your-function/))
  There is no such keyword here to spread. A stage is an ordinary private method; what makes
  it suspendable is the journey it lives in, and the suspending is arranged by the conveyance
  driving it rather than declared on the method.

`wait` takes exactly one condition, always spelled with a preposition — `for:`, `at:`,
`mail:`, `on:` — and a relative wake resolves once, at its first park, so a backoff never
slides on re-entry. [ADR-0020](adr/0020-waits.md), [chapter 13](guide/13-waiting.md)

## Promise / future

**You will assume** `detach` starts something.

**What is true:** `detach` returns an **undriven child**. It is a cold future: nothing is in
flight until the outfit drives it, and whether that happens concurrently is the outfit's
business, not the caller's. `rejoin` takes the outcome.

The sharper correspondence is at the join. `rejoin` over a detachment is **`allSettled`, not
`all`** — it returns a `Muster`, a roll-call of `{arrived:, troubled:}`, rather than
surrendering to the first child that broke. Trouble is taken at `rejoin`, as values the
owner pattern-matches, because a child's trouble is the owner's to interpret.
[ADR-0017](adr/0017-detachments.md),
[ADR-0014](adr/0014-a-childs-trouble-is-the-owners-to-interpret.md)

## Structured concurrency

**You will assume** a detached child can outlive its parent.

**What is true:** it cannot. N children go out, all of them are awaited, and the rejoin is
the join point — structured concurrency under the framework's own vocabulary, a nursery or
a task group by any other name. Children are a live register on the parent, so the tree of
what exists is always answerable, and the chain currently being driven is only its
rightmost path.

The deadlock story is the part worth knowing: a park that nothing present can satisfy or
wait out is **stuck**, and a rejoin round of stuck members is a *deterministic deadlock
report* rather than a hang. You are told which children are waiting on what.
[ADR-0017](adr/0017-detachments.md), [ADR-0018](adr/0018-the-tree-walk-belongs-to-the-outfit.md),
[ADR-0020](adr/0020-waits.md)

## State machine

**You will assume** you still need one.

**What is true:** this is the one you were going to write. The status column, the `case`
over it, the guard clauses asking *have we done the thing yet*, the column you added when
retry turned out to matter — all of it is already here, named and queryable:

| You would have written | It is already |
|---|---|
| a `status` column | `cursor` — the stage to attempt next |
| `if status == "transcribed"` | `past?(:transcribe)`, or the generated `past_transcribe?` |
| a `steps_completed` array | `log` — append-only, repeat-tolerant |
| a `last_error` column | `error` |
| a `receipt_sent_at` column guarding a resend | the `enacted` ledger, with `enacted_at(:name)` |

These are the four registers, and only the transactional step writes them. Which is why
nothing here needs a state machine library bolted on: Journeys supplies the persisted,
queryable, resumable state machine outright, with the transitions written as ordinary Ruby
methods.

Where the resemblance stops in the formal sense is below, under **not a finite state
machine** — and that gap is what lets Journeys do things a state chart cannot.
[ADR-0002](adr/0002-registers-itinerary-transactional-step.md)

## Actor

**You will assume** a journey runs on its own.

**What is true:** Journeys takes the Actor model's *shape* and leaves its autonomy behind.

What matches, and matches closely — this is Erlang's flavor, not Akka's:

- **A message queue and an address.** `Journey::Handle` is an opaque token naming a journey for
  delivery, granting exactly one right: to post.
- **Selective receive.** `receive(matching:)` takes the mail a journey declared an interest
  in, matched by `===`, and parks on a mail-shaped wake when nothing matches — the same move
  Erlang's pattern-matching `receive` makes.
- **Shared nothing.** Freight must be `Ractor.shareable?`, enforced under every outfit. The
  payload *is* the message; there is no envelope.
- **Asynchronous send.** `post` returns `nil` and never blocks.

What does not match: **no thread of its own.** An actor is a process with a message queue; a
journey is a process object that something else drives. Nothing happens until a conveyance
steps it.

### Half a supervision tree

The other half of the actor story is OTP's, and it is genuinely half present.

The tree is real. A parent's children, recursively, are a tree — `Children` is a live
register recording what exists, and the chain currently being driven is only its rightmost
path. Trouble travels **up** it: a failed child arrives in the owner's stage body as
`ChildFailed`, or as a pattern-matchable `Trouble` value, or as a `Muster` roll-call when a
whole detachment rejoins. And restart exists: a **guide** is middleware for one excursion,
engaged by an unclaimed keyword — `retries: 3` — which is a restart policy in everything but
name.

What is missing is the supervisor itself. There is no `one_for_one`, no `one_for_all`, no
process whose only job is to watch and restart, and no policy hung above the tree that
children are subject to without asking. Every rung of the ladder is a **declaration at the
call site**: the owner says `:propagate` or `:return` or passes a block, and a guide governs
the excursion that engaged it and nothing below. Supervision here is a property of the call,
not of the topology — which is the same trade the framework makes everywhere else, and it
means you cannot reconfigure failure handling for a subtree from above it.

[ADR-0019](adr/0019-mail.md), [ADR-0014](adr/0014-a-childs-trouble-is-the-owners-to-interpret.md),
[ADR-0015](adr/0015-guides.md), [ADR-0018](adr/0018-the-tree-walk-belongs-to-the-outfit.md)

## Saga

**You will assume** there is a compensation hook.

**What is true:** there is none today. Nothing in the framework rolls anything back.
The current, non-normative design direction is to add no `compensate` hook and to
model counter-effects as separate Journeys, but that architecture remains under
review.

Everything else about the saga is here. The premise is identical — work that cannot be one
transaction, spanning services that will not enlist in yours. Each stage commits on its own
at a real boundary. The `enacted` ledger is the idempotency key store, holding effect names
against handover times, so a re-entered stage can ask `enacted?(:charge)` before charging
again; a `unique_by:` discriminator makes that a per-item question rather than a per-run one,
and a repeat handover is *elided* — skipped, with `:effect_elided` announced in place of the
silence.

So: forward recovery by default. When a run cannot go on, it ends — `fail!` from
inside, `abandon!` from outside — and what was already handed to the world stays
handed over. The draft direction calls a separate, owner-driven counter-effect
Journey a **reversal**; failure, abandonment, listeners, and jobs would not launch
one automatically.

The draft term *reversal* emphasizes that the counter-effect is a new process whose
progress must be recorded; it does not erase the original handover. The term and
invocation shape remain unresolved alongside the persistence and idempotency
decisions below.

Whether a reversal reads the predecessor's ledger or follows separately recorded
instructions remains deliberately unresolved until the first production reversal makes
the trade concrete. The current design document,
[0031-DRAFT](adr/0031-DRAFT-a-reversal-is-a-journey-never-a-hook.md), is
non-normative. See [ADR-0006](adr/0006-enactments.md) and
[ADR-0003](adr/0003-terminality-is-declared.md).

## Background job framework

**You will assume** adopting Journeys means you can drop Sidekiq.

**What is true:** you keep the queue, and your job classes shrink to nothing. A Journey
supplies most of the *structure* a background-jobs framework reaches for, and none of the
*infrastructure* that actually runs anything.

The structure it supplies — the parts you would otherwise build on top of your queue:

| What jobs frameworks need | Where it lives here |
|---|---|
| State surviving between attempts | Snapshots and the four registers, projected through the store |
| Resumption | The cursor: a resumed run picks up where it stopped |
| Retries | A **guide** — `retries: 3` — wrapping one excursion, with bounded backoff |
| Delayed continuation | `wait for: 5.minutes`, `wait at:` — **mid-run**, not just at enqueue |
| Idempotency | The `enacted` ledger, with `unique_by:` discriminators |
| Observability | Listeners, and the `TelemetryListener` that maps events onto an adapter |
| Stragglers | `ArchiveSweep` abandons runs untouched past the resumability window, and launches again the runs of a class answering `journey_retried_by_sweep?` |

The infrastructure it does not supply, and that you must still have underneath: a queue, a
broker, a worker process, a scheduler daemon, concurrency limits, priorities, a dead-letter
set. Journeys ride ActiveJob. `.launch` enqueues **`Journeys::JourneyJob`** — never a
bespoke job class — and that job, entire, is:

```ruby
def perform(journey_class_name, journey_id)
  journey = journey_class_name.constantize.find(journey_id)
  return if journey.over?

  journey.traverse!
end
```

That is the inversion. A job used to be where the logic lived, which is why job classes grow
private methods, status columns, and a comment explaining what happens on retry. Here the job
says *find this run and keep going*, and everything that made it complicated moved into an
object that can answer for itself. Delivery is at-least-once, so a duplicate may arrive at a
run already at rest; the `over?` guard makes that a quiet no-op.

**The retry distinction is the one to carry over.** A job framework's retry re-runs the job
**from the top** — everything the last attempt did happens again unless you made it idempotent
yourself. A journey's retry re-enters **at the cursor**: committed stages stay committed, and
the ledger keeps handed-over effects from being handed over twice. Both layers exist at once
here, and they are not the same mechanism: `JourneyJob` retries transient transcription-API errors and stale
writes three times at the *delivery* layer, while a guide retries an excursion *inside* the
run. [ADR-0010](adr/0010-persistence-is-an-observation.md), [ADR-0015](adr/0015-guides.md),
[chapter 14](guide/14-snapshots-and-persistence.md)

## Dependency injection container

**You will assume** `need` is a service locator by another name.

**What is true:** it is a **declaration**, and that is the whole difference. A service locator
is a global registry queried by name from wherever you happen to be; a `need` is stated on the
class, asked by the stage that reads it, held to a `charter`, and loud when unmet —
`UnmetNeed` raises rather than handing back a `nil` that fails somewhere else later.

For any code you turn into a journey, this *is* your DI framework:

- **Every input is declared.** A class-level `need` names a whole-journey fact, asked by
  whichever stage reads it; an inline `need` is a one-stage read. The block
  is the production default, so the declaration and the real implementation sit together.
- **The container is a Hash.** The provisioner's minimal protocol is `provisioner[:name]`; a
  provisioner that also answers `for_need(need)` is handed the whole address of an instanced ask.
  There is nothing to configure and nothing to boot; the ambient rung is a `NullProvisioner`
  that provides nothing.
- **Scope is the outfit**, derived rather than manufactured — so substitution has a lifetime
  and an extent, instead of being a global you mutate and forget to restore.
- **Tests cannot leak.** `provide` is the spec-side counterpart, and a `type: :journey`
  example **raises on any unprovided need**. A journey cannot quietly reach the real world in
  a spec, which is why journey specs need no mocks, no spies, and usually no stubs.

And the part no DI container does: **it names the outputs too.** `enact` is the provisioner's
dual — every effect handed to the world is declared, routed through the enactor, and recorded
in the ledger, with a `PassthroughEnactor` capturing to a manifest instead of executing. A DI
framework wires what comes in; this names both directions, which is
[ADR-0026](adr/0026-every-input-and-output-is-named.md).

**Where it stops:** it is not an application container. It resolves what a *journey* needs; it
does not wire arbitrary objects, autowire by type, or manage singleton lifecycles. A host
keeps its own injection surface for that — a `Podhost` facade and an `AccountServicesFactory`,
say — to resolve adapters for code that is not a journey. Turning a class into a journey moves its
inputs to `need`; it does not move the application's adapter wiring.
[ADR-0005](adr/0005-needs-substitute-collaborators-never-authority.md),
[ADR-0006](adr/0006-enactments.md), [ADR-0013](adr/0013-outfits-are-derived-never-manufactured.md)

## Continuation-passing style

**You will assume** `relay` returns.

**What is true:** it never does, and that is the whole idea. `relay(GatheringRequirements,
session:)` names the rest of the computation explicitly and hands control to it — the defining
move of CPS, at the granularity of a whole journey rather than a function call.

The consequences follow from the shape, not from bookkeeping. No frame is added, so a
program-shaped run can move through fifty phases without a stack fifty deep. Nobody waits,
because there is nobody left to wait. The conveyance **loops onto the successor** — a
trampoline, which is exactly what a language without tail-call elimination needs in order to
make a tail call real.

The successor starts a fresh log, since a log answers *what did I do*, never *what did my
lineage do*; the ledger goes the other way, reachable back through `journey_predecessor`,
because an idempotency guard that weakens at a boundary is not one. X relays to Y.
[ADR-0016](adr/0016-succession.md), [chapter 10](guide/10-succession.md)

---

# What it is not

## A service object

First, last, and the reason the rest of this exists.

A service object is a **call**: state lives in local variables and dies at the `return`, and
whatever the caller needs to know afterward has to be smeared across a result object, a
status column, and a callback. Everything a long process actually needs — where it got to,
what it already did, what it is waiting for, what broke — has nowhere to live, so it ends
up in five places that can disagree.

Journeys **reifies the process**: the run becomes an object that outlives its own steps and
is its own record. Callers query that object, not a result. That is
[ADR-0001](adr/0001-a-process-is-a-journey.md), and it is the decision every other one rests
on. The [README](README.md) argues it at length against a five-class service-object
alternative; the short version is that you always paid for this machinery, and this way it
is written down once and checked by tests.

## A finite state machine

**Why the mistake is tempting:** there is a cursor, there are named states, and it persists
which one it is in.

**Why it is wrong:** an FSM is a *transition graph* — a fixed set of states and the edges
between them, with the edges being the design. A journey has no graph. It has a **plan and a
program counter**:

- The itinerary is an *ordered list*, not a set of edges, and it is an overridable instance
  method — a journey may compute its own plan at drive time.
- `stage :other` is a **jump**, provisional until the stage commits. No edge was ever
  declared.
- A **diversion** is reachable only by jump and, on completing, falls through to wherever the
  cursor last stood on the itinerary. There is no state chart in which that is expressible.
- The log **tolerates repeats**, so a stage jumped back onto reads `at?` and `past?` at the
  same time. An FSM's history is its current state; a journey's history is a separate
  register.

Reach for a state chart when the *transitions* are the design — a document's lifecycle, an
order's status. Reach for a journey when the **sequence** is the design and the interesting
questions are about resumption, effects, and failure.
[ADR-0002](adr/0002-registers-itinerary-transactional-step.md)

## A continuation

**Why the mistake is tempting:** a journey suspends, is captured, is written to a database,
and resumes somewhere else. That is what a serializable continuation would do.

**Why it is wrong:** ADR-0008 puts it in five words — ***state round-trips, control
re-derives***. A continuation captures the *stack*: the exact point of execution, the frames
above it, everything needed to resume mid-expression. A snapshot captures four registers plus
declared members, and the resumed journey rebuilds its position from the cursor.

The practical consequence is a rule you will otherwise trip over: **a stage cannot resume
halfway through itself.** Re-entry restarts the stage body from the top, which is why stages
must be re-entrant, why the ledger exists to keep re-entry from re-doing effects, and why a
relative wake anchors on first park instead of re-resolving. The framework asks stages to be
restartable precisely because it declined to capture continuations.
[ADR-0008](adr/0008-snapshots.md), [chapter 14](guide/14-snapshots-and-persistence.md)

## CSP

**Why the mistake is tempting:** journeys send each other messages.

**Why it is wrong:** there are no channels and no rendezvous. `post` is fire-and-forget — it
returns `nil` and never blocks, so a send never synchronizes two journeys. Mail is addressed
to a *journey*, through a handle, not to a shared conduit that either party may hold. Nothing
here has CSP's defining property, which is that communication is itself the synchronization.

If you want two journeys to proceed in lockstep, you do not have a channel; you have a wake.
Say what the second one is waiting for and let it park. [ADR-0019](adr/0019-mail.md)

## A unit of work

**Why the mistake is tempting:** stages commit, there is a boundary, and something is
obviously transactional.

**Why it is wrong:** the transaction is **the step, never the whole**. A journey exists
precisely for work that cannot be one transaction — the transcription request that costs money, the
newsletter that cannot be un-sent, the third-party write that will not enlist. Wrapping the run in a
transaction would be a lie about effects that already left the building.

So the boundary is per stage, and durability is an *observation* of that boundary rather than
a thing stages perform: a listener projects the snapshot through the store at outcome events.
If a whole operation genuinely is one safe transaction, it does not need a journey — a method
will do. [ADR-0004](adr/0004-a-boundary-is-a-consistency-point.md),
[ADR-0010](adr/0010-persistence-is-an-observation.md)

---

## Where to go next

- **[The guide](guide/README.md)** — every feature in reading order, with the spec that pins it
- **[The glossary](glossary.md)** — one entry per concept, each linked to its ADR
- **[The ADRs](adr/README.md)** — the decisions, and the failures that motivated them
