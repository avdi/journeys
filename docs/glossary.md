# Journeys — Glossary

The framework speaks a travel lexicon, and the metaphors do work: each term names a
real mechanism, and the everyday sense of the word predicts the mechanism's rules.
Each entry links the ADR that owns the concept; the [guide](guide/README.md) shows
each in working code. Entries explicitly labeled **draft** are discussion
vocabulary only and do not define the framework.

## The two foundations

Everything below rests on two decisions, in this order.

- **A process is a Journey** — the process itself becomes an object that outlives its
  steps and is its own record, rather than a call whose state is smeared across
  status columns, result objects, and callbacks.
  [ADR-0001](adr/0001-a-process-is-a-journey.md)
- **Every input and output is named** — that object declares every value it reads
  from the world and every effect it hands to the world, by name; nothing crosses the
  boundary anonymously. Reification comes first because a process must be an object
  before its boundary is worth naming.
  [ADR-0026](adr/0026-every-input-and-output-is-named.md)

## The core model

- **Journey** — a noun-ified process object owning one specific run of a multi-step,
  non-transactional task. Its own record: callers query the instance, not a result
  object. Disposable: an `over?` journey cannot be re-driven. The word "Journey"
  never appears in a class name. Its floor: a class is a journey when it touches the
  world or is driven by a journey that does; otherwise it is a calculation and stays a
  plain object. [ADR-0001](adr/0001-a-process-is-a-journey.md)
- **Abstract** — `abstract` declares that a class's stages exist to be inherited and
  completed by subclasses rather than walked on the class's own account; a concrete
  descendant answers for the itinerary instead, and the sweep skips a class that
  declares it. Not inherited: a subclass is concrete unless it declares `abstract`
  again. A subclass's itinerary is its parent's stages, then its own, so a check that
  every subclass shares goes in the parent and runs first.
- **Stage** — one step of the process; declared with `stage def name … end` (or
  `stage :a, :b` over existing methods). Stage bodies are private. Inside a body,
  `stage :other` provisionally redirects the cursor, committing only if the stage
  completes. [ADR-0002](adr/0002-registers-itinerary-transactional-step.md)
- **Itinerary** — the ordered plan of stages: `:embark`, the declared stages in
  order, `:arrive`. `:finished` is the reserved terminal sentinel, reached
  only through `:arrive`. [ADR-0002](adr/0002-registers-itinerary-transactional-step.md)
- **Diversion** — a jump-only stage (`diversion def …`), reachable via `stage :name`
  but never walked by default; a completed diversion falls through to the itinerary
  position the cursor last held. [ADR-0002](adr/0002-registers-itinerary-transactional-step.md)
- **Registers** — the four pieces of framework state: **log** (append-only history
  of completed stages), **cursor** (`stage`: the stage to attempt next), **error**
  (from the most recent snag/failure), **enacted** (the effects ledger). The
  journey's own first-person account; only `journey_do_stage` writes them.
  [ADR-0002](adr/0002-registers-itinerary-transactional-step.md)
- **Conveyance** — the mover: the execution environment that drives a traversal, a
  stepping generator over the journey. The inline loop is the default; the fiber
  conveyance runs drives as guests of a reactor. Driving the enumerator by hand is
  condoned. [ADR-0002](adr/0002-registers-itinerary-transactional-step.md)
- **`traverse` / `traverse!` / `continue`** — drive to a halt and return `self` /
  same but raise if parked on an error / step exactly once. Targets: `to:` (park on
  a stage), `through:` (stop after it commits), `wait: false` (stop rather than
  block on a wake). [ADR-0002](adr/0002-registers-itinerary-transactional-step.md),
  [ADR-0020](adr/0020-waits.md)
- **Stage predicates** — `at?(:name)` (cursor), `past?(:name)` (log-based, repeat
  tolerant), `ahead_of?(:name)` (`!past?`), plus generated `at_x?`/`past_x?` sugar.
  Unknown names raise eagerly. [ADR-0002](adr/0002-registers-itinerary-transactional-step.md)

## Outcomes

- **Snag** — a non-terminal error: `error!(value)` or a raised
  `StandardError`. Cursor holds, `error` set, retryable by stepping again.
  `snagged?` = `error?` && !`failed?`. [ADR-0003](adr/0003-terminality-is-declared.md)
- **Failure** — terminal, business-declared, from inside a running stage or its
  entry seam (`journey_around_stage`), never from an enactment's action:
  `fail!(reason)`. The framework never infers failure from an exception.
  [ADR-0003](adr/0003-terminality-is-declared.md)
- **`fail_on`** — per-class declaration of which *raised* errors end a run instead of
  parking it, and of the reason each ends it as; matchers are `===`-responders,
  accumulated and inherited, and the reason is required. Reaches raises the stage
  never sees, including from inside an excursed child.
  [ADR-0003](adr/0003-terminality-is-declared.md)
- **Abandonment** — terminality declared from *outside* a parked run:
  `abandon!(reason)`. The world revoked the run's mandate (account purge, a cancelled subscription,
  archive sweep, stranded job). Same register footprint as `fail!`; a write plus a
  boundary save, not a throw. [ADR-0003](adr/0003-terminality-is-declared.md)
- **Wait** — the fourth outcome: parked, and nothing is wrong. *Snagged because
  something went wrong; on wait because something has not happened yet.*
  `waiting?`, `wait` (the standing value). [ADR-0020](adr/0020-waits.md)
- **`halted?` / `over?`** — nothing left to step right now (finished, snagged,
  failed, or waiting) / terminal (finished or failed; what the disposability guard checks).
  [ADR-0003](adr/0003-terminality-is-declared.md)
- **`StageError`** — misuse of the machinery, in the `ScriptError` family; never
  caught by the failure path. `UnmetNeed`, `UndeclaredEnactment`, `StoreError`,
  `ListenerError`, `SnapshotVersionMismatch`, `UnpostableMail`, and
  `StepCapExceeded` all live here. [ADR-0003](adr/0003-terminality-is-declared.md)

## Needs and effects

- **Need** — a fact the journey asks the world for, routed through the
  provisioner: class macro for whole-journey facts, inline for one-stage reads, both
  asked by the stage that reads them and held by nothing; the block is the production default; `nil`
  from a provisioner means unprovided; unmet with no default raises `UnmetNeed`.
  `need(:x, id)` asks one instance of it, by address; the default receives the
  instance when it takes a positional parameter. The collaborators a need's default asks
  are companions. A default may act on the world to get its answer, as a paid
  completion does, when asking again does no harm; otherwise it is a `transact`.
  [ADR-0005](adr/0005-needs-substitute-collaborators-never-authority.md),
  [ADR-0037](adr/0037-needs-are-facts-companions-are-how-they-are-answered.md),
  [ADR-0041](adr/0041-enactments-are-one-way.md)
