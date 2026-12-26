# Journeys — Roadmap

The **Under review** section holds proposals that still require a named decision;
it is not implementation-ready. Accepted changes not yet made state the decision,
the reasoning that settled it, and the concrete edits — enough to implement from
cold, with nothing left to guess. When an accepted item lands, delete it from here;
the ADRs, guide, and glossary become the record.

---

## Under review

- **Reversals are Journeys, never compensation hooks
  ([0031-DRAFT](adr/0031-DRAFT-a-reversal-is-a-journey-never-a-hook.md);
  unresolved and non-normative).** The owner
  explicitly drives a separate process after interpreting the original run's
  outcome. Implementation waits for the first production reversal and a decision
  between two incompatible inputs: enumerate the previous leg's `enacted` ledger,
  or add a fifth register of scalar reversal instructions (proposed as `cairns`).
  Before either lands, settle cross-instance idempotency, same-instance crash
  recovery and unknown outcomes, world-side deduplication, instruction signature
  checking, account identity, reversal persistence, launch/retry/exhaustion policy,
  counted malformed or failed instructions, purge ordering, API vocabulary, and
  storage cost. Any persisted reversal must join `InFlightRuns`,
  `ArchiveSweep`, `CancellationCascade`, and `AccountPurge`.
  Those purge paths never wait for or launch a reversal: they abandon it, clear
  account-derived instructions immediately, and leave no previous-leg-derived or
  account-linkable reversal reference in host-owned storage. A later owner
  must supply any required reference independently.

- **A line's signal decides whether an excursion departs
  ([DRAFT](adr/DRAFT-a-lines-signal-decides-whether-an-excursion-departs.md);
  unresolved and non-normative, no ADR number reserved).** Standing,
  cross-run breaker/bulkhead/rate-limit state lives in a new outfit scope; the
  guide stays per-excursion, naming the scope, waiting on its signal, and
  reporting each declared outcome to it. Implementation waits on two things:
  a vocabulary decision among four competing proposals (the issue's own
  railway-signalling `line:`, plus air-traffic `clearance:`, sea-traffic
  `harbour:`, and a plain circuit-breaker `breaker:` — none accepted, each
  with a self-reported weakness) that determines the name of every class,
  method, keyword, and glossary entry the design would introduce; and five
  further open questions — the shared scope's own name, registry-vs-outfit
  placement for declarations, what a parked concurrency wait offers a
  job-backed concierge, whether recovery ever admits more than one probe, and
  whether a child's own declared-failure mechanism is the right place to say
  what trips a line. No production adapter call has yet needed this: nothing
  in `lib/journey` counts cross-run failures today, and no provider outage has
  forced the question past the design stage — implementation waits for a
  concrete case, the same way ADR-0031 defers to a first production reversal.

- **A held child earns a declaration, and then durability
  ([DRAFT](adr/DRAFT-excursion-extraction-path.md); unresolved and
  non-normative, no ADR number reserved).** Extends ADR-0045. `excursion …,
  held: true` would write the hold-and-rethread idiom three journeys spell out
  by hand; rung 4 gives a slot child an identity derived from its parent's
  (`SlotKey`) and lodges it in a slot of its parent's row; rung 5 moves it to a
  table of its own. `held:` has three customers today. Rungs 4 and 5 wait for a
  chapter whose effects a held child can't make safe at its parent's
  boundaries, and for whether a host's havens can take a caller-supplied key.

