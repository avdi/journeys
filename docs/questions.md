# Journeys — Open questions

Things worth deciding that nobody has decided. Earlier than a proposal: an entry here
has arguments each way and no shape yet. Each states the question in one sentence, the
arguments as far as anyone has taken them, what would settle it, and any names already
floated. Read this before reopening something that sounds familiar.

Lifecycle, the same as the [roadmap](roadmap.md)'s: when a question is settled it
becomes an ADR or a roadmap item and its entry moves into the Settled archive at the
bottom of this file; when it is dropped, the entry is deleted with the reason in the
commit message. Names floated for a thing that never lands go to the glossary's shelf,
so the words survive the question.

---

## Should a journey have its own way to emit domain telemetry?

**Today.** `emit("feed_reconciliation.started", level: :info)` inside a journey is the
host's `Podhost::Telemetry` mixin reaching `Podhost.telemetry` directly. That is
deliberate: telemetry is the host's concern, not the framework's, and ADR-0023 keeps
the framework core from naming a facade. Machinery events take a different road — the
outfit's listener list, where `TelemetryListener` applies redaction, a level threshold
and muted stages before forwarding to the same adapter.

**For a journey-owned verb** (a machinery event, say `:emitted`, forwarded by the
listener): one consistent path for everything a journey says about itself; redaction
and the threshold applied to domain events as they are to machinery events; scoping by
outfit derivation, like every other output a journey has; observable on the test bench
through the journal, with no facade override in the around-hook. ADR-0026's spirit: an
output crossing the boundary by name.

**Against.** Code migrated into journeys from older patterns will keep calling the
mixin regardless, so a second path does not retire the first and the framework gains an
opinion about telemetry it does not have today. The framework/host line is clean as it
stands; a host-side fix exists without moving it (`ActiveModelJourney` overriding
`emit` to notify, since it already includes both), so nothing forces the framework's
hand.

**Would settle it.** The redaction gap biting in production — a domain emit carrying
something the listener would have redacted. Or the bench's facade override producing a
wrong result. Or a third kind of journey-side output turning up that also wants the
listener road, at which point the pattern is the decision.

**Names floated,** if it lands and wants a word other than `emit`: `blaze`, `flare`,
`bulletin`. `dispatch` is thematically right but might be confusable with other programming 
uses. 

**Advisory opinion (2026-09-11).** No, not in the framework. None of the
settling conditions has fired, and the host-side override (`ActiveModelJourney#emit`
notifying the audience) gets every listed benefit — listener road, redaction, threshold,
journal observability — without the framework acquiring the opinion about telemetry
ADR-0023 deliberately withheld. Keep the verb `emit` in journey code; the override is
invisible to callers, which is the point. `blaze`/`flare`/`bulletin` would only be worth
spending if the framework itself owned the verb, and it shouldn't. Revisit only if the
audience proves unable to carry a host-defined event — then the gap is in `Audience`,
not in vocabulary.

*Raised 2026-09-10, in the travelogs design session.*

---

## Should the bench flag a read of a fake that only intercepted enactments would have written?

**Today.** Under `type: :journey` an enactment is filed and never run, so a companion
fake keeps exactly what the example's own setup stored. An assertion that reads that fake
back after the walk holds whatever the code does. The guide lists it as a pitfall.
Review is what catches it; nothing in the bench does.

**For a strict-diagnostic finding.** A finding would catch this mechanically, in the same
report that already names provisions nobody read and enactments nothing passed through.
The mistake looks like evidence, which is exactly the kind a reviewer misses.

**Against.** The bench doesn't know which fake an enactment writes to. An enactment's
body names its collaborators only by running, and it never runs. A read of a fake that
the setup also wrote, or that a passed-through enactment wrote, is legitimate, so a
finding keyed only on "this fake was read after an interception" would be noisy.

