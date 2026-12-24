# 11. Outfits: the execution bundle — and the fiber outfit

Every seam a journey runs through — conveyance, provisioner, companions,
enactor, launch strategy, condition strategy, listeners, courier, concierge,
minter — lives on an **outfit**: a frozen value, always present, **derived rather than
manufactured** ([ADR-0013](../adr/0013-outfits-are-derived-never-manufactured.md)).

## The everyday moves

You rarely touch an outfit object. Name what you want changed on the verb, and the
verb derives:

```ruby
run.traverse(provisioner: fakes, enactor: recorder)   # this drive's kit
excurse(FeedReconciliation, conveyance: :inline)          # a Symbol names a registered conveyance
```

Reaching for the object is the rare, deliberate case — a program top, or a
request/job boundary kitting out a whole subtree:

```ruby
outfit = Journeys::Journey.ambient_outfit.with(on_error: :return, enactor: recorder)
Journeys::Journey.outfitted(outfit) { run.traverse }
```

## The three rules

- **Derive, never manufacture.** `Outfit.new` from nothing silently answers
  "nothing" to every decision the app already made — condition strategy, listeners,
  quarantine — and reads as a deliberate answer. `with` on the outfit in hand is
  the move, and the verbs do it for you. There is always an outfit in effect:
  `journey_outfit` bottoms out at the ambient one (a process-wide null-kitted seed
  the host configures at boot, plus a fiber-local layer `Journey.outfitted`
  scopes), so a bare `Journey.new.traverse` inherits ambient decisions.
- **Choices are fixed, scopes are shared.** Conveyance, provisioner, companions,
  enactor, launch, and condition strategy fix at derivation. The listener list,
  the courier, the concierge, and the minter are live tree-spanning state shared
  by reference — appending a listener above reaches every descendant; replacing
  the courier at a derivation draws a postal boundary; replacing the concierge
  gives a subtree its own clock; replacing the minter gives a subtree its own
  count of fresh asks.
- **Nothing is cached.** Every read goes through the outfit at the moment of use.
  A companion is the exception a journey holds once read: it resolves through
  the outfit on first read and stays for the life of the in-memory journey
  ([chapter 4](04-needs.md)).

### The minter

The minter names each fresh ask ([chapter 4](04-needs.md)): anything answering
`mint(name)` with an instance the address grammar accepts. The null kit carries a
`Journey::UuidMinter`, which mints a random v4 UUID derived from nothing — not the
name, and never episode data — so no retry, resume or other process is handed an
instance an earlier ask had. A minted instance the grammar refuses raises
`UnaddressableNeed`, and a minter that does not answer `mint` raises `StageError`.
A minter's own exception propagates as raised, and its message reaches the run's
error column, so a minter never raises with content.

A subtree takes its own count with `with(minter:)`, or a drive with
`traverse(minter:)`. A host wanting its own minter derives the seed in its
initializer, as for any other seam:

```ruby
Journey.default_outfit = Journey.default_outfit.with(minter: m)
```

The `companions` choice is answered only by a test harness, by an
evaluation harness such as the benchmark run, or by an adapter driving its own
private journey. The benchmark drives a production journey on collaborators
of its own outside the metered, subscription-checked factory; that is acceptable
because its input is vetted public-domain sample audio and nobody's quota is
spent. An adapter answers its private journey's companions with collaborators it
was itself constructed with, and never subscription, entitlement, or identity:
a transcription adapter drives each `Request` under `Journey.private_outfit`,
answering `gateway` and `retry_policy` from what it holds. The seed
a host configures at boot keeps `NullCompanions`, so every companion runs its
declared block; an outfit-supplied companion bypasses the application's service
surface and never stands in for subscription-checked authority.

Resolution ladder, most specific first: per-drive keyword → the journey's own
explicit setting → an outfit installed here → the class's declaration → ambient.
An app-wide policy is the *top-level outfit's* setting, inherited by descent — a
global's reach without a global's ambience.

Under the ambient outfit sits one process-wide seed per seam a host configures
once — `Journey.default_outfit`, `Journey.default_launch_strategy` — and those
are the only globals here. They are named `default_` for exactly that reason:
a seed and a scope sharing a name is how a spec ends up saving and restoring a
global where deriving an outfit would have scoped it. Anything narrower than the
whole process wants `outfitted`:

```ruby
Journeys::Journey.outfitted(
  Journeys::Journey.ambient_outfit.with(launch_strategy: refusing)
) { run.launch }
```

`ambient_outfit` is fiber-local, so that reaches this request and no other.

## The private outfit

A journey driven by an action with no journey in hand — an adapter's own, a haven's
own, or one a fact's default drives — wears `Journey.private_outfit`
([ADR-0012](../adr/0012-excursions.md)). It is derived from the ambient outfit, so
listeners, courier, minter and posture still reach the drive, but it drives inline
and answers every need and effect for real: no enclosing provisioner or enactor is
the action's to lend. Its own seams go in as keywords:

```ruby
Request.new(request:).traverse(outfit: Journey.private_outfit(companions: { gateway:, retry_policy: }))
```

## The fiber outfit

`Journey.fiber_outfit` derives an outfit whose drives run as fibers of one reactor
concierge — handed out as a pair, because it only works as one
([ADR-0021](../adr/0021-the-fiber-outfit.md)):

```ruby
Journeys::Journey.outfitted(Journeys::Journey.fiber_outfit) { run.traverse }
```

What changes is only *how the tree waits*: one clock and one `select` cover every
parked journey, so a party of five each waiting five minutes waits five, not
twenty-five; an owner blocked on a waiting child stays blocked instead of unwinding
and re-entering; a member parked on mail is freed by the sibling that posts it
inside the same rejoin round. Everything else — stages, registers, events, claims —
is identical to the inline loop by construction and by test: a guest suspends only
at a **stage boundary**, where the wait is already on the registers, so nothing
observable ever lives in a fiber; and when the desk can make no further progress it
**unwinds** to exactly the resting state the inline outfit would have produced.

**Write journeys the same way under either outfit.** That is the lockstep promise,
and it is checked rather than asserted.

## How it's tested

The `type: :journey` harness *is* outfit derivation: the bench's own standing outfit
([chapter 16](16-testing.md)) layers raise-on-unprovided provisions, a
`PassthroughEnactor`, and a `TestConcierge` over the ambient outfit around each
example — the same `with`/`outfitted` moves production uses, which is why nothing
needs stubbing. Framework equivalence between inline and fiber outfits
is pinned by the fiber specs; application journeys don't re-prove it.

```ruby
it "records effects without running them, via a derived outfit" do
  recorder = RecordingEnactor.new
  run.traverse(enactor: recorder)
  expect(recorder.manifest.map(&:name)).to include(:publish_feed)
end
```

## Pitfalls

| You wrote | Instead |
|---|---|
| `Journey::Outfit.null.with(...)` inside a running program | Derive from `Journey.ambient_outfit`, or name the change on the verb |
| A fiber-local global for an app-wide policy | The top-level outfit's slot, inherited by derivation |
| Passing a constructor kwarg named like a reserved outfit keyword through the class form | Reserved keywords win; build the child with the bare form |
| Journey code special-cased for the fiber outfit | Same stage bodies under every outfit — if they differ, that's a framework bug to report |