- **A block after a companion declaration declares needs, enacts and
  transacts over its methods (design question, undecided).** The
  question is whether it earns its place at all. With `need def` a
  passthrough need is one line, so a generator saves little; it might help only
  where plumbing repeats, such as `unique_by:` across several enactments over one
  companion. Prerequisite: companions declare their surface with
  `queries:`/`commands:`/`transactions:` (landed), plus a scan of how many pure passthrough
  needs remain. Default lean: close as unnecessary.
  - Constraint (owner): every `need`, `enact` and `transact` traces to an explicit
    declaration of that kind, in block form in the method body or as a class-level
    declaration with a default. `note_repository.find` never becomes an implicit
    need because a companion declared it. That rules out transparent decoration
    (option a); any DSL must expand into ordinary, greppable declarations or not
    exist.
  - Option (b), the assistant's lean: generate named needs, each entry naming its
    fact (`read :find, as: :drafts_among_note_ids, unique_by: :note_ids`), no
    automatic prefix, collisions already raise at declaration (ADR-0007). The
    domain-meaningful name is what a spec `provide`s and the sweep charts;
    ADR-0039's decoration serves gates that must hold on every access, a different
    job. Open if (b): whether entries are auto-prefixed (companion name, or an
    alias on the companion declaration).
  - Docs to state explicitly: a closed companion surface pushes toward specific,
    named, domain-level methods on companions (the one query, one write, one
    transaction wanted) instead of a companion as the root of an infinite-depth
    chain (ActiveRecord); that is generally good design for non-journey domain
    models.
  - A block attached to a companion can attach local semantic methods that name a
    surface before it is promoted to the real class:

    ```ruby
    companion(:note_repository) { Podhost.note_repository(account_id:) } do
      def drafts_among(ids)  = find(*ids).select(&:draft?)   # the body is the hole
      def expired_before(at) = pertinent_until_before(at)
    end   # declared surface: queries: %i[drafts_among expired_before]
    ```

    Local methods are companion vocabulary, not needs or enacts (traceability
    intact). Mechanism leans to a decorator over refinements: refinements are
    lexically scoped, do not apply through `send`/`public_send`/`&:sym`/
    `respond_to?` (which the bench guard proxy uses), and shadow silently. The
    decorator refuses, at wrap time and naming it, a local method whose name the
    real companion already answers (fix: promote or rename). A per-companion
    listing of local methods shows promotion candidates. The owner sees a case for
    refinements too; decide at design time.
  - The closed-surface design (closed surface, first-hop-only guard depth, leak containment via
    `as:` materialization, inventory checked against the port's shared contract
    examples, per-journey `charter :companions`, covered by a bare `charter`, and the
    open question of how an AR-constant companion declares entry points like
    `where`/`find_by` without a read/enact ambiguity) is the design this builds on.