**Would settle it.** Companions ([ADR-0037](adr/0037-needs-are-facts-companions-are-how-they-are-answered.md))
give the bench a named handle per collaborator. If an enactment can declare the
companion it writes to, "this fake is written only by intercepted effects" becomes
knowable, and the finding can be exact rather than heuristic. Another assertion of this
shape surfacing in review would also raise the question's priority.

**Names floated, if it lands:** `intercepted_write_read`, as a finding beside `provision_unread`.

*Raised 2026-10-07, in the journey-testing review session.*

---

## Should `Address` say whether a domain id is a legal instance?

**Today.** [ADR-0038](adr/0038-instance-identity-and-freshness.md) admits a domain id as
an instance, but the grammar refuses some ids a host may choose: an all-digit String, an
empty one, one with whitespace or brackets. `CoverArtReview` asks each cover's
`:artwork_summary` by its CDN asset id, which is host-shaped, so
`Podhost::AssetIdentity` asks the grammar by rescuing `Need.coerce`'s
`ArgumentError` and names a refused id by its digest instead.

**For a framework predicate or conversion** (`Address.instance?(value)`, or
`Address.instance_for(domain_id)` answering the id or a digest): the next journey to
loop over host-shaped ids needs the same check, and a predicate states it without
control flow by exception. A conversion in the framework would give every such id one
spelling.

**Against.** One caller so far, and a digest is a policy (which hash, what prefix) the
framework has not needed to hold.

**Would settle it.** A second journey asking instanced needs by an id it does not mint.

*Raised 2026-10-17, while naming the cover art review's summary asks.*

---

## Should per-call excursions take instances?

**Today.** [ADR-0012](adr/0012-excursions.md) notes that `cover_check(a)` and
`cover_check(b)` are two children, and one `provide` cannot stand for both. Needs solve
the same problem with an address.

**For instances on excursions**: one addressing language for every crossing, and a
spec that cans each child by the item it is about.

**Against.** No journey has needed it yet, and an excursion's name already covers the
single-child case.

**Would settle it.** A journey whose spec must can two calls of one per-call
excursion differently.

*Raised 2026-10-19, from ADR-0038's deferred items.*

---

## Should passthrough open one excursion's seams only?

**Today.** `Scout#passthrough` opens a name on the scout's provisioner and enactor, and
an excursed child with none of its own takes the provisioner and enactor its parent was
given, so a
passed-through name opens at every depth of the walk. The bench's provisioner is asked
by address alone (`Provisioner#[]`), and whether a walk is integrated is the scout's
answer, not each journey's.

**For scoped passthrough** (floated: `passthrough excursion: :cover_art_review, deep:
true`): seam names repeat across journeys. `:completion` is a need of
`Samples::Transcription`, `Samples::TitleDrafting` and
`Samples::Reconciliation::Evaluation`, among others, so a walk that crossed two of them could
not open the seam for one and keep it shut for the other.

**Against.** The provisioner and enactor would need the asking journey's identity, and
integration a per-journey flag; no layer carries either today. No spec has needed it.

**Would settle it.** A spec whose walk needs two children to answer the same seam name
differently.

*Raised 2026-10-22, while naming the summary pass's passthrough list.*

---

## Settled

