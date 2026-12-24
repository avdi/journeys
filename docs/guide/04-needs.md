# 4. Needs: every world input through one seam

A **need** is a fact the journey asks the world for — a transcription request, a
repository query, a feature-flag read, the current time. Declaring it routes it
through the **provisioner**, so a spec, a REPL, or a tooling layer can supply it
without stubbing anything
([ADR-0005](../adr/0005-needs-substitute-collaborators-never-authority.md)). The
collaborators a journey asks those questions of are its **companions**
([below](#companions-the-collaborators-a-journey-travels-with),
[ADR-0037](../adr/0037-needs-are-facts-companions-are-how-they-are-answered.md)).

## Two forms, one seam

**Class macro**, for a fact the whole journey reads:

```ruby
class ArchiveCycle
  include Podhost::Journeying

  # (stages above, per the declaration order)

  need(:account_ids) do
    (ShowNote.distinct.pluck(:account_id) | run_recency_by_account.keys)
      .select {|account_id| Accounts.live?(account_id) }
  end
end
```

The macro registers the need and defines a private reader that asks the need on
every call and holds nothing, unless it is declared `fresh:` or in the `@` form
(`need(:@account_ids)`), which assigns its ivar itself. A need is read the first
time a stage asks it, so a `find`-resumed run in a fresh process reads it without
an `initialize` that never ran. Nothing is read ahead of the stage that needs it.

**Inline**, for a world read inside one stage:

```ruby
@candidates      = need(:candidates, as: [ShowNote]) { note_repository.including_drafts }
transcript       = need(:transcript) { transcriber.transcribe(audio: @audio, language:) }
default_timezone = need(:default_timezone) { preference_store.get(:default_timezone) }
```

`need` returns the value, so it composes in expressions. An `@`-prefixed name
assigns the ivar while keying the need on the bare name:
`need(:@release_day) { preference_store.get(:release_day) }` — a
`provide` targets `:release_day`.

## A need declared over a def

A default that is a method rather than a block is declared with `need def`. The
bang marks the raw method the author wrote; the macro adds the mediated bangless
reader ([ADR-0007](../adr/0007-the-mediation-convention.md)):

```ruby
need def clock! = Time

docket as: [ShowNote]
need def drafts!(note_ids)
  note_repository.drafts_among(note_ids)
end

docket ivar: true
need def audio! = audio_store.fetch(audio_id)
```

- **The def is the default.** It is the need's raw `name!` rung, so a
  provision still answers ahead of it, `via: :raw` names it in `need_resolved`,
  and the bench, the sweep and the cops treat it as the default block it replaces.
  A def that takes a positional parameter receives the instance, as a block does.
- **The bang is stripped from the key.** `need def clock!` declares the need
  `:clock`, so a `provide(clock: …)` and `charter :needs` name it bare.
- **Options ride a `docket` above the def**, as they do for every def-capture
  line. `docket as: Symbol` and `docket fresh: true` work;
  an endless def may also take them inline (`need def roll!(id) = …, fresh: true`).
  `default_of:` is refused, since the def is already the default; a
  block-declared need can share a block, and a def-declared one cannot be the
  source of a share.
- **A def follows a block's rule about the instance.** A def with a positional
  parameter receives the instance, exactly as a block that takes one does, and
  cannot be asked bare.
- **`docket ivar: true` is the `@` form.** `def @audio` is not Ruby, so the
  option says it: `@audio` is assigned and no reader is generated, as
  `need(:@audio) { … }` does for a block (that spelling stays the block form).
  The def is still `audio!`. `docket ivar: :@source_audio` holds the answer in
  `@source_audio` instead, for the rare need whose ivar must differ from its name
  (`:source_audio` means the same; the `@` spelling reads like the ivar).
- **Do not call the raw `name!`.** It skips the provisioner, so a spec cannot
  answer it and the bench never sees the ask. `Journey/RawNeedCall` reports a
  direct call in the declaring class; ask the reader.
- **A collision raises where it is declared.** A hand-written `clock` beside
  `need def clock!` is refused, naming `clock`; so is the bangless
  `need def clock = Time`, which would author the very name the macro adds. A
  bang name whose def is not above the declaration is refused too.

## Asking the same question more than once

Within one stage attempt an address is asked once; a second ask is the
`need_reasked` diagnostic. A retry or a resume is a new attempt, and a value that
must be live on every read is a fresh need. A macro need's reader holds no answer,
so two reads are two asks, and two stages reading it are two asks of the world.

A fact several stages read is kept by the first stage that asks it, in a place the
declaration names. Assign it to an ivar or a snapshot member in that stage, or
wrap the need in a method that owns the memo, with the `@` form making the ivar
the visible home:

```ruby
def time_measured_from = @time_measured_from ||= need(:@time_measured_from)

need(:@time_measured_from, as: Time, default_of: :now)
```

An ivar does not survive a resume in a new process, so a fact that must outlive
one is a snapshot member.

A stage that asks one question per item, or per round, asks it by **instance**
([ADR-0038](../adr/0038-instance-identity-and-freshness.md)):

```ruby
stage def classify_each
  @labels = artworks.map {|artwork| need(:label, artwork.id) }
end

need(:label) {|id| classifier.label(artwork_store.find(id)) }
```

`need(:label, artwork.id)` asks the address `label[4711]`: the question `:label`,
about the cover artwork whose id is 4711. The name stays the key for everything
declared about the need (its declaration, `as:`, `charter :needs`); the
instance says which ask this is.

- **Choose an instance that names the item.** A domain id first. Failing that, a
  position the journey has snapshotted, so a retry sees the same position. Failing
  that, the journey's own round counter. An instance is a positive Integer, or a
  non-empty String or Symbol with no whitespace, brackets, control characters, or
  all-digit text (pass an Integer).
- **An instance names; it never carries content.** A domain id is an instance; a
  transcript line, a guest name or a snippet of show notes never is. The instance reaches
  listeners as part of the address, and a production error message prints a
  String instance, or a refused name, by its length only.
- **The default receives the instance when it takes a positional parameter.**
  `{|id| … }`, `{ _1 }`, `{|id = nil| … }` and `{|*ids| … }` receive it; a
  default with no parameters serves every instance alike. The raw `name!` method
  follows the same rule. A default that *requires* the instance (`{|id| … }`,
  `{ _1 }`) cannot be asked bare: `need(:label)` then raises `StageError`.
- **The generated reader is always bare.** Ask a per-instance need with
  `need(:label, id)`; the reader `label` takes no instance, and a default that
  requires one refuses the bare ask.
- **A missing instance is a mistake, never the bare ask.** `need(:label, nil)`
  raises `StageError` rather than falling back to `need(:label)`, which a
  name-level provision answers for every instance. So does an instance outside the
  grammar. A retry rebuilds the same bad address, so these escape the attempt
  rather than snagging. The `@` form is bare only: `need(:@label, id)` raises,
  since one ivar cannot hold every instance's answer.
- **Nothing is persisted.** An instanced answer is not snapshotted or replayed: a
  retry or a resume is a new attempt, and it asks every address again.
- **A provisioner answering `for_need(need)`** is handed the whole address. Any
  other provisioner is asked by name, `provisioner[:label]`, and its answer serves
  every instance; a Hash cannot answer one instance differently from another.

## Fresh needs: every ask is a new question

A **fresh** need is one where every ask mints a new instance, so every ask is a
new question ([ADR-0038](../adr/0038-instance-identity-and-freshness.md)). It is
declared `fresh: true`, or asked inline, and either way asked through
`need_fresh`:

```ruby
stage def roll = @rolls = [need_fresh(:dice_roll), need_fresh(:dice_roll)]

need(:dice_roll, fresh: true) { rand(1..6) }
```

- **The outfit's minter names each ask** before the provisioner hears it, so
  `need_fresh(:dice_roll)` asks `dice_roll[<minted>]` and no two asks
  share an address. In production the minter is a `UuidMinter`
  ([chapter 11](11-outfits.md)). A provisioner answering `for_need(need)` is handed
  the minted address, which answers `minted?`; a Hash or lambda is asked by name, and
  its answer serves every fresh ask.
- **A fresh ask is minted, then resolved like any instanced ask**, down the
  ladder below.
- **Nothing about a fresh ask is remembered.** A fresh declaration defines no
  reader and holds no ivar, and a restore never asks it. A retry or a resume asks
  again, and mints again. `as:` and a `docket` work as for any need.
- **A fresh default runs again on every retry and every resume.** Keep a paid
  call out of one: it would be charged again each time. A paid call belongs in an
  instanced need whose instance names the question, so a retry asks the same
  address, or in the stage's own ledger.
- **The instance is minted, never passed.** `need_fresh(:dice_roll, 3)`
  raises `StageError`, and so does the `@` form, `need_fresh(:@dice_roll)`,
  since a fresh ask keeps no ivar. Both escape the attempt rather than snagging.
  For the same reason `need(:@dice_roll, fresh: true)` raises `ArgumentError`
  where it is declared.
- **A fresh declaration and its asks agree, both ways.** `need(:dice_roll)` or
  `need(:dice_roll, 3)` on a need declared fresh raises `StageError` naming
  `need_fresh(:dice_roll)`. `need_fresh(:x)` where the journey declares `need(:x)`
  without `fresh:` raises `StageError` naming both fixes: ask `need(:x)`, or
  declare `need(:x, fresh: true)`. An undeclared name may be asked fresh inline.
  Every refusal of a fresh ask, `charter :needs`'s `UndeclaredNeed` and a
  companion default's among them, comes before the mint, so a refused ask
  consumes no instance.
- **A default that takes a positional parameter receives the minted instance**,
  as an instanced default does. That instance is a token, not a fact: an Integer
  in specs, under the bench's `SequentialMinter`
  ([chapter 16](16-testing.md#fresh-needs-under-the-bench)), and a String in
  production, under `UuidMinter`. A token returned as the answer must never be kept
  in a snapshot member. A value a stage keeps is the stage's own state.
- **The framework keeps no minted instance.** Neither the instance nor an answer
  derived from it is held in a snapshot member, a column or a log by the
  framework. A listener reading `need_resolved` does not log its `address:`
  ([chapter 15](15-listeners-and-telemetry.md)).
- **A minter never raises with content.** Its own exception propagates as raised,
  and its message reaches the run's error column.
- **Derive in the stage, never in a default.** A default only fetches: it neither
  derives nor asks another need, though it may act on the world to get its answer
  ([ADR-0037](../adr/0037-needs-are-facts-companions-are-how-they-are-answered.md));
  what a stage makes of a fresh answer is the stage's own work. The framework
  enforces the self-ask, raising `StageError`: an ask for the same address (name
  and instance) that a running default, directly or through other defaults, is
  already answering, and an ask by name of a declared fresh need whose own default
  is still running. An undeclared inline `need_fresh` ask and a default that asks
  ever-new instances of its own name (`need(:pick) {|i| need(:pick, i + 1) }`)
  are not caught and run until the stack overflows. Every other default that asks
  a need is not enforced, remains off the golden path this guide teaches, and a
  review should flag it.

## A default holds plain code

A need's default holds what non-journey code would have written for the same
fact ([ADR-0040](../adr/0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md)):

```ruby
need(:now, fresh: true, as: Time) { Time.current }   # Podhost::Journeying
```

- **`Time.current` is the default for an instant.** A default never reads
  `journey_concierge`, `Journey.clock` or `Journey.now`: the concierge
  schedules waits and is not the domain's clock, and the framework's clock is
  what its own stamps read. The `Journey/ConciergeInDefault` cop reports each
  in a need's or companion's default, and `Journey/ImplicitWorld` lets a need's
  default read the clock and draw randomness, as it does nowhere else in a
  journey.
- **A companion's default never reads the time to fix a value into its
  collaborator.** It may hand the collaborator a clock to call later:
  `companion(:limiter) { RateLimiter.new(clock: -> { Time.current }) }`, or
  `clock: Time`. A cutoff the journey decides is a need passed on each call.

**One need may run another's default block** with `default_of:`, or its alias
`same_as:`. For example, with an application module that declares the time
once:

```ruby
module Clocked
  extend ActiveSupport::Concern
  included { need(:now, fresh: true, as: Time) { Time.current } }
end

class NoteArchiveSweep
  include Podhost::Journeying
  include Clocked
  stage def sweep_expired_notes = sweep_expired(swept_at: time_swept_at)
  need(:time_swept_at, as: Time, default_of: :now)
end
```

- **Only the block is shared.** `:time_swept_at` runs `:now`'s block on the
  asking journey as its own default, under its own address. It never asks
  `:now`, so `provide(:now) { t }` does not answer it, and a reader traces it
  by name: `:time_swept_at` → `:now` → `Time.current`.
- **Each need keeps its own options.** `fresh:`, `as:` and the `@` form
  are never copied; declare each on the need that wants it.
- **A chain resolves to its last block.** `need(:a, default_of: :b)` with
  `need(:b, default_of: :now)` runs `:now`'s block.
- **The order of the lines does not matter.** The shared block is found on
  each read, against the needs the class declares by then, so a class may name
  a need a module it includes further down declares. The class's first drive
  resolves every one, and refuses with `StageError` a name nothing declares, a
  named need with no block, a cycle (blamed on the need it returns to), and a
  block taking an instance (`{|id| … }`) shared onto a need that is asked bare.
- **A sharing need names a need and has no block of its own.**
  `need(:x, default_of: :now) { … }`, `default_of:` and `same_as:` given
  together, `default_of: nil` and `default_of: :@now` each raise
  `ArgumentError` where they are written.

## Asking the time

The application declares `:now` once, in `Podhost::Journeying`:
`need(:now, fresh: true, as: Time) { Time.current }`. A journey never asks `:now`
for an instant it keeps. It names each instant and shares `:now`'s default
([ADR-0040](../adr/0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md)):

```ruby
class NoteArchiveSweep
  stage def sweep_expired_notes
    @swept_count = 0
    sweep_expired(swept_at: time_swept_at, measured_from: time_measured_from)
  end

  def sweep_expired(swept_at:, measured_from:)
    expired = need(:expired_notes, as: [ShowNote]) do
      note_repository_maker.call(account_id: @account_id)
        .pertinent_until_before(measured_from - @grace)
    end
    # …
  end

  companion(:note_repository_maker) { Podhost.method(:note_repository) }

  need(:time_measured_from, as: Time, default_of: :now)
  need(:time_swept_at, as: Time, default_of: :now)
end
```

- **Name the instant.** A stamp is `:time_` plus the column it writes; the instant
  a run measures from is `:time_measured_from`. Declare each `as: Time`.
- **Prefer a need that is not fresh.** A stamp is asked by the stage that writes
  it, at the moment it writes it, and read once there. Declare it after that
  stage.
- **The instant a run measures from is held by a method.** `:time_measured_from`
  is asked by the first stage that needs it, and the method that wraps it keeps
  it (`@time_measured_from ||= need(:@time_measured_from)`), so every window in
  the run measures from one instant. Derive each cutoff from it in the stage,
  never in a default. `ArchiveSweep` and `ArchiveCycle` each wrap one;
  `NoteArchiveSweep` reads it once and passes it down.
- **A stamp crosses into an enactment in its payload**, so the enactment reads no
  clock:

  ```ruby
  docket payload: -> { { answered_at: time_answered_at } }
  stage enact def stamp_response!(answered_at:) = own_response&.update!(answered_at:)

  need(:time_answered_at, as: Time, default_of: :now)
  ```

- **A row's timestamp is asked like any instant.** A stage never reads
  `journey_lodging.lodged_at`, `created_at` or `updated_at` itself; it names the
  instant, and the need's own default reads the row:

  ```ruby
  need(:time_run_started, as: Time) { journey_lodging.lodged_at }
  ```

  The need is asked by the stage that stamps, once the run has a row.
  `Journey/ImplicitWorld` flags those reads in a stage, on any
  receiver: `.lodged_at` is built in, and a host's cop configuration adds ActiveRecord's under
  `RowStamps`. A collaborator's row read through a journey is held in `Held`, as
  the cop's doc says.

- **`need_fresh` is for a question one attempt asks more than once**, such as a
  poll in a loop. Ask `need_fresh(:now)`, or a fresh need of the journey's own, in
  that loop.
- **A retry asks again, and so does a resume.** A reader holds no answer, so a
  retried stage stamps a later instant. A value that must be the same across a
  retry is held where the stage puts it: an ivar on the in-memory journey, or a
  snapshot member to survive a resume in a new process.
- **On the bench**, a spec states each instant, `provide(:time_swept_at) { t }`, or
  `provide(:time_swept_at) { clock.now }` with `elapse`
  ([chapter 16](16-testing.md#asking-the-time)). An unprovided `as: Time` need
  reaches a stand-in whose finding names the `provide` to write.

## Naming the outside world

A journey reads the world only through its needs, its companions and its
constructor inputs, so a spec can state every input. Randomness, the clock and
configuration are read in a need's default, named for the fact the journey wants
([ADR-0040](../adr/0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md)).
The process environment, files and the network are read by a companion, or arrive as
constructor inputs.
The default holds the plain call, so the algorithm keeps its idiom: `candidates.sample`
stays `candidates.sample`, and what changes is that the choice has a name.

| Telltale | Before (in a stage) | After |
|---|---|---|
| `sample` | `@reviewer = reviewers.sample` | `@reviewer = picked_reviewer` · `need(:picked_reviewer) { reviewers.sample }` |
| `shuffle` | `@order = notes.shuffle` | `@order = shuffled_notes` · `need(:shuffled_notes) { notes.shuffle }` |
| `rand`, `SecureRandom` | `jitter = rand * 0.25` | `jitter = need_fresh(:retry_jitter)` (asked once per round) · `need(:retry_jitter, fresh: true) { rand * 0.25 }` |
| `Time.current` | `record.update!(stamped_at: Time.current)` | see [Asking the time](#asking-the-time): `need(:time_stamped_at, as: Time, default_of: :now)` |
| `ENV`, a setting | `cap = ENV.fetch("MAX_NOTES_PER_EPISODE").to_i` | a `Configuration` setting, read in a need's default: `need(:max_notes_per_episode) { Podhost.max_notes_per_episode }` |

- **Name the choice, not the source.** `:picked_reviewer`, never `:random`. A spec
  then states the premise, `provide(:picked_reviewer) { second_reviewer }`, rather than
  an index or a seed.
- **A draw is asked by the stage that uses it.** Declare it fresh only when
  one attempt draws more than once, such as a jitter per retry round.
- **The default is the plain call.** Declare no generator companion: an isolated
  spec provides the draw, and an integrated walk draws from the process, as it
  reads process time. `Journey/ImplicitWorld` reports a draw in a stage, an
  enactment or a helper even when it is handed `random:`.
- **A draw survives neither a retry nor a resume.** A retried stage asks again and
  draws again, and so does a run resumed in a new process. A
  choice a later stage must see is a snapshot member, written by the stage that drew
  it and read by a later one ([ADR-0008](../adr/0008-snapshots.md)). The resume spec
  crashes the consuming stage, never the drawing one, and answers a second ask
  differently, so a re-draw would show. The journey is durable, since a crash needs
  a row to resume from:

  ```ruby
  class ReviewerAssignment
    include Podhost::ActiveModelJourney
    snapshot :reviewer_id

    stage def pick = @reviewer_id = picked_reviewer.id
    stage def notify = notify_reviewer(reviewer_id: @reviewer_id)
    enact def notify_reviewer!(reviewer_id:) = reviewer_notifier.notify(reviewer_id)

    need(:reviewers) { Reviewer.all.to_a }
    need(:picked_reviewer) { reviewers.sample }
    companion(:reviewer_notifier) { ReviewerNotifier.new }
  end
  ```

  ```ruby
  it "keeps the reviewer it picked across a crash in the stage that notifies" do
    picks = [second_reviewer, first_reviewer]
    provide(:picked_reviewer) { picks.shift }
    retrace(to: :notify)
    resumed = crash_in(:notify).resume
    resumed.continue

    expect(resumed).to have_enacted(:notify_reviewer).with(reviewer_id: second_reviewer.id)
    expect(resumed).to have_needed(:picked_reviewer).once
  end
  ```

- **What a cop cannot see, a review looks for.** `Journey/ImplicitWorld` reports the
  telltales its class doc lists, inside journey classes, except where its class doc
  exempts them (a need's default, for randomness, the clock and globals; a
  companion's default, for all but the clock, and a clock it hands on;
  `initialize`, for globals; a constant assigned at load, for files), and holds the
  rest in `Held`. It cannot see a read
  through an injected receiver (`generator.rand`, `clock.now`), a read inside a
  collaborator, an ambient `Time.zone` used as a value, or ordering that varies run
  to run (`.first` with no `order`, `object_id`).

## Resolution rules that matter

- **The block is the production default** — unprovided, the block runs. It is not a
  fallback for a broken provisioner; it is how production works.
- **Ladder**: the provisioner's answer (`for_need(need)` when it answers that,
  else `provisioner[:name]`) → an inline block → a registered macro block (its
  own, or the one it shares through `default_of:`) → the
  raw `name!` method
  ([ADR-0007](../adr/0007-the-mediation-convention.md)) → raise
  `Journey::UnmetNeed` (a `StageError`: a missed input seam is a logic error the
  snag path never swallows).
- **`nil` from a provisioner means unprovided**, so resolution falls to the
  default. A plain Hash is a condoned provisioner and answers `nil` for every key
  it never had; treating that as a provision would silently swallow a default —
  including one that writes a durable record. The trade: a provisioner cannot
  deliberately provide `nil`; a need whose value may legitimately be nil says so in
  its own block.
- A bodyless `need :thing` is a **stated hard dependency**: nothing provides it →
  `UnmetNeed` is the documented, intended outcome.
- **`as:`** tags the need with an archetype
  ([ADR-0024](../adr/0024-archetypes.md)) for metadata and tooling; resolution does
  not validate against it.
- `charter :needs` holds the journey to its macro-declared key set (`UndeclaredNeed` for a key the
  macro never declared — distinct from `UnmetNeed`). It is the **later** of the two
  charter axes, and deliberately so: a journey with inline `need` calls cannot take it,
  because an inline need is a key the macro never declared. Bare `charter` takes every
  axis, so it is what a journey graduates to once its needs are all macro-declared
  ([chapter 5](05-enactments.md)).
- **Hoist `need` calls toward the top of stage bodies** where practical: a retry
  re-enters the stage from the top, and hoisted needs mean minimal repeated work.
  A retry is a new attempt that asks every address again, so hoisting saves the
  work between the asks, not the asks themselves.

## Companions: the collaborators a journey travels with

A **companion** is a collaborator — an adapter, a store, a repository, a maker —
that a need's default asks its question of:

```ruby
companion(:transcriber) { Podhost.transcriber(account_id:) }
companion(:summarizer, optional: true) { Podhost.summarizer(account_id:) }

stage def transcribe
  @transcript = need(:transcript) { transcriber.transcribe(audio: @audio, language:) }
end
```

- **The declaration defines a private reader.** The block is the production
  default, so every companion traces to a definition in client code. A bodyless
  `companion :thing` states that the outfit must answer it.
- **Ladder**: the outfit's `companions` answer → the declared block → raise
  `Journey::UnmetCompanion` (a `StageError`, like `UnmetNeed`). As with a need,
  `nil` from the outfit means unanswered.
- **`optional: true`** admits `nil` and adds a private predicate
  (`summarizer?`), which resolves the companion to answer. A required
  companion that resolves to `nil` raises `UnmetCompanion`.
- **Lazy, memoized, never snapshotted.** A companion resolves on its first read
  and stays resolved for the life of the in-memory journey. No snapshot carries
  it, so a restored journey resolves its companions again on first read. Each journey holds its own: an excursion's
  child resolves its companions on its own reads, through the outfit it wears.
- **A journey lives no longer than the unit of work that resolved its
  companions.** A companion is resolved once per in-memory journey, never per
  request, so an in-memory journey carrying user-scoped companions does not
  outlive the request or job that built it; a run that must continue later is
  restored, and resolves them afresh.
- **A companion's default is cheap and idempotent.** It runs again on every
  restore, so it builds or looks up a collaborator and does nothing else.
- **Not an ask.** A companion read is never journaled, never notified to a
  listener, never answered by the provisioner, and never charted as a read. The
  sweep lists a class's companions as inventory.
- **A need's default may use a companion; neither a need's default nor a
  companion's ever asks a need** ([ADR-0037](../adr/0037-needs-are-facts-companions-are-how-they-are-answered.md)).
  A companion's default may read the journey's identity and input and
  other companions. Asking a need from a companion's default raises `StageError`, so a chain of
  needs cannot form through a companion. A default that reads itself, directly or
  through other companions, raises `StageError` too.
- **A companion is a collaborator, not a free pass to read the world**
  ([ADR-0044](../adr/0044-a-companion-is-how-a-fact-is-answered-never-a-way-to-read-the-world-unseen.md)). A call on
  one that returns outside data the journey branches on, such as
  `note_repository.find(*ids)` or a store's `fetch`, is a read, and a plain method
  body that makes it has an undeclared seam. Name the read as a need whose default
  asks the companion, `need(:drafts) { note_repository.find(*ids) }`,
  or hand the result straight to an `enact` or `excurse`.
  `Journey/UndeclaredWorldRead` reports a read verb on a companion, a repository,
  store, adapter or policy, or an ActiveRecord constant, outside those places, and
  holds the rest per file in `Held`, as `Journey/ImplicitWorld` does.
  [ADR-0005](../adr/0005-needs-substitute-collaborators-never-authority.md),
  [ADR-0037](../adr/0037-needs-are-facts-companions-are-how-they-are-answered.md)
- **A companion's default resolves through the application's own service
  surface**, with the identity the journey was given. In Podhost that is a
  facade accessor such as `Podhost.transcriber(account_id:)`. The
  benchmark journeys resolve theirs through
  `Benchmarks::PaidTranscribers`, outside the subscription-checked, metered factory: a
  benchmark has no account, its input is vetted public-domain sample audio, and
  nobody's quota is spent.
- **Only a test harness, an evaluation harness such as the benchmark, or
  an adapter driving its own private journey answers companions.** The ambient
  seed a host configures at boot keeps `NullCompanions`, which answer nothing,
  so every companion runs its block; a host never configures companions through
  the outfit ([chapter 11](11-outfits.md)). An adapter driving its own private
  journey answers that journey's companions with collaborators it was itself
  constructed with: a transcription adapter hands its `Request` the gateway and
  retry policy it holds, inside the subscription check and metering that wrap the
  adapter. An outfit-supplied companion bypasses the application's service
  surface, so it never stands in for anything that enforces subscription,
  entitlement, or identity.

A companion declared in a parent class is inherited, and a name is a need or a
companion, never both: declaring one over the other raises `StageError`.

## A companion's declared surface

A companion lists the methods the journey touches on it, by what each does to the
world ([ADR-0044](../adr/0044-a-companion-is-how-a-fact-is-answered-never-a-way-to-read-the-world-unseen.md)):

```ruby
companion :note_repository, queries: %i[find including_drafts],
                            commands: %i[store remove],
                            transactions: %i[relaunch]
```

- **Lists name methods; they declare nothing else.** Every `need`, `enact` and
  `transact` still traces to a declaration of its own kind, in block form in a
  method body or as a class-level declaration with a default. Listing `find`
  never makes `note_repository.find` a need.
- **The surface is closed.** A companion that names any method is held by the
  test bench to those lists: a send in none of them raises
  `UndeclaredCompanionUse` (a `StageError`), naming the method. A companion that
  names none is open and nothing polices it.
- **Where each kind may be called.** A `queries:` method is callable inside a need's
  default (inline, declared, or `need def`), where the answer is a named fact. A
  `commands:` or `transactions:` method is callable inside an `enact` or `transact`
  action, where the effect is a named handover. A command or transaction anywhere
  else raises and says which declaration to write; a query is also admitted inside
  an action's block, where the guard does not distinguish it from the action's own work. A transaction is a command that returns a
  receipt.
- **A two-sided contract.** The surface is all the journey will use (the guard
  raises on anything else) and all the companion must offer: a real adapter, fake,
  decorator or provisioner standing in answers every declared query, command and
  transaction. A host can resolve each companion of every journey it owns and check it answers its
  lists.
- **The block between is the impedance-matching layer.** A need is in the journey's
  vocabulary; a query is the collaborator's. The default block renames, reshapes,
  validates, and may call several queries to answer one need. The pairings are
  many-to-many, and the surface never says which declaration uses which:

  ```ruby
  companion :note_repository, queries: %i[including_drafts find]

  need(:draft_titles) do
    drafts = note_repository.including_drafts
    pinned = note_repository.find(*pinned_ids)
    (drafts + pinned).uniq(&:id).map(&:title).sort
  end
  ```

- **Only the first hop is checked.** The body of a need default or an
  `enact`/`transact` action is a hole in the guard, where the real companion is
  used freely:

  ```ruby
  need(:stale_drafts) { note_repository.find(*ids).select(&:draft?) }
  enact(:discard_drafts) {|ids:| note_repository.find(*ids).each(&:destroy) }
  ```

  The marker for "inside a hole" is fiber-local, so it follows helpers the body
  calls. A companion's own default block is a hole too, since it builds the
  collaborator.
- **A closed surface favors named domain methods.** A companion exposing
  `where`, `find_by` and everything they chain into is the root of an
  infinite-depth chain, and a list of its entry points inventories nothing. The
  surface reads best as the one query, one write and one transaction the journey
  wants (`pertinent_until_before(at)`, `store(note)`), each defined on the
  companion's real class. That is generally better design for the domain models
  outside journeys as well. An ActiveRecord constant declares the entry points
  the journey calls, `queries: %i[where]`; the relation it returns is the hole's to use.
- **The guard is the test bench's.** Production resolves the companion itself,
  unwrapped. A rule that must hold for every access sits in a decorator of the
  companion ([ADR-0039](../adr/0039-a-gate-applied-to-every-access-sits-in-front-of-the-resource.md)),
  never in the guard.
- **`charter :companions`** asserts that every companion of the journey declares a
  surface; one that names no list is an `ArgumentError` where it is declared, or
  where the charter is, whichever comes second. It is inherited. A bare `charter`
  covers companions along with enactments and needs, and `charter :companions`
  narrows to the one axis.
  A host can hold every journey that declares companions to charter them.


- **Telemetry and error reporting are description, never companions.** What a
  journey says about its work (`safe_emit`, `report_trouble`) reaches the
  process-wide telemetry or `Podhost.error_reporter` fresh at the moment of
  saying. Nothing is read back, so there is no answer for a spec to state or a
  resumed run to ask again; a spec observes the report by overriding the
  reporter (`Podhost.overrides.with(:error_reporter, reporter)`). Hand-offs
  carry the trouble's class and backtrace, never its quoted message.

## What is never a need or a companion

**Authority is enforced at the resource.** Subscription, entitlement and identity must hold
for every access, and the callers that reach a resource multiply and hold collaborators
that go stale, so the refusal sits where every access passes: `AccountServicesFactory`
hands out every transcriber, the note repository, the audio store and the preference
store behind a subscription check made at use
([ADR-0039](../adr/0039-a-gate-applied-to-every-access-sits-in-front-of-the-resource.md)).
A seam is where a spec or a configuration answers for the world; production drives
with the `NullProvisioner`, so a need's default is its production answer
([ADR-0005](../adr/0005-needs-substitute-collaborators-never-authority.md)).
A journey reads the subscription as a fact: `subscription_live?` or `ensure_subscribed!` (from
`Podhost::Journeying`), an inline `need(:subscription_live)` whose default asks
`Podhost.subscribed?`. The fact buys an early exit; the duty of refusing stays
with the factory's check. A durable run takes that exit in `embark` and again as it
resumes (`SubscribedRun`; see ADR-0039). A host's cop can flag a subscription
manager or a direct subscription read inside a journey.

A duty's scope, such as the rows an account purge or an archive sweep reaches, may be an
ordinary need: a provided `[]` narrows only the example that provides it. Give its
default a seam test, a `type: :model` example that runs it against real rows, and a
`passthrough` leg in its journey group: the strict sweep reports a need no example
passed through, and the model example does not count toward it.

## How it's tested

`type: :journey` groups install a raise-on-unprovided standing provisions layer
([chapter 16](16-testing.md)); specs line up `provide`s instead of mocking:

```ruby
RSpec.describe Podhost::FeedReconciliation, type: :journey do
  subject(:run) { described_class.new(account_id:) }

  it "asks the summarizer about the contested candidates" do
    provide note_repository: repository, summarizer: summarizer
    provide(:candidates) { [draft, duplicate] }
    provide verdict: reconciliation_verdict

    run.traverse!

    expect(run).to have_enacted(:confirm_notes).with(notes: [draft])
  end
end
```

- `provide(**pairs)` for standing values; `provide(:name) { |journey| … }` when the
  value depends on journey state, re-run on each read.
- **Unprovided needs raise even when they have a default block** — a missed seam
  fails loudly rather than quietly reaching the world. A walk provides each need
  the stages it drives will read, and no others.
- Prefer **fakes** (an application's own `Fakes::Transcriber`, `Fakes::NoteRepository`,
  and so on) over doubles; provide a block that calls the real collaborator when an
  example asserts on call counts — a static value would bypass the call entirely.
- Every journey with a subscription check also keeps one `type: :model` spec driving the
  real subscription check — the provisioner seam is how journey specs run at all, so the
  check that refuses a run without a subscription is proven below it.

## Pitfalls

| You wrote | Instead |
|---|---|
| `Podhost.note_repository(...)`, `Time.current`, or a flag read in a stage body | A `companion` for the collaborator; a `need` for the fact read from it — macro for whole-journey facts, inline for one-stage reads. An instant is `need(:time_checked, as: Time, default_of: :now)`, read by the `:check` stage |
| `journey_concierge.now`, `Journey.clock` or `Journey.now` in a need's default | `Time.current`; share one application-wide default with `default_of:` |
| `need_fresh(:now)` asked once per run | A named need that is not fresh: asked by the stage that writes a stamp, or wrapped in a method that holds the instant a run measures from ([Asking the time](#asking-the-time)) |
| `n.days.ago`, or a `clock:` in the constructor and `need(:cutoff) { … }` | `need(:@time_measured_from, as: Time, default_of: :now)` behind a method that holds it; the stage derives `time_measured_from - n.days` |
| `Time.current` in an enactment's body | Its stamp named as a need, carried in through `docket payload:` |
| A handle (adapter, store, repository, maker) declared with `need` | `companion` |
| A companion's default that asks a need | Read the journey's identity and input there; ask the need in the stage |
| A need's default that asks another need | Ask both in the stage. Under strict it can show up as a `need_reasked` finding: the default resolves the other need once, and the stage then asks it again. One that asks the same address it is answering, directly or through other defaults, or a declared fresh need asked by name inside its own default, raises `StageError` |
| `need(:x)` inside a loop | `need(:x, item.id)` |
| `attr_writer` + resolving `initialize` + `||=` readers | `companion`s for collaborators, macro `need`s for facts; both survive `find`-resume |
| A subscription/entitlement check behind a need | Read the fact for an early exit; the refusal sits at the resource ([ADR-0039](../adr/0039-a-gate-applied-to-every-access-sits-in-front-of-the-resource.md)) |
| An account purge's or a sweep's scope as a need with no seam test | A `type: :model` example running its default against real rows, and a `passthrough` leg |
| A default whose effect must not repeat | A `transact` ([chapter 5](05-enactments.md#a-result-the-journey-reads-need-or-transact)), once it is built |
| A provisioner answering `nil` to mean "provide nothing" | `nil` means unprovided; provide a sentinel or null object |
| Mocking a collaborator in a journey spec | `provide` a fake |