- **Address** — "this one, of that kind": a name and an optional instance saying
  which one. Framework vocabulary; an author meets it in the written form
  `name[instance]` that failure messages and fully qualified strings use. The
  kinds are `Need` (an ask), `Effect` (one handover) and `Checkpoint` (a point in
  a walk), and `Address.coerce` is the one conversion into any of them. An
  instance names and never carries content: a domain id, never a subject line.
  An `Effect`'s instance is its handover's key in the `enacted` ledger, so it is
  not held to the instance grammar: `0`, `""` or `"a b"` are instances an effect
  can carry. The `Need` a fresh ask resolves under is built by `Need.minted` and
  answers `minted?`; every other address answers false. The mark is provenance, not
  identity: it equals, hashes with and prints as the address a spec writes.
  Unrelated to the bare-Symbol `address:` an excursion's child is filed under.
  [ADR-0038](adr/0038-instance-identity-and-freshness.md)
- **Fresh need / `need_fresh`** — a need whose every ask is a new question:
  declared `need(:x, fresh: true)`, or asked inline, and always asked
  `need_fresh(:x)`, which the outfit's minter names with a new instance before
  the provisioner hears it. It has no reader, is never replayed, and a
  retry asks again. `need` on a fresh declaration, and `need_fresh` on one not
  fresh, raise `StageError` naming the fix. A need is declared fresh only when
  one attempt asks it more than once; a stamp is a need that is not fresh, asked
  by the stage that writes it ([Asking the time](guide/from-scratch/06-waiting-and-snapshots.md)).
  [ADR-0038](adr/0038-instance-identity-and-freshness.md)
- **Telltale** — an expression that reads the world past a journey's seams:
  randomness, the clock, the process environment, files, the network, a global, or
  SQL `RANDOM()`. `Journey/ImplicitWorld` reports each one inside a journey class,
  except where its class doc exempts it (a need's default, for randomness, the
  clock and globals; a companion's default, for all but the clock, and a clock it
  hands on; `initialize`, for globals; a constant assigned at load, for files), and
  holds the rest per file in `Held`. The fix is a named need whose default holds
  the plain call, a companion, or a constructor input.
  `Journey/UndeclaredWorldRead` reports the reads that cop never sees: a read verb
  on a companion or an ActiveRecord constant from a plain method body
  ([Companions](guide/from-scratch/03-needs-companions-and-the-bench.md)).
  [Naming the outside world](guide/from-scratch/03-needs-companions-and-the-bench.md),
  [ADR-0040](adr/0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md)
- **`default_of:` / `same_as:`** — a need that runs another need's declared
  default block as its own:
  `need(:time_swept_at, as: Time, default_of: :now)`.
  Only the block is shared; the need keeps its own `fresh:`, `as:` and `@`
  form, is answered under its own address, and never asks the need it names, so
  `provide(:now)` does not answer it. A chain resolves to its last block. A name
  nothing declares, a named need with no block, and a cycle raise `StageError` at
  the class's first drive. `same_as:` is an alias.
  [ADR-0040](adr/0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md)
- **Re-ask (`need_reasked`)** — asking one need address a second time within one
  stage attempt. A diagnostic: it raises under `:strict` and warns under
  `:development` (see the [strict diagnostics table](guide/from-scratch/03-needs-companions-and-the-bench.md)).
  A retry or a resume is a new attempt; a macro need's reader holds no answer, so every read is an ask.
  [ADR-0038](adr/0038-instance-identity-and-freshness.md)
- **Companion** — a collaborator the journey travels with (an adapter, a store, a
  repository, a maker): `companion(:name) { … }` defines a private reader that
  resolves through the outfit's `companions`, then the block, then raises
  `UnmetCompanion`. Lazy, memoized for the life of the in-memory journey, never
  snapshotted, never journaled, never answered by the provisioner. `optional:
  true` admits `nil` and adds a `name?` predicate. A need's default may use one; a
  companion's default never asks a need. `queries:`, `commands:` and `transactions:` list
  the methods the journey touches on it, a two-sided contract: all the journey will
  use, and all a stand-in companion must offer. The test bench refuses a send outside
  the lists, and a command or transaction outside
  an `enact`/`transact` action. The block between a need, `enact` or `transact` and
  the companion's interface renames, reshapes, validates and may combine several
  calls, so the pairings are many-to-many.
  [ADR-0037](adr/0037-needs-are-facts-companions-are-how-they-are-answered.md),
  [ADR-0044](adr/0044-a-companion-is-how-a-fact-is-answered-never-a-way-to-read-the-world-unseen.md),
  [Needs guide](guide/from-scratch/03-needs-companions-and-the-bench.md)
- **Provisioner** — the needs-satisfier; the minimal protocol is `provisioner[:name]`,
  so a Hash qualifies, and its answer serves every instance of the name. One that
  answers `for_need(need)` is handed the whole address instead. `NullProvisioner`
  (provides nothing) is ambient by default.
  [ADR-0005](adr/0005-needs-substitute-collaborators-never-authority.md)
- **`provide`** — the spec-side counterpart to `need`: a standing value, or a block
  computed against the journey at read time. Written in an example, it writes onto both
  the current walk and the bench's own standing provisions, so a bare traversal resolves
  it exactly as a walk does. `type: :journey` specs raise on any unprovided need. Two more
  scopes — a travelog body, a group — nest under the same verb; see **Provide**, under
  Testing below, for the full three-scope precedence.
  [ADR-0028](adr/0028-a-starting-state-is-earned-by-walking.md),
  [Testing guide](guide/from-scratch/03-needs-companions-and-the-bench.md)
- **Enactment** — a declared one-way output: a write, delete, send, or recorded
  charge, handed over through the enactor, with nothing coming back into the journey.
  `enact def name!(payload)` declares; stages call the generated mediated entry
  point; returns `nil` always. Its action is one-way: it writes nothing the journey
  reads, by ADR-0041's rules. It has no receipt, so it takes no `as:` or `to:`.
  [ADR-0006](adr/0006-enactments.md), [ADR-0041](adr/0041-enactments-are-one-way.md)
- **`given:` / `from:` (on `enact` and `transact`)** — one option spelled two ways:
  a Hash of the action's keyword parameter to any `===`-responder, each resolved
  through `Archetype.for`. A key naming no parameter raises at class load; a value the
  annotation does not admit raises at the handover, before the address is taken or the
  effect runs. Written both ways at once, it is refused, and a refusal names the word
  its author wrote. This repository writes `given:` on an enact and `from:` on a
  transact. Not the test bench's **Given**, which builds a journey under test.
  [ADR-0006](adr/0006-enactments.md), [ADR-0041](adr/0041-enactments-are-one-way.md)
- **`as:` / `to:` (on `transact`)** — one option spelled two ways, naming a transact's
  **receipt** type; required. It resolves through `Archetype.for`, and the types
  admitted, an Integer, a Symbol tag, or a `Data` report of Integers and flags, are a
  policy over that archetype. An `enact` refuses both. On a need, `as:` is the need's
  archetype tag. This repository writes `to:` on a transact.
  [ADR-0024](adr/0024-archetypes.md), [ADR-0041](adr/0041-enactments-are-one-way.md)