Landed questions, kept for the argument that led there — the same reason the roadmap's
own [Landed](roadmap.md#landed) section keeps its entries after they ship.

### Is "Walk" what we want to go with?

We're using "walk" pervasively to refer to stepping a journey through its paces under
test, but I'm not sure about it.

Other possibilities: trial run (or just trial). Attempt. Foray.

**Advisory opinion (2026-09-11).** Keep it. A newcomer needs to read: a
journey traversed one deliberate step at a time, under someone else's hand, stoppable
anywhere. "Walk" says exactly that and carries the tree-walk / walkthrough precedent
every programmer already owns, so it needs no glossary entry to land. The alternatives
each say the wrong thing: "trial" says rehearsal but not stepwise control; "attempt"
implies the outcome is in doubt, which is the journey's condition, not the driver's;
"foray" is a brief incursion, not a full traversal. The verb form also reads naturally —
`bench.walk(journey)`, "walk it to `:notified`."

*Raised 2026-09-11, by Avdi directly, during the travelogs implementation work.*

**Landed 2026-09-14.** Split, rather than settled either way: the verb stayed exactly as
the advisory opinion argued — a scout still walks a travelog to a checkpoint, and every "earned by
walking" sentence in ADR-0028 and the glossary stands unchanged. The *noun* moved anyway,
independent of this question: the class the advisory opinion was defending changed from
`Walk` to `Scout` as part of [ADR-0030](adr/0030-a-scout-starts-isolated.md), whose real
subject was the isolation default, not the name. "Scout" reads as the guarantee ADR-0030
makes — sent out isolated, asked by name to bring back real contact — where "Walk" only
ever named the traversal. `bench.walk(journey)` never shipped; the constructor is
`TestBench#retrace`, and nothing about this rename touches it.

### Should a retrace's replay run real effects?

**Today.** `retrace(:name, to: :stage)` replays the travelog **open** until it reaches
the target, then shuts. While open, a need nothing provided resolves to its default
block, and a handover really happens. So `retrace(:default)` over a stage that needs a
payment gateway builds the real gateway, and a retrace past `charge_card!` really charges.

A bare `traverse!` behaves the opposite way: the standing outfit raises `UnmetNeed` for
any unprovided need and records handovers without running them.

**For keeping the replay open.** A starting state is earned by walking there
([ADR-0028](adr/0028-a-starting-state-is-earned-by-walking.md)). A replay that ran every
earlier stage under interception would reach its target holding recorded handovers
instead of whatever the real stages left behind, and a stage that reads what an earlier
stage wrote would be tested against state that was never produced.

**For shutting it.** The case for a `type: :journey` spec is that it never reaches the
world by accident. A spec author who writes `retrace` expects the same protection a bare
traversal gives, and today gets the opposite, with nothing to warn them: nothing raises,
and the real call succeeds or fails far from the example that caused it.

**A middle shape.** Keep the replay open for needs, so earlier stages compute real state,
and intercept handovers during the replay the way the standing outfit does, so nothing
leaves the process. Or keep both open and raise when an unprovided default block runs
during a replay, so an author learns they reached the world.

**What would settle it.** Whether "earned by walking" means earned from real
collaborators, or only earned by passing through the stages in order.

*Raised 2026-09-12, while writing chapter 17: a story's replay called a real payment
processor.*

**Landed 2026-09-14.** The middle shape, sharpened into a standing default rather than a
per-replay judgment call: a scout starts isolated, full stop, so neither a need's real
default nor a real handover ever runs during a replay unless `retrace(integrated: true)`
or a later, visible `scout.integrate!` asks for it. "Earned by walking" turned out to
mean earned by passing through the stages in order, not earned from real collaborators —
resolving the ambiguity ADR-0028 left open. See
[ADR-0030](adr/0030-a-scout-starts-isolated.md); migrating a host's suite to the
new default surfaced mostly missing `provide`s, exactly the class of bug this question
was raised to catch.

### Is `stand_in` the wrong name for the group-level macro it names?

`stand_in(:name) { factory }` defines `name` as a `let` and registers the group's
registry to answer `:name` with that same memoized value — the same underlying mechanics
as the example-level `provide` verb. A second naming direction: since the mechanism is a
kind of `provide`, the group-level macro could instead simply be a **group-level
`provide`** — read not as a stand-in for something else, but as a default/fallback
`provide` that a same-named example-level `provide` (or a travelog's own provision)
still outranks.

Not the same question as the already-landed, unrelated group-level `provide` macro —
that one is sugar for "call `provide` in a `before` block for you,"
unconditional; this question is about renaming `stand_in`'s own mechanism to read as a
*kind* of `provide` rather than a separately-named verb.

**Advisory opinion (2026-09-11).** Rename it into the `provide` family. A
newcomer reading `provide(:x)` and `stand_in(:y)` side by side at group level will infer
the distinction is "real thing vs. double" — and that is precisely not the distinction.
The real ones are precedence (a default that nearer provisions outrank) and reach (the
same value visible to the spec body as a `let`). "Stand-in" communicates substitution,
which every provision does. The stronger move: this let-backed macro is strictly more
useful than the unconditional before-block `provide` sugar, so retire that one and call
this `provide` — one verb, three scopes, nearest wins, the same precedence rule `Drive`
already uses for bounds. If both must coexist, `provide_default(:name)`.

*Raised 2026-09-11, by Avdi directly, during the travelogs implementation work.*

Avdi sez: agreed.

**Landed 2026-09-11.** The macro is now `provide` at group scope, answering at ladder
rung 4 (`:registry`) — lazy, unlike the rung it displaced. The before-hook
sugar is retired; the capability it wrapped stays, spelled `before { provide(...) }`.
`provide_default` was considered and rejected: a second group-scope verb would rebuild
the exact two-verbs-at-one-scope confusion this question named. "Stand-in" is now free to
mean exactly one thing: the ladder's last rung, the recording null `TestBench::StandIn`.

---

### Should a retrace target live at the outfit level instead of a listener's throw?

**Today.** A bare stage-name retrace target is enforced by `Journeys::TestBench::Walk#call`,
a listener that throws `:retrace_arrived` when `journey.cursor` reaches it. Reaching
that target from inside a bounded `traverse(to:/through:)` needed two fixes this
session, now described in [ADR-0029](adr/0029-a-bound-is-where-a-drive-stops.md):
`Drive#steer` had to stop using an `Enumerator`'s internal Fiber, and `Audience#notify`
had to defer the throw until every listener had heard, so a listener after the walk (a
durable journey's `PersistenceListener`) isn't silenced by it.

**For carrying the target as an outfit-level bound instead**, merged with `to:` inside
`Drive#stopping_point` (nearest wins): deletes the listener-throw mechanism entirely,
validates every target (bare stage, `:finished`, anything) in exactly one place, and
sidesteps this whole class of "a listener's non-local exit interacts badly with how
stages are driven" bug outright, rather than patching each way it surfaces.

**Against, or at least: not decided here.** It touches `Drive`, `Outfit`, and what
`step`'s own semantics mean after a stop — a real design change to core traversal, not
a bug fix, and out of scope for a session that fixed the two bugs actually blocking
retrace and moved on. Raised and set aside deliberately, not overlooked.

**Would settle it.** Whether another `throw`-based listener/target-check pattern turns
up elsewhere in the bench (making "sidestep the whole class of bug" worth the `Drive`/
`Outfit` surface it would change), or whether the two fixes already landed prove
sufficient and this stays merely an alternative that was considered.

**Advisory opinion (2026-09-11).** Yes, as its own scoped change with an ADR.
Two fixes in one rollout for the same class of bug *is* the pattern turning up. The
`Audience#notify` deferral in particular is framework core accommodating a bench trick:
core has already paid for the listener approach without getting its benefits. A bound is
a statement about where the drive stops; that belongs beside `to:` in `stopping_point`,
validated once. The "what does `step` mean after a stop" objection dissolves on
inspection — whatever `step` already means past a `to:` bound, a retrace target
inherits. Trigger the work the next time anyone touches `Drive#stopping_point` or adds a
bound kind, not the next time it bites.

*Raised 2026-09-10, by an advisor, while diagnosing the retrace target-check bugs in the
travelogs rollout.*

Avdi sez: I don't understand this one as well; I'm deferring to the advisor.

**Landed: yes, as a bound** — but not an outfit slot. Investigation corrected the
question's own framing: an outfit's scopes descend into every excursed child, and
`:arrive` is on every itinerary, so an inherited bound would collide with a child's own
arrival; a bound is instead a journey-instance register (`Journey#journey_bound`),
non-descending by construction. `Drive` merges it with a drive's own `to:`/`through:`
and stops at the first bound that holds, validated in exactly one place. See
[ADR-0029](adr/0029-a-bound-is-where-a-drive-stops.md).

---

### Should the atlas follow inheritance?

**Today.** `Journeys.atlas << base` runs from `self.included(base)`, so a class reaches
the atlas the moment it takes the DSL. A subclass inherits the DSL without including it
again, and never registers. The sweep charts what the atlas holds, so it charts the
parent and never the child.

A host can hit this twice over. `ScheduledAccountPurge < AccountPurge` and
`DefaultTitleSelection < TitleSelection` are the classes that actually run;
neither is charted. Their parents are charted in their place, and `AccountPurge` — whose
`mandate_disposal` and `subscription_disposal` raise `NotImplementedError` — is
held to account for eleven stages no walk can ever reach directly. Every one of those
findings is false, and they are the bulk of what a reader sees at the top of the report.

**For following inheritance.** The sweep exists to answer "whose logic has nobody
walked?" A subclass's stage bodies are logic, and today nothing asks after them. A
report whose loudest findings are false teaches people to stop reading it, which costs
more than the findings were ever worth.

**Against.** The atlas means "classes that took the DSL", and that is a clean, cheap
fact known at include time. Following inheritance makes it mean something softer, and
drags in every anonymous `Class.new(SomeJourney)` a spec builds. The sweep's
`APPLICATION` scope already discards classes it cannot resolve by name, so most of that
noise would be filtered — but the atlas itself would stop being a simple register.

**A third shape.** Leave the atlas alone and teach the accounting that a chart for an
abstract parent is discharged by its children's trials. That keeps the register simple and
puts the inheritance question where the question actually is.

**What would settle it.** Deciding what a chart is *about*: a class, or the logic a
class contributes. If it is the class, the atlas should follow inheritance. If it is the
logic, the accounting should walk the ancestry and the atlas can stay as it is.

*Raised 2026-09-12, from a sweep report whose eleven loudest findings were all false.*

**Landed 2026-09-12.** A chart is about a class. `ClassMethods#inherited` adds every
subclass to the atlas the moment it takes the DSL by inheritance, the same way
`self.extended` already does at direct inclusion, so `ScheduledAccountPurge` and
`DefaultTitleSelection` reach the atlas without including the module again. That
alone would still hold a base class to account for stages only a subclass implements, so
a class also declares `abstract` to say its own stages exist to be inherited and
completed by a subclass, never walked on its own account — `AccountPurge` declares it. The
sweep's own scope skips a class that declares `abstract`; a concrete descendant charts
the itinerary in its place. Neither the atlas nor the accounting works the way the third
shape above proposed: the register stays simple and the accounting never walks an
ancestry, because the author's own declaration is what tells the sweep which class in a
family answers for its logic.

### Should the framework ship `:now` and `:random` as a `Journeys::StandardNeeds` module?

**Today.** An application declares its own clock need; a draw is named where it is made, so there is no shared `:random` to ship ([ADR-0040](adr/0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md)'s amended Consequences).

**For an optional framework module**: an application that would rather include
`:now` and `:random` than declare them gets one tested spelling.

**Against.** Each application's declarations are a few lines, and the framework would
take on an opinion about how time and randomness are answered.

**Would settle it.** A second application declaring the same two needs the same way.

*Raised 2026-10-19, from ADR-0038's deferred items.*

**Landed 2026-10-21.** Settled against by
[ADR-0040](adr/0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md) §2:
the framework ships no names, and the bench answers none unasked. A host
declares `:now` in a shared journey module, and each journey names the instants
it keeps ([Asking the time](guide/from-scratch/06-waiting-and-snapshots.md)).

### Should a need be asked once per run, not once per attempt?

**Today.** [ADR-0038](adr/0038-instance-identity-and-freshness.md) asks an address once
per stage attempt. A retry or a resume is a new attempt and asks every address again,
which keeps live reads live and lets a companion use the stable address as an
idempotency key. A macro need's reader holds no answer, so a retry on the same object
asks again; a fact a later stage reads too is kept by the first stage that asks it, in
an ivar, a snapshot member, or behind a method that owns the memo.

**For once per run**, kept by a durable ledger of answered addresses mirroring the
enacted ledger: a retry could never repeat a paid ask, whatever the companion does.

**Against.** Most answers worth not repeating (a completion's text) cannot persist
([ADR-0008](adr/0008-snapshots.md)), so the rule would need an exemption for nearly
every need it was meant for.

**Would settle it.** A paid ask repeated on retry that a companion's idempotency key
cannot catch.

*Raised 2026-10-19, from ADR-0038's deferred items.*

**Landed 2026-10-21.** Split, rather than settled either way: a need stays once per
attempt, and `transact` is the once-per-run ask, kept by the ledger, for an effect whose
answer is small enough to record and never derived from private listener data. The completion text the
"Against" names stays a need. See [ADR-0041](adr/0041-enactments-are-one-way.md).

### What is the smallest thing that should be a journey?

**At the time.** `ChapterScan` and `TagScan` were journeys of one stage, `scan`,
with no needs, no enactments and no excursions: each walked an audio file's tag frames
and collected the chapter marks or the cover images it found. No journey drove either
one. Their only caller was the sample feed's `SampleAudioStore`, which built an
`EpisodeAudio` by calling `ChapterScan.new(tags:).traverse!.chapters` (and the same for
`cover_images`) to read the answer off the finished run. No host audio store called them.

`CoverArtCheck` is as small, and not in question. `EpisodeImport` declares it
(`excursion :check_cover, CoverArtCheck`), so the parent's spec cans it and the
sweep accounts for the edge.

**For keeping them journeys.** [ADR-0001](adr/0001-a-process-is-a-journey.md) makes a
process a journey, and the rule is easiest to hold with no size exception to argue
over. As journeys the scans report through the same outfit listeners as every other
run, and they stand in the atlas the sweep accounts over, so whoever reads it sees
every process the framework's host ships. A host audio store would call them as journeys, so
turning them into plain objects after one is written changes the host's code.

**Against.** A scan reaches nothing outside itself, so there is nothing to persist,
resume, retry or substitute, which are the reasons ADR-0001 gives for a process not
being a service object. The caller pays ceremony for a pure transform:
`.traverse!.chapters` where a function call would answer. And the specs pay it
too. Each gives the stage machinery an example apiece (embarking,
arriving) and bounds every travelog with `ends_at: :scan` so an example has a stage to
stand on. A function's spec would be the `#scan` examples alone. That half of the
argument is weaker than it looks: the testing guide has no pattern yet for a journey
that only transforms its input, and the embarking and arriving examples
are the kind a replay could credit instead. If the specs are still heavy once both are
in place, it counts.

**Would settle it.** Whether a host ever needs to observe, resume or substitute one of
them: a decode slow enough that a listener's timing matters, a scan a host wants to
swap for its own, or a journey that wants to drive one as an excursion. Any of those
keeps them journeys. If none turns up, that is the case for a stated floor, such as
"a journey has a need, an enactment or an excursion edge, or is someone's excursion",
and for turning the two scans into plain objects under it.

*Raised 2026-10-17, while writing the testing guide's exemplars.*

**Landed 2026-10-22.** For a stated floor. None of the settling conditions turned up: no
host observes, resumes or substitutes a scan, and no journey drives one. A class is a
journey when it touches the world or is driven by a journey that does; one that reads
only its constructor arguments and answers only its readers is a calculation. The two
scans became one plain module, `Podhost::AudioTags`, and `ListenerAnonymization`, on
the same side of the floor, became the plain `Samples::AnonymizedListener`. See the
2026-10-22 amendment to [ADR-0001](adr/0001-a-process-is-a-journey.md).