- **Exercise each need default a travelog asks, one `describe` per need, outside
  the walk (deferred, owner 2026-10-20).** Not yet; the current answer, one seam at a time
  through passthrough trials credited by the sweep, is good enough for now. A travelog
  already records every need its walk asks; from that record a spec could host a
  section with one `describe` per named need default, each running only that
  default's block against the real world, with no walk and no stages. The section
  is included or excluded as a group, so a run picks isolation or integration. A
  need the walk asked with no `describe` is reported, as the sweep reports
  `unopened_read`.

  ```ruby
  needs_of :default, integration: true do
    describe "need :note_repository" do
      it { expect(default_value).to be_a(Podhost::NoteRepository) }
    end
  end
  ```

  Possible because ADR-0037 says a default only fetches (identity, input, Globals;
  never another need). Deferred because need defaults gain little after ADR-0040
  (most are one-liners), while companion and enactment defaults hold the real seam
  code and are already reached by passthrough trials at the cost of a walk.
  Scope (owner): companion and enactment defaults are in scope, not only need
  defaults. Goal: prove each named seam works as intended and, separately, that
  the logic works, so domain code has pure logic tests and pure integration tests
  with no overlap and no gap. Each seam test records the shape its default
  produced and logic specs are cross-checked against it ("this logic example
  provided a Hash; provide a value shaped like the real one, or a double of
  `Podhost::NoteRepository`"). Open: what counts as shape (class, interface,
  or archetype `as:`); where the record lives (for example
  `tmp/journeys/sweep.json`); whether a mismatch is a sweep finding or a
  per-example failure; what a standalone default is handed (identity and input
  from the travelog's start); how the sweep credits it.

---

## Landed

- **`companion` declares a collaborator the journey travels with**
  ([ADR-0037](adr/0037-needs-are-facts-companions-are-how-they-are-answered.md)).
  `companion(:name) { … }` defines a private reader resolved through the
  outfit's new `companions` choice, then the block, then `UnmetCompanion`;
  lazily, once per in-memory journey, never snapshotted or journaled.
  `optional: true` admits `nil` and adds a `name?` predicate. A companion's
  default that asks a need raises `StageError`, and a name is a need or a
  companion, never both. Production outfits carry `NullCompanions`, so every
  companion runs its block. An evaluation harness answers companions for the
  journey it drives. The sweep charts companions as inventory and reports
  nothing new about them. `EpisodeImport`, `CoverArtReview`, `FeedFetch`,
  `TimeZoneResolution` and `ListenerSurveyJourney` take only input and travel
  with their collaborators as companions.

- **The test bench answers companions** (`accompany`,
  [ADR-0037](adr/0037-needs-are-facts-companions-are-how-they-are-answered.md)).
  `JourneyTestBenchSupport.configure` yields `bench.register` for needs and
  `bench.companion` for companions, two registries that may share a name.
  `accompany` answers a companion at example, travelog and group scope,
  nearest first, once per scout. An isolated scout with nothing answering
  raises `UnmetCompanion` naming both fixes. The declared default runs on an
  integrated scout, and for a single read under a passed-through need's
  default; each fall-through is journaled at rung `:default`. An unread
  example or travelog `accompany` is the `accompany_unread` finding.
  Open: whether passing an enactment through should open the companions
  its action reads, and how a spec makes an optional companion absent.

- **Guardrail failures say what to do, not just what broke.** Fired each on
  purpose and read it as a stranger would.
  - `UnmetNeed`, the unknown-stage message, `provision_unread`, and
    `stand_in_asked` all name the fix now, not just the gap: `provide`,
    the itinerary, and — for the latter two — a close-match suggestion
    against every need name the run actually read
    (`DidYouMean::SpellChecker`), the same fixture-name dictionary a
    partial run's own record now also settles which classes to chart.
  - `Failure/Error:` no longer quotes the framework's own raise line — the
    trace listing beneath it goes straight to the reader's own code, via
    `RSpec.configuration.backtrace_exclusion_patterns`.
  - `RetraceFailed` chains the exception that actually snagged an earlier
    stage as its own `cause:`, and a finding raised after the example ends
    now carries the same "Stand-ins asked / Seams crossed" appendix one
    raised during it always did.
  - The sweep report now opens with its own heading (`== Journey sweep
    ==`), a partial run charts only classes its own record has evidence
    for rather than every shipped class regardless of whether this run
    ever touched it, and the "missing walk" skeleton names the more
    likely cause — an existing `type: :journey` group's bare
    `traverse!`/`traverse`, which the skeleton alone does not fix — before
    offering itself.
  - **Not done:** chapter 17's own quoted terminal output is now stale in
    at least the places these fixes touch (the SubscriberImport story in "A
    provision nobody reads" narrates the exact hazard ADR-0030 already
    closed, for one) and needs a real re-run to bring current — flagged
    when ADR-0030 landed, still true here. Fabricating "verbatim" output
    without running the suite would be worse than leaving it be.
- **`no_shadowed_needs` no longer misses the mistake it exists to catch.** It relied
  on `:need_resolved`, which only fires once a need actually resolves through the
  ladder, and used to gate on `via: :inline` (the inline block itself ran), so a
  provisioner rung answering ahead of it — a bench stand-in or archetype under an
  isolated scout (ADR-0030), among others — hid a real shadow;
  `journey_notify_need` now carries a second, independent `inline:` fact (a block
  was given at *this* call site, whichever rung answered), and the listener gates on
  that instead.
- **The bench does not reach a host's telemetry global directly.**
  `HaveEmittedMatcher#events` asks through a seam,
  `JourneyTestBenchSupport.telemetry_events { |name| … }`, that a host declares once,
  instead of naming the host's own constant. It sits beside `configure` and
  `before_each`, the seams that exist to keep a framework file from naming a host's
  fakes or per-example setup.
- **A journey's own post is no longer invisible to the bench.** `Postbox#post`'s
  own `notify(:mail_posted, to:, mail_class:)` now has a case in
  `TestBench::Journal#call`, recorded as its own `:mail_posted` crossing —
  carrying the recipient and the class, the most the courier's notify ever
  hands a listener (unlike `:mail_out`, the example's own `post`, which holds
  the mail itself directly). `have_posted_mail` reads both crossing kinds, so it
  answers true whichever one actually sent the mail, while the journal keeps
  them as genuinely separate facts rather than merging them into one kind
  that forgot who did the posting.
- **A snapshot travelog refuses an undeclared member when it is declared, not
  when it is retraced.** `Travelogs#declare_snapshot` now runs the same check
  `Waypoint#park` already ran, moved earlier — the journey class is known at
  declare time, so `travelog :bad, at: :go, snapshot: { bogus: 1 }` raises on
  the declaration itself. `park`'s own check stays, for a waypoint built
  directly rather than through a travelog. Caught a real gap in
  `travelogs_spec.rb`'s own fixture along the way: its `driven` member was
  never declared with the class's own `snapshot` macro, passing only because
  nothing had checked until now.
- **`retrace` takes its travelog and target as keywords, the positional argument
  gone.** `retrace(:name, to: nil)` retired for `retrace`, `retrace(to: :stage)`,
  `retrace(travelog: :name)`, `retrace(travelog: :name, to: :stage)` (ADR-0030). A bare
  `to: :checkpoint` does **not** search every travelog in the file for it — ADR-0030
  settled checkpoint resolution as scoped to the travelog in play, so a checkpoint
  declared by another travelog needs `travelog:` named explicitly.
- **A declared child owns its collaborators.** `FeedFetch` travels with
  `audio_store` and `TimeZoneResolution` with `scheduling_adapter`, each a
  companion resolved for an `account_id` the child is handed rather than
  accepted pre-built from whoever drove it (ADR-0037). What crosses the boundary
  is a named input, not a collaborator, and `accompany audio_store:` is the one
  seam on either side of it. `EpisodeImport` travels with its own `audio_store`
  companion — it reads the store itself, to normalize asset ids — and not
  with `scheduling_adapter`, which only the child uses.
- **`excursion` declares a driver, not a maker.** The macro declares a named way
  to *drive* a child and defines the method that does it, so the call site never
  moves through the promotion ladder — a method, a promoted body, `journey { … }`,
  a file of its own. `journey { … }` is the new constructor for an anonymous
  journey class; generated and anonymous classes are `const_set` on the declaring
  class so a stored type resolves on the way back. Arity decides the slot,
  `stage excursion def` composes again, and `excurse(:name)`'s registered and
  bare-symbol paths are gone. A promoted body stays on the class it was written in
  — Ruby rehomes no `def` — so isolation from the parent arrives one rung later,
  at `journey { … }`, where the body is genuinely another class's.
- **`layover` → `wait`, and wakes resolve by name.** The outcome is spelled the
  same word everywhere — `wait on:`/`waiting?`/`waiting_on` — and an unclaimed
  keyword names a wake, so `for:` and `until:` stop being sugar over a general form
  and become registry entries like any other. `becalmed` had already become `stuck`;
  the internal mechanism names (`Concierge`, `Lobby`, `Guest`, the desk) stay, since
  they name machinery rather than an outcome and none is user-facing.
- **`docket` aliased to `options`**, with the author's spelling threaded through
  every error about that paperwork — otherwise reaching for the plainer word gets
  you an error about the stranger one, which makes the alias a trap.
- **A macro takes a block iff it captures a body.** Closed the four gaps —
  `receive`, `fail_on`, `stage`, `diversion` — so block and def forms are the same
  set everywhere. `snapshot`, `snapshot_version`, and `seal_*` capture no body and
  stay blockless by construction, which the ADR now says rather than leaving implied.
- **ADR-0007 leads with the invariant.** "A macro adds names; it never replaces one"
  is the decision; the bang is what that produces where a macro adds a sibling, and
  the excursion change is the same clause rather than an exception. The `def`-below-
  the-macro limit is stated as a deliberate one.
- **`sojourn` / `stumble` → `snag`.** Two roots for one outcome, one of them
  implying a pleasant pause and unfamiliar besides. `snagged?`, `:stage_snagged`,
  `Trouble#snagged`, `Muster` key `snagged:`.
- **ADR-0026 — every input and output is named.** The second foundational move,
  placed after ADR-0001 because a process must be an object before its boundary is
  worth naming. ADR-0001's Context gained the retention argument it was missing: what
  a call does not return is gone, and a result object holds only what somebody knew
  to ask for at design time.
- **Enactments are verbs, with no prefix.** The `enact_` prefix supplied a verb
  because enactments were named as nouns, and the noun naming existed to justify the
  prefix; naming them for what they do breaks the circle. `via:` went with it, so the
  method name is the ledger key — one name per enactment.
- **`consign` → `enact`.** Not accessible enough language for newcomers.
  `Consignee` → `Enactor`, the dual of `Provisioner`: one provides, one performs.
  `have_enacted`, `enacted?`, `enacted_at`, `UndeclaredEnactment`,
  `seal_enactments!`, and the `enacted` register column. `Manifest` kept its name.
- **`becalmed` → `stuck`.** Nautical, opaque, and it named the worst state
  (deadlock) with the gentlest word. `attend` answers
  `:proceed | :parked | :stuck`.
- **`need` collision guard.** `journey_define_need_accessor` was the one generation
  site that could silently clobber a hand-written method. A declaration does not look
  like a definition, so this was the least visible surprise of the lot; nothing
  legitimate was served, since the default rung is fixed at `key!` and a bare `key`
  is never consulted as one.