- **Receipt** — what a `transact` answers: the record of an attempt, what was handed
  over, when, and what the store reported, recorded with the handover. A need answers
  with the world's state, which can be asked again; the world cannot re-tell a
  receipt, which is why it is recorded. Small because it records an attempt: ids,
  counts, outcomes. Read back with `transact_answers(:name)`.
  [ADR-0041](adr/0041-enactments-are-one-way.md)
- **Wrote state (`effect_wrote_state`)** — an action, an enactment's or a transact's,
  that wrote a snapshot member, a field or an ivar of its journey while it ran, a
  helper's write included. A diagnostic: it raises under `:strict` and warns under
  `:development` (see the [strict diagnostics table](guide/from-scratch/03-needs-companions-and-the-bench.md)).
  A memo first filled inside the action counts as a write; the framework's own
  registers and a need's ivar never do.
  [ADR-0041](adr/0041-enactments-are-one-way.md)
- **`transact`** — an effect whose **receipt** the journey reads, answered once per
  address (the docket's `unique_by:`, or the name alone) for the life of the run: the
  receipt is recorded with the handover, and a retry or a resume returns it instead
  of repeating the effect. `as:` (or `to:`) is required to name the receipt's type;
  its inputs are annotated with `given:` (or `from:`), as an enactment's are. For an
  effect whose repetition would do harm; a need serves everything else. One
  `transact` is one round trip. `transact def name!(…)` declares; stages call the
  generated `name`, which returns the receipt.
  [ADR-0041](adr/0041-enactments-are-one-way.md)
- **Enactor** — the effects-receiver, dual of the provisioner:
  `enactor.call(name, args, kwargs, action)`. One that answers
  `for_effect(effect, args, kwargs, action)` is handed the whole `Effect` instead,
  instance and all, and one that answers `for_transact` decides a transact's receipt;
  an enactor that wraps another must forward both. `NullEnactor` (production) runs
  the action; a `PassthroughEnactor` records to its **manifest**, running only the
  names passed through and answering a transact from its `answers:`.
  [ADR-0006](adr/0006-enactments.md)
- **Manifest** — the recorded set of enactments a `PassthroughEnactor` accumulates;
  what `have_enacted(:name).with(...)` asserts against. What a journey *did* — the
  **charter** is what it said it would. Each entry copies the payload as it was
  handed over, so a stage still holding the object cannot rewrite an entry already
  filed — except a journey, filed as itself, since a journey is a process with
  identity rather than data. An entry carries the effect's name and its instance
  (nil for a handover by name alone); treat the instance as ledger data.
  [ADR-0006](adr/0006-enactments.md)
- **`enacted` ledger** — the fourth register: effect names against handover times
  (never payloads; a `transact`'s small answer beside its time), written when the
  enactor returns without raising, surviving arrival. `enacted?(:name)` is the
  re-entry guard; `enacted_at(:name)` the timestamp. Its record is "we tried, and
  when": it names a handover, never what the world did with it, so a reader of it
  says "sent", never "delivered". A count of a `unique_by:` effect's handovers is
  assigned from it in the stage (`entry_count`), never added to; a count of what
  a `transact` answered, from its recorded answers (`transact_answers`).
  [ADR-0006](adr/0006-enactments.md), [ADR-0041](adr/0041-enactments-are-one-way.md)
- **Discriminator (`unique_by:`)** — what makes one ledger entry under a name
  distinct; a callable over the payload or subscript sugar; must be a
  String/Integer/Symbol. A repeat handover is **elided** — skipped, with
  `:effect_elided` notifying in place of the silence. It is also the effect's
  instance: `store_canonical_item[4711]`; a Symbol reads as a String, and a String
  spelling a positive integer the way `to_s` prints it as that Integer. On the
  bench, `have_enacted(:x, id)` addresses that one handover, and so does
  `fail_at(:x, id)` for an id the instance grammar admits.
  [ADR-0006](adr/0006-enactments.md)
- **Reversal (draft)** — a separate Journey that performs business-chosen counter-effects
  for another run. Its owner decides whether and when to drive it; no failure,
  abandonment, listener, or job does so automatically. *Reversal* is the project
  draft term for what Saga literature commonly calls *compensation*. Both the
  mechanism and its final vocabulary remain unresolved and non-normative.
  [0031-DRAFT](adr/0031-DRAFT-a-reversal-is-a-journey-never-a-hook.md)
- **Charter** — what a journey declared it would need and hand over, and is held to
  at runtime: an undeclared handover or need raises rather than passing. The
  keep-me-honest switch — it turns the declaration block from documentation into a
  contract, so a misspelled or never-declared name fails loudly instead of inventing
  itself. `charter`
  holds it to every axis; `charter :enactments` / `:needs` to one, since a journey
  firms up gradually and needs come later (an inline `need` is a key no macro
  declared). Inherited, so a chartered family stays chartered over the declarations
  each subclass adds; `require_charter` on a base class demands it of a family.
  [ADR-0006](adr/0006-enactments.md)
- **Guaranteed (`guaranteed: true`)** — makes a declaration a promise, checked
  against the ledger at success. [ADR-0006](adr/0006-enactments.md)
- **A macro adds names, never replaces one** — the framework-wide invariant, enforced
  by a collision guard on every generated name: a def line defines exactly the method
  it appears to define. [ADR-0007](adr/0007-the-mediation-convention.md)
- **The bang pair** — what that invariant produces where a macro adds a sibling: `foo`
  is the mediated form (runs its seam), `foo!` the raw form the author wrote, and the
  bang is there because the bangless name is taken. Calling `foo!` from outside its
  own wrapper is **off-manifest** and mechanically detectable. Where the two forms
  would be different operations there is no pair and no bang (`post`, `wait`).
  [ADR-0007](adr/0007-the-mediation-convention.md)
- **`docket`** — the paperwork accompanying a declaration: a one-shot annotation
  consumed by the next declaration macro (plus a scoped block form); never sticky;
  inline options win. Spelled **`options`** by anyone who prefers it, and every
  error about a piece of paperwork uses the word its author wrote. The options it
  carries for an `enact` or `transact` merge with the inline ones before they are
  read, so `given:` docketed beside an inline `from:` is refused as the same
  option written twice.
  [ADR-0007](adr/0007-the-mediation-convention.md)

## Composition

- **Excursion / `excurse`** — driving a sub-journey through the parent's own outfit,
  strictly, with listeners notified. Class form defers construction past a
  provisioner consult under a **synthesized name** (demodulized, underscored class);
  the named form (`excurse(:name) { … }`) is an ordinary need whose block defers
  construction, and is the form for a child whose class is a drive-time decision.
  [ADR-0012](adr/0012-excursions.md)
- **`excursion` (the macro) / driver** — a declared, named way to drive a child, plus
  the method that does it. Over a class, or over a **promoted body** (`excursion def
  name!`, or the block form), which generates a one-stage journey named on the
  declaring class. An argument-free call is a **single-occupant slot** that fills
  `@name` and rejoins rather than re-running; an argument-bearing one gets a fresh
  child per call. [ADR-0012](adr/0012-excursions.md)
- **`journey { … }`** — a constructor yielding an anonymous journey class, at class
  and instance level; naming it (`journey(:name) { … }`) `const_set`s it on the
  declaring class and is what keeps an inline child substitutable in a spec. The rung
  between a promoted body and a file of its own. [ADR-0012](adr/0012-excursions.md)
- **Held child** — a child its parent assigns to a by-value snapshot member before
  driving it, hands its non-member inputs through `rethread` on every drive, and
  doesn't drive once it arrived. A snag leaves it for the retry; it's written and
  checked only at its parent's boundaries. How a chapter leaves a long journey.
  [ADR-0045](adr/0045-a-chapter-leaves-as-a-held-excursion.md)
- **Seam finder** — `Journeys::SeamFinder`, which reads a window of a journey's stages
  for its inputs, product and the blockers to moving it into a child. Advice, never
  lint. [The seam finder](guide/advanced/13-decomposition.md#the-seam-finder)
- **Guide** — middleware for a single excursion: a journey wrapping another journey,
  built from a maker, engaged by an unclaimed keyword (`retries: 3`). Governs the
  excursion that engaged it and nothing below. [ADR-0015](adr/0015-guides.md)
- **Condition strategy / `on_error:`** — the owner's interpretation of a child's
  trouble: `:propagate` (default) or `:return` (trouble as a pattern-matchable
  value); a block on the call is the anonymous spelling. Every rung of the default
  ladder is the owner's declaration. [ADR-0014](adr/0014-a-childs-trouble-is-the-owners-to-interpret.md)
- **`ChildFailed` / `Trouble` / `Muster`** — a failed child's exception into the
  owner's stage body / one child's trouble as a value
  (`{child:, reason:, failed:, snagged:}`) / a rejoin's roll-call
  (`{arrived:, troubled:}`, troubled made of Troubles). Troubles are flight-only.
  [ADR-0014](adr/0014-a-childs-trouble-is-the-owners-to-interpret.md)
- **Detachment / `detach` / `rejoin`** — splitting the party: N children in flight,
  all awaited. `detach` returns an undriven child; `rejoin` takes the outcome;
  concurrency is the outfit's business; trouble is taken at `rejoin`.
  [ADR-0017](adr/0017-detachments.md)
- **Relay / `relay`** — a tail call between journeys: hand the remaining work to
  the **next leg** and never return. Provisional until the stage commits; fresh log,
  ledger reachable through `journey_previous_leg`. A durable run stores the class and
  id of its next leg, so a run loaded after its relay stage finds the leg again.
  A **leg** is one journey of a relay; `journey_last_leg` is the end of the chain. [ADR-0016](adr/0016-relay.md)
- **Journey tree / stack / `Children`** — a parent's children, recursively, are a
  tree (the live `Children` register records what exists); the chain currently being
  driven is only its rightmost path. [ADR-0018](adr/0018-the-tree-walk-belongs-to-the-outfit.md)

## The outfit and its scopes

- **Outfit** — the whole execution bundle: conveyance, provisioner, companions,
  enactor, launch strategy, condition strategy, listeners, courier, concierge,
  minter. A frozen value, **derived (`with`), never manufactured**; choices fix at
  derivation, scopes are shared by reference; the verbs do the deriving.
  [ADR-0013](adr/0013-outfits-are-derived-never-manufactured.md)
- **`companions`** — the outfit's choice that answers companions; the protocol is
  `companions[:name]`, so a Hash qualifies, and `nil` or unset means unanswered.
  Production outfits carry `NullCompanions`, which answer nothing, so every
  companion runs its block; only a test harness or an evaluation harness (a
  fixed set of sample episodes) fills the slot.
  [ADR-0037](adr/0037-needs-are-facts-companions-are-how-they-are-answered.md)
- **Minter** — the outfit's scope that names each fresh ask: `mint(name)` returns
  the instance `need_fresh` resolves under. The null kit carries a `UuidMinter`
  (a random UUID, derived from nothing); `with(minter:)` gives a subtree its own
  count. [ADR-0038](adr/0038-instance-identity-and-freshness.md)
- **Ambient outfit** — the always-present bottom rung: a process-wide null-kitted
  seed plus a fiber-local layer scoped by `Journeys.outfitted`. Falling back is
  inheritance; manufacturing is erasure. [ADR-0013](adr/0013-outfits-are-derived-never-manufactured.md)
- **Fiber outfit** — `Journeys.fiber_outfit`: a conveyance/concierge pair running
  every drive as a **guest** of one reactor desk (the **lobby**); suspends only at
  stage boundaries; unwinds to the inline resting state when it cannot progress.
  [ADR-0021](adr/0021-the-fiber-outfit.md)
- **Launch strategy** — where/when a run starts: inline, or enqueue
  a host's `JourneyJob` via `.launch`. Never a bespoke job class. A strategy
  either arranges for the run or raises `Journeys::LaunchRefused`; answering falsely
  and leaving the caller to notice is how a saved run goes undriven while the user
  is told it began. Resolved most specific first: the journey's own
  `launch_strategy=`, then the outfit in effect, then
  `Journeys.default_launch_strategy` — the process-wide seed a host sets once at
  boot. The outfit is the *scoped* rung, and the one a request, a job or an
  example should reach for; the seed is deliberately global and named for it.
  [ADR-0010](adr/0010-persistence-is-an-observation.md)

## Mail

- **Mail** — journeys talking to each other: addressed, matched (`===`), and
  **freight** (`Ractor.shareable?`, enforced under every outfit). The payload is the
  message; there is no envelope. [ADR-0019](adr/0019-mail.md)
- **`post` / `receive`** — fire-and-forget send to a handle (returns `nil`, never
  blocks) / take the mail a journey declared an interest in; unfulfilled, it parks
  on a mail-shaped wake. Inline and declared (`stage receive def name!(mail)`)
  forms. [ADR-0019](adr/0019-mail.md)
- **`Journeys::Handle`** — the opaque token naming a journey for delivery; grants
  exactly one right — to post. Flight-only. [ADR-0019](adr/0019-mail.md)
- **Courier** — the outfit's mail component: mints handles, accepts posts, holds the
  unclaimed, hands over what matches. A scope; replacing it at a derivation draws a
  **postal boundary**. **Deputize** is its bookkeeping for the excursion chain
  claiming a blocked ancestor's mail; **unclaimed mail** (held for a journey that is
  over) is announced, never silently dropped. [ADR-0019](adr/0019-mail.md)
- **Step cap** — the strict test-mode diagnostic that turns an accidental stage loop
  into `StepCapExceeded` carrying the log's tail, instead of a hung spec.
  [ADR-0019](adr/0019-mail.md)

## Waiting

- **`wait`** — the gate: passes when the wake is due, parks when it is not; retry is
  stage re-entrancy. Every form spells its condition with a preposition, and
  `waiting_on` is the reader that answers in the same word.
  [ADR-0020](adr/0020-waits.md)
- **Wakes by name** — an unclaimed keyword names a wake and its value is that wake's
  one argument (`wait for: 5.minutes`, `wait mail: Confirmation`, `wait quota: user`),
  resolved through the registry then by convention. `on:` takes a wake already built,
  in practice a composite. Exactly one condition, or it raises.
  [ADR-0020](adr/0020-waits.md)
- **`Wake`** — a readiness condition: `Wake.at`, `Wake.after`, `Wake.readable` /
  `writable`, `Wake.mail`, composed with `|`. `due?(now:)` is the poll floor;
  `offer(desk)` is what an outfit could block on. A class answering `for_journey`
  owns its own construction, which is how a mail wake gets a courier and a handle no
  call site named. No `Wake.all`; a timeout is a wake composed in, never a modifier.
  [ADR-0020](adr/0020-waits.md)
- **Concierge** — the outfit's waiting component: one clock (`now`) and
  `attend(wait) → :proceed | :parked | :stuck`. It can cause a step and never
  writes a register. Its `now` answers "is this wake due?"; a journey that wants the
  time [asks a need](guide/from-scratch/06-waiting-and-snapshots.md). The `TestConcierge` and
  `TestFiberConcierge` judge wakes by a `VirtualClock` they are handed, never one
  of their own making.
  [ADR-0020](adr/0020-waits.md), [ADR-0040](adr/0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md)
- **Stuck** — a park nothing present can satisfy or wait out; a rejoin round of
  stuck members is a deterministic deadlock report. [ADR-0020](adr/0020-waits.md)
- **Anchor rule** — a relative wake resolves once, at its first park; re-entry
  matching the same `wake_key` reuses the resolved `wake_at`, so backoffs never
  slide. One relative wake per stage. [ADR-0020](adr/0020-waits.md)

## State across boundaries

- **Snapshot** — the frozen, detached capture of resumable state: four registers
  plus declared members; `Class.from_snapshot` rehydrates a fresh instance. *State
  round-trips, control re-derives.* [ADR-0008](adr/0008-snapshots.md)
- **Waypoint** — a named, literal starting state: declared members (and, for a
  `Journeys::Durable` class, fields) parked at a stage through `park`, standing in for
  state a walk would otherwise have to reach on its own. A durable class parks
  through its haven. Backs a travelog's own
  `declare_snapshot` and a persisted journey's own rehydration.
  [ADR-0028](adr/0028-a-starting-state-is-earned-by-walking.md)
- **`snapshot` (macro)** — declares which ivars round-trip, with per-member options:
  an Archetype (or Class / `[Class]` sugar), `capture:`/`restore:` lambdas, or
  `persist: false` for content that must never reach a column.
  [ADR-0008](adr/0008-snapshots.md)
- **Field** — durable state a `Journeys::Durable` class declares with `field`: what
  the world needs to know after the run (who it was for, what it cost, what it did),
  as against a snapshot member, which is what the run needs to resume. A field has a
  default, may be `required:`, and carries metadata: `ending: :clear` (the framework's
  own — cleared at every ending, masked when shown), and whatever keys the haven
  persisting its class reads. Declared once, on the declaring journey. Guide ch. 14;
  [ADR-0034](adr/0034-a-journey-is-durable-where-its-class-has-a-haven.md)
- **Erasure** — a retention model a host can build on the haven: stripping a stored run of what
  identifies a person or carries private content while keeping the rest.
  `ErasingHaven`, the `:erasure` capability, reads each field's
  `erasure: :owner | :anonymize | :clear | :keep` over whatever haven stores the runs,
  and `erase` turns those fates into a `redact` by the haven below. The framework itself
  declares no retention model. Guide ch. 14;
  [ADR-0034](adr/0034-a-journey-is-durable-where-its-class-has-a-haven.md)
- **Durable journey / `Journeys::Durable`** — a journey that outlives the process it
  runs in. `Journeys::Durable` is the layer-neutral, Rails-free include: it declares
  fields beside its members, is built with `new`, restored by identity with `find`, and
  answers no queries. `Podhost::ActiveModelJourney` adds GlobalID and ActiveModel
  naming. A durable run is held by identity: a parent keeps a durable child's id, never
  the child itself. Row mode — where the journey is its own row — is not supported.
  [ADR-0033](adr/0033-a-durable-journey-is-persisted-by-a-mapping-to-its-row-or-record.md)
- **Record class / `stored`** — the ActiveRecord class a durable journey's rows belong to
  (`EpisodeImport::Record`), which names the journey it persists and answers every query
  over stored runs; the journey answers none. A host asks through the journey's query
  object, `EpisodeImport.stored`, whose relations are rows and whose `find` restores the
  run within its scope. [ADR-0035](adr/0035-the-activerecord-haven.md)
- **Mapping / declaring journey** — what persists a durable journey: a mapping, written
  once per data-access layer, that moves the journey's state to and from a database row
  or record (or the equivalent) without the journey ever being the layer's object. The
  **declaring journey** is the first durable class in a family; its subclasses share
  its identity and its storage.
  [ADR-0033](adr/0033-a-durable-journey-is-persisted-by-a-mapping-to-its-row-or-record.md)
- **Haven / `HavenRegistry`** — a haven is the mapping for one data-access layer:
  it writes a run, restores it, and classifies what its storage refuses. Which haven
  persists which class is registered once for the deployment in `Journeys.havens`, by
  class name; a durable class with none raises `NoHaven`, a configuration error. A
  journey keeps its own account in one haven; every other store it touches is a need or
  an enactment. A haven is composed by decoration — a `DelegateClass(Journeys::Haven)`
  taking the haven below as `haven:` — and a deployment registers the result; the
  framework asks it for a capability by name (`feature(:erasure)`). `MemoryHaven` is
  the `:ephemeral` capability, standing in for storage in specs and scripts.
  [ADR-0034](adr/0034-a-journey-is-durable-where-its-class-has-a-haven.md)
- **Lodging** — what a haven issues for one run, holding what is worth keeping next to
  it (the layer's object for its row, a lock version); a haven with nothing to keep is
  its own lodging. The journey's scribe writes through it. Not a **guest**: a guest is
  one drive on a fiber and checks out when the drive ends; a lodging is the journey's
  and outlives every drive.
  [ADR-0034](adr/0034-a-journey-is-durable-where-its-class-has-a-haven.md)
- **`snapshot_version` / `snapshot_upcast`** — the schema-versioning pair: stamp
  every capture, bridge gaps with single-step upcasters, raise
  `SnapshotVersionMismatch` rather than guess. [ADR-0009](adr/0009-snapshot-schema-versioning.md)
- **Archetype** — the slot-appropriateness abstraction: `===` is the floor, with
  optional `#example` and `#to_data`/`#from_data`; `Archetype.for` resolves through
  an ordered chain ending at `Verbatim`. [ADR-0024](adr/0024-archetypes.md)
- **Store / `PersistenceListener`** — durability as observation: the listener a
  durable journey installs projects its state through its haven's lodging at outcome
  events; registers map to ordinary columns; member columns drop at arrival and
  abandonment. `StoreError` / `StaleStoreError` / `FaultyRecordError` classify refused
  writes and reads: the store, a lost race, one row.
  [ADR-0010](adr/0010-persistence-is-an-observation.md)
- **Visitor / tree walk** — the whole-tree operation, requested of the outfit: one
  callback per kind of element, node-offers-visitor-chooses for durable children,
  boundary-only when snapshotting, addresses from declarations.
  [ADR-0018](adr/0018-the-tree-walk-belongs-to-the-outfit.md)

## Observation

- **Listener** — any callable `listener.call(event, journey, **payload)`, notified
  after the fact across three additive scopes (outfit, per-journey, per-drive), read
  live. Describes, never decides; a broken one is isolated, and its defect costs a
  counted incident and nothing else.
  [ADR-0011](adr/0011-listeners-describe-never-decide.md)
- **Scribe** — the one listener whose failure is the run's: the persistence listener
  a durable journey hands to its audience. Notified ahead of every observer, so
  a boundary is durable before anyone is told about it; a `StoreError` passes through
  unwrapped and anything else it raises is a `ListenerError`.
  [ADR-0011](adr/0011-listeners-describe-never-decide.md)
  [ADR-0010](adr/0010-persistence-is-an-observation.md)
- **`TelemetryListener`** — the standard ambient listener mapping machinery events
  onto an injected telemetry adapter, configured by elision (`muted_stages:`,
  `redacted_keys:` — default `[:error]` — `level_threshold:`).
  [ADR-0011](adr/0011-listeners-describe-never-decide.md)
- **`QuarantinedListener`** — the isolation every observer is notified through:
  rescue, report through the standard funnel, carry on, with an optional wall-clock
  cap a host names for a listener that hangs. The report survives its own reporting,
  and carries **references** rather than objects.
  [ADR-0011](adr/0011-listeners-describe-never-decide.md)
- **`Quarantinable`** — what a quarantine may swallow, asked by the wrapper and the
  report alike. Inside: what a listener can break on by itself, a `StandardError`, a
  `ScriptError`, or a `SystemStackError`. Outside: what says the process was asked to
  stop — a signal, a `SystemExit`, a worker's shutdown, anything a host raises out of
  `Exception` directly — and the whole `StageError` family with them.
  [ADR-0011](adr/0011-listeners-describe-never-decide.md)
- **Root in flight** — the first journey whose stage is running on this fiber:
  the run a drive belongs to. Every telemetry event emitted under it carries the
  root's join key as `root_journey:` / `root_journey_id:`, the root's own events
  included. A property of the drive, never stored on a child.
  [ADR-0032](adr/0032-the-root-of-a-drive-is-named-on-every-event-it-causes.md)
- **Join key** — the one spelling for "which run": `journey_identity`, a class label
  under `journey:` plus, from the store concretization, the row id under
  `journey_id:`. Every telemetry event about a run carries it and so does every
  report naming one, so an incident and a run's event trail meet on it.
  `Journeys.identity_of` reads it on a path that must not raise, and
  `Journeys.run_label` renders the same identity as `Klass#id` for a message.
  Identity without position: the cursor belongs to the reference below, since after
  a commit it names the next stage rather than the stage an event was about.
  (Before 2026-09 the row id was `id:` in the reference hash, an event's only
  answer to "which run" was `source:`, `journey_class:` or `run_class:`, and
  `journey_reference` — not `journey_identity` — was the method a concretization
  overrode.)
- **Reference** — what a journey, a listener or a trouble value says about itself
  where it is not the subject: `journey_reference` is registers only (the join key
  plus the cursor), `Journeys.listener_reference` is a
  class and a source location, and `Journeys.trouble_reference` names a published
  reason and gives everything else only its type. Never members, never prose — a run
  in flight is holding the transcript it read, and a provider's refusal can quote it.
  All three name a class through `Journeys.class_label`, the shared primitive
  underneath them: a String that is the same in every process and never a memory
  address, where an anonymous class answers with its family and the site its body
  was written at. A grouping key, never a resolvable constant name.
  [ADR-0011](adr/0011-listeners-describe-never-decide.md),
  [ADR-0003](adr/0003-terminality-is-declared.md)

## Testing: `Journeys::TestBench`

The travelogs design landed in full ([ADR-0028](adr/0028-a-starting-state-is-earned-by-walking.md));
every journey class's spec is written against these terms. The class once named **Walk**
is now **Scout** ([ADR-0030](adr/0030-a-scout-starts-isolated.md)): the open question of
whether "walk" was the right word settled on the noun changing and the verb staying —
a scout still walks a travelog to a checkpoint. See [questions.md](questions.md) for the
full argument.

- **TestBench** — the one test outfit a journey class's stories are told against: a
  provisioner (the ladder, below), an intercepting enactor, a fresh courier, the
  spec clock, and a journal — derived from the ambient outfit, never built from nothing.
  Usable from a REPL, a rake task, or any test framework; no RSpec, no Rails constant
  named at load time. [ADR-0028](adr/0028-a-starting-state-is-earned-by-walking.md),
  [ADR-0013](adr/0013-outfits-are-derived-never-manufactured.md),
  [ADR-0023](adr/0023-the-framework-host-boundary.md)
- **Provisioner (the ladder)** — a need's resolution order, one rung at a time, each the
  last resort of the one before it: **passthrough** (the opened seam's own production
  default, credited to the sweep), **provided** (a `provide` written in this example),
  **travelog** (a `provide` written in the travelog body being replayed), **registry** (a
  `provide` written at group scope — nearest enclosing group first, then the file's and
  spec support's standing layers), **default** (the class's own block, requiring the
  scout still integrated), **archetype** (a slot-appropriate value built from the need's
  declared shape), **stand-in** (a recording null). Each rung journals which one
  answered, under the address asked. Within the provided, travelog and registry rungs
  an address's own provision answers before its name's, which serves every instance;
  scope still comes first, so an example's name-level provision beats a travelog
  body's provision for one instance. Passthrough, the default and the archetype are a
  name's, and serve every instance alike.
  [ADR-0028](adr/0028-a-starting-state-is-earned-by-walking.md),
  [ADR-0030](adr/0030-a-scout-starts-isolated.md)
- **Provide** — one verb, three scopes: example, travelog body, group. Nearest wins — an
  example's provision outranks a travelog's, which outranks the group's, and any of them
  outranks the need's own default. `provide(:x) { … }` answers every instance of `:x`;
  `provide(:x, id) { … }` answers the one address `x[id]`; a Symbol id is a String
  instance, so `provide(:x, :b)` answers `x["b"]`. Scope comes first, then, within
  a scope, an address before its name: an example's `provide(:x)` beats a travelog's
  `provide(:x, 3)`, and within the example `provide(:x, 3)` beats `provide(:x)` for
  `x[3]`. At group scope the name-level form additionally defines the name as a `let`,
  so the spec body reads the same value the journey does; the address form defines no
  `let`, takes a literal instance, and runs its block once per example.
  [ADR-0028](adr/0028-a-starting-state-is-earned-by-walking.md),
  [ADR-0038](adr/0038-instance-identity-and-freshness.md),
  [Testing guide](guide/from-scratch/03-needs-companions-and-the-bench.md)
- **Given** — one verb, three scopes for the constructor keywords a journey under test
  is built from (not the `given:` option on `enact` and `transact`): a group's
  `given { { … } }`, a travelog body's `given key: value`, and
  a call's `retrace(given: { … })` or `walk(:stage, given: { … })`. Nearest wins: call
  over body over group, the group's defaults being the retracing example's group chain,
  nested over enclosing. Each merge is shallow, so a nested value is replaced whole. A group's `given` defines the subject,
  `described_class.new(**defaults)`, and never stands beside an explicit `subject`.
  Identity and input only: a collaborator is accompanied.
  [ADR-0037](adr/0037-needs-are-facts-companions-are-how-they-are-answered.md),
  [Testing guide](guide/from-scratch/03-needs-companions-and-the-bench.md)
- **`accompany`** — `provide`'s counterpart for companions, in the same three scopes and
  the same precedence: example, travelog body, group, then the standing companions an
  application registers with `bench.companion` in `JourneyTestBenchSupport.configure`.
  A factory is called once per scout with no arguments, so the fake a spec reads is the
  one the journey travels with. An isolated scout with nothing answering raises
  `UnmetCompanion`; the declared default runs on an integrated scout, or for a single
  read under a passed-through need's default. An unread example or travelog `accompany` is the
  `accompany_unread` finding.
  [ADR-0037](adr/0037-needs-are-facts-companions-are-how-they-are-answered.md),
  [Testing guide](guide/from-scratch/03-needs-companions-and-the-bench.md)
- **Registry** — the bench's standing answers for well-known need names, layered
  (`child`) so a file or group shadows what an application registered through
  `JourneyTestBenchSupport.configure`; an address resolves in the nearest layer that
  registers it or its name, memoized per scout and per address asked, so a bare ask
  and an instanced one get separate values. A minted ask is never memoized. A
  group-scope `provide` is what writes a layer; the example's own provisions answer
  ahead of every layer in this chain, registry included.
  [ADR-0028](adr/0028-a-starting-state-is-earned-by-walking.md)
- **Stand-in** — a recording null the ladder's last rung answers with: truthy, accepts
  any message, journals the first one and every one after. Every ask gets its own, so
  two instances of one need are two stand-ins, each printed by its address
  (`#<StandIn answer[2]>`). Resolved but never messaged is not a finding — nothing was
  hand-waved until somebody asked. Not to be confused with **Provide**, above: a
  stand-in answers because nothing did, where `provide` answers on purpose.
  [ADR-0028](adr/0028-a-starting-state-is-earned-by-walking.md)
- **Journal** — one ordered record of everything that crossed a scout's seams, one
  **crossing** each: its kind, its key (always a name), the instance an instanced ask
  or handover named, the rung that answered, the stage, the payload. A crossing
  prints as `name[instance]`, as in the failure appendix's `need:answer[2]` and
  `enactment:store_canonical_item[4711]`. Read back by key, a
  bare name matches every instance and an instanced address matches that one. Read by
  matchers, by the failure appendix, and by the sweep; holds values but is never
  written to a file — the sweep takes only names and keys from it, never an instance.
  [ADR-0028](adr/0028-a-starting-state-is-earned-by-walking.md),
  [ADR-0038](adr/0038-instance-identity-and-freshness.md)
- **Travelog** — a named story of one walk of a journey class: what it provides, where it
  traverses to, and the checkpoints it lays down. May branch from another travelog at a
  stage or a checkpoint it lays down (`from:`, `at:`), or declare a literal snapshot for
  a starting state no walk reaches. Builds its own subject with `start`, or starts the
  group's `subject`. Visible, like a `let`, in the group that declares it and the groups
  nested in it; `:default` is the class's own.
  [ADR-0028](adr/0028-a-starting-state-is-earned-by-walking.md)
- **Checkpoint** — a named point inside a travelog, earned by walking to it. Every stage
  lays down an implicit one named for the stage it lands on, reached only when the
  journey stands on it unsnagged; an explicit name cannot duplicate a stage name or
  `:finished`. Addressed through its travelog, so two travelogs may lay down the same
  name.
  [ADR-0028](adr/0028-a-starting-state-is-earned-by-walking.md)
- **Retrace** — replay a travelog's chain to a named checkpoint or stage and hand back
  the scout standing there, isolated, so the target stage itself runs under
  interception. A bare retrace with no target walks the whole travelog isolated, recording
  a trial for every stage it concludes like any replay; only `integrated: true` runs the
  replay for real, and an integrated replay records none. Failing to reach the
  target is `TestBench::RetraceFailed`, the harness's own verdict, never seen by a
  journey. [ADR-0028](adr/0028-a-starting-state-is-earned-by-walking.md),
  [ADR-0030](adr/0030-a-scout-starts-isolated.md)
- **Trial** — a stage run with the scout isolated, the unit the sweep credits toward "this
  stage was proven." Nothing an integrated retrace or a bare traversal does earns one.
  [ADR-0028](adr/0028-a-starting-state-is-earned-by-walking.md),
  [ADR-0030](adr/0030-a-scout-starts-isolated.md)
- **Scout** — a journey wearing bench kit, with its own journal and overrides; owner of
  the verbs `start`, `provide`, `provide_fresh`, `accompany`, `can`, `passthrough`,
  `fail_at`, `post`, `elapse`, `meanwhile`, `traverse`, `continue`, `checkpoint`,
  `reload`, `crash_in`, `isolate!`, `integrate!`. `can` answers a bare or class-form
  excursion without driving the child; `fail_at` makes a crossing raise a scripted
  error the next time the journey crosses it; `meanwhile` runs a block where the scout
  stands, journaled as the world changing between trials; `crash_in` kills the process
  running a durable journey parked on a stage, and the crash's `resume` finds the run
  again from its row.
  Named `Walk` until [ADR-0030](adr/0030-a-scout-starts-isolated.md) renamed it: the
  class is what is sent out isolated and asked, by name, to bring back real contact,
  which "scout" says and "walk" didn't — the verb form survives ("a scout walks a
  travelog to a checkpoint"). Holds its own `SequentialMinter`, so its fresh asks are
  numbered 1, 2, 3, … per name for as long as it lives, through a reload or a crash's
  resume.
  *Alternatives considered for the noun:* leg (the name for the journey a relay hands
  over to — see Relay), trip.
  [ADR-0028](adr/0028-a-starting-state-is-earned-by-walking.md),
  [ADR-0030](adr/0030-a-scout-starts-isolated.md),
  [ADR-0038](adr/0038-instance-identity-and-freshness.md)
- **Standing outfit** — the kit a bare journey (one no scout of an example ever
  retraces) wears: provisions that raise on anything left unprovided, an enactor that
  intercepts everything, the spec clock, and a `SequentialMinter` of its own for each
  example, so a bare traversal's fresh asks count from 1 in every example. The same
  bench a scout derives from, not a separate mechanism.
  [ADR-0028](adr/0028-a-starting-state-is-earned-by-walking.md)
- **Spec clock (`clock`)** — the one `VirtualClock` a bench holds, read as `clock` in
  an example, its hooks and its travelog bodies. Every scout's concierge and the
  standing outfit's judge wakes by it, so a second `retrace` and a bare traversal read
  the instant the first scout did. Only `elapse` moves it — `elapse(30)` or
  `elapse(to: t)`, earlier or later — before any `retrace` as readily as after. A
  child wearing its own outfit has its own clock, which `elapse` does not move. The
  bench binds `Journeys.clock` to it. A journey example never moves process time: the
  bench refuses `travel_to`, `travel` and `freeze_time`.
  [ADR-0040](adr/0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md)
- **Epoch** — `VirtualClock::EPOCH`, `Time.utc(2000, 1, 1)`: where the spec clock
  starts. Plainly fake, so a spec that forgot to state its time shows it at once; a
  spec that cares says `elapse(to: t)`. A plain `Time`, since `lib/journey` is
  Rails-free. [ADR-0040](adr/0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md)
- **`provide_fresh`** — a provision for every ask of a fresh need:
  `provide_fresh(:time_checked) { clock.now }` runs its block at each fresh ask and keeps
  no answer, handing it the minted instance only when it takes a positional parameter.
  Written in an example, a travelog body or a group; at group level it runs in the
  asking example and defines no `let`. `provide(:x, n)` still pins the nth ask. A need
  asked once per address refuses it: `ArgumentError` at the call when its class
  declares it so, and `TestBench::ProvisionRefused` at an ask whose address is not
  minted. A block answering nil is refused at the ask.
  [ADR-0040](adr/0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md)
- **`ticks(from:, every:)`** — a `TestBench::Ticks` series for `provide_fresh`: `from`
  at the first fresh ask, and `every` more at each one after,
  `provide_fresh(:time_checked, &ticks(from: t, every: 300))`. It reads the minted
  instance, so it counts per scout and per name, and a retry takes the next tick.
  [ADR-0040](adr/0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md)
- **Sweep** — the accounting pass over the whole atlas of journey classes: every stage
  with no trial, every need/enactment/excursion never passed through, every journey
  with no full walk to `:finished`. Report mode by default;
  `JOURNEY_SWEEP=strict` (opt-in) turns a finding into a failure.
  [ADR-0028](adr/0028-a-starting-state-is-earned-by-walking.md)
- **Passthrough** — opening a named seam so its production default runs for real,
  credited by the sweep as a passed-through edge; every seam not named on that trial stays
  intercepted. The group macro names one; a `passthrough:` tag may list several, and
  the passthrough guarantee holds each to falling through. [ADR-0028](adr/0028-a-starting-state-is-earned-by-walking.md)

## Where behaviour goes

The vocabulary for deciding which concept a piece of behaviour belongs to, and what kind
of object models it: a journey for a process concept, a value or other plain object for
the rest. Taught in [chapter 13 of the advanced part](guide/advanced/13-decomposition.md#what-stays-a-plain-object).

- **Concept extraction** — making a thing that can be named and explained alone into a
  class whose instance *is* that thing, constructed and then used (`PrivacyDigest.new(value)`
  is the digest: it reads as its hex and compares by value), rather than a function or a
  verb-named class. A process concept is extracted the same way, and its object is a
  journey. The name a result is assigned to (`salvaged`, `overdue`) is often a concept without a class.
  [ADR-0042](adr/0042-a-journey-is-the-object-for-a-process.md)
- **A value constructs itself** — a value's constructors are its own class methods
  (`FeedbackStats.over(window)`); no separate builder class
  or function exists only to compute it.
  [ADR-0042](adr/0042-a-journey-is-the-object-for-a-process.md)
- **Named constructor** — a class method that returns an instance: `.of`, `.for`, `.to`,
  `.over`, `.collect`. One that answers a String, a Hash or a count is a function wearing
  a constructor's name. [ADR-0042](adr/0042-a-journey-is-the-object-for-a-process.md)
- **Function / procedure** — a function does not touch the world: it reads only its
  input and answers. A procedure touches the world (a port, a store, the database, the clock, `ENV`, the
  network, telemetry). A procedure decomposed into steps is a process concept, and the
  object that models a process is a journey. [ADR-0001](adr/0001-a-process-is-a-journey.md),
  [ADR-0042](adr/0042-a-journey-is-the-object-for-a-process.md)
- **Service object** — a function or procedure in class clothing: a thin object built
  and sent one message in the same expression (`Foo.new(x).call`), or a class-level
  `self.call`. Not written here. This repository's lint also flags a sole method that
  restates the class name (`PrivacyDigest#digest`).
  [ADR-0042](adr/0042-a-journey-is-the-object-for-a-process.md)
- **Pluggable policy** — an algorithm or policy object built in one place (passed in, or
  a default argument) and called through `.call` somewhere else, on whatever arrived. The
  place `.call` belongs. A procedure is a journey however it is passed around.
  [ADR-0042](adr/0042-a-journey-is-the-object-for-a-process.md)
- **Method object** — one public method (often `call`) over private helpers that
  decompose the work for legibility. Acceptable when it is a function; a method object
  that touches the world is a journey candidate.
  [ADR-0042](adr/0042-a-journey-is-the-object-for-a-process.md)

## Words on trial

Vocabulary in use by a design that is sketched but not accepted. Each entry names the
alternatives still in play, so a later session can reopen the choice with the field in
view rather than from memory. An entry moves up into the sections above when its design
lands; the alternatives it beat stay noted there.

Nothing is currently filed here. The travelogs design that occupied this section landed
in full and moved up into "Testing: `Journeys::TestBench`" above. One of its words —
Walk — was flagged there as still open; it settled as **Scout**
([ADR-0030](adr/0030-a-scout-starts-isolated.md)).

## Words on the shelf

Good words nobody has claimed. Taken from here, not invented twice.

- **supply** — a more journey-shaped verb than `provide`, noted the day `provide` was
  questioned and set aside for another ticket.
- **provide_default** — the second group-scope verb considered when `stand_in` was folded
  into `provide`, for if group scope and example/travelog scope ever needed telling apart
  by name. Rejected: it would rebuild the exact two-verbs-at-one-scope confusion the
  unification was for.
- **guidebook**, **logbook** — a book of described trips, and a record of a voyage.
  Considered for the collection of travelogs before the collection stopped needing a
  name; either fits something.
- **board** — to get on before setting out; considered for a travelog's first-line verb,
  where `start` was chosen.
- **blaze**, **flare**, **bulletin** — floated for a journey-owned domain-telemetry verb,
  should one ever land; the question is open in [questions.md](questions.md).
- **passage**, **route**, **path**, **chronicle**, **recount**, **rig**,
  **gazetteer**, **milestone**, **understudy**, **placeholder**, **quartermaster** — each
  considered for a concept above and not chosen; each still fits something.
