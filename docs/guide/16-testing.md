# 16. Testing: `Journey::TestBench`

The payoff the whole seam architecture buys: journey logic tests are
**straight-line, deterministic, fully isolated, and fast** — no mocks, no spies,
and usually no stubs. Inputs are provided, effects are read off a journal or a
manifest, whole children are provided past, mail is really posted, and time moves
only when the spec moves it.

A journey's spec is a set of **travelogs** — named stories of one walk each — and
**retraces** to the checkpoints those stories lay down. A starting state is never
hand-assembled; it is earned by walking there ([ADR-0028](../adr/0028-a-starting-state-is-earned-by-walking.md)).

> If a `type: :journey` spec reaches for `allow(Thing).to receive(...)`, that is
> not a stubbing choice — it means a seam is missing. `provide` the value
> instead, or add the `need`/`enact` the journey is missing to read or write
> through.

> A spec of an application journey never explains the bench; the framework's own
> specs may cite its internals. A comment that needs to explain bench mechanics
> is a finding for [`testing-findings.md`](../testing-findings.md), not a comment; a
> comment that needs a design reference cites this guide, the glossary or an ADR.
> A host can hold the specs of its journeys to that with a lint: no comment in them
> cites a section (`§G`) or a numbered code (`kind 3`, `rung 4`, `lesson 3`).

## The smallest complete example

```ruby
class WelcomeSequence
  include Journeys::Journey

  snapshot :message
  companion(:outbox) { Queue.new }

  def initialize(recipient:) = @recipient = recipient

  stage def compose = @message = need(:greeting) { "Welcome, #{@recipient}!" }
  stage def deliver = record_message(body: @message)

  enact def record_message!(body:) = outbox.push(body)
end
```

```ruby
RSpec.describe WelcomeSequence, type: :journey do
  given { { recipient: "Ada" } }

  provide(:greeting) { "Welcome, Ada!" }

  it "greets the recipient" do
    welcome_sequence = retrace

    expect(welcome_sequence).to be_finished
    expect(welcome_sequence).to have_enacted(:record_message).with(body: "Welcome, Ada!")
  end
end
```

`given` names the constructor keywords the subject is built from
([`given`: one verb, three scopes](#given-one-verb-three-scopes)).
`:greeting` is provided because a scout starts isolated
([ADR-0030](../adr/0030-a-scout-starts-isolated.md)): an unprovided need no longer
falls through to its own production default during a retrace, it falls to a
stand-in, which strict diagnostics catch the moment anything reads it.
A bare `retrace` — no `to:`, no `travelog:` — still walks the whole implicit `:default`
travelog (`traverse`, nothing more), which every file has; only a need's own default no
longer runs without being asked for. That is the floor every other feature in this
chapter builds on.

## `type: :journey`, or `type: :model`?

Two different claims, and a real spec file usually makes both about the same
class:

- **`type: :journey`** proves the class's own logic — every need and every
  enactment is provide-addressable, every stage does what it says — in
  isolation from the world: no database, no real transcription request, no mail actually
  delivered, except where a `passthrough` leg deliberately opens a seam to its real
  default. This is where almost all of a journey's coverage lives.
- **`type: :model`** proves what only really happening can prove: a row was
  actually written and survives a reload, a transaction actually rolled back,
  a real default computed the right thing end to end, and anything that moves
  process time. It drives the journey for real — `described_class.new(...).traverse!`
  — and reads a database or a real collaborator afterward.

A spec file for `SubscriptionStart` is the pattern to copy: one
`RSpec.describe SubscriptionStart, type: :journey` block covers every seam with
nothing touching the database, and a second, sibling `RSpec.describe
SubscriptionStart, type: :model` block in the same file drives the journey for real
and asserts the row that actually gets created and the feed hooks that actually
get installed. Neither replaces the other — the `type: :journey` group would
still pass with the real write swapped for a stub; the `type: :model` group is
what proves it wasn't.

One placement rule goes with it: keep the two as **top-level siblings**, never
one nested inside the other. A `type: :journey` group's `around` hook wraps
the whole group in the bench's standing outfit — exactly the isolation a
`type: :model` group exists to drive past.

### Proving a default by itself: `need_default`

A need's default reads the world, so it is proven in a non-journey group.
`need_default(journey, name, *instance)` runs it on a journey as the journey
would, with nothing provided: the declared block, its own or the one it shares,
or the raw `name!` method.

```ruby
RSpec.describe Podhost::EpisodeImport, type: :model do
  it "starts when its row was created" do
    started = Time.utc(2026, 5, 1, 9)
    run = written_at(started) { persisted_run(account_id: "test_account", stage: "persist_notes") }

    expect(need_default(run, :time_run_started)).to eq(started)
  end
end
```

A `type: :journey` group refuses `need_default` with an `ArgumentError`, since an
isolated example never runs a default on the world; a `passthrough` leg is how a
journey example opens one. The helper sits on `Journey#journey_default_for`, the
public machinery that answers the same question.

### When an effect writes the host's own tables

Some enactments write the host's tables directly, and maybe an adapter too. The
ActiveRecord write has nothing for a fake to stand in for; only the adapter is a seam.
`CancellationCascade#abandon_runs!` is one. It ends every run still walking under a
cancelled subscription: the host's own runs in their tables, and the runs another
system keeps itself through the host's reconciliation-run store:

```ruby
stage def end_runs = abandon_runs(account_id:)

enact def abandon_runs!(account_id:)
  InFlightRuns.for(account_id:).abandon_all(reason: :subscription_lapsed)
end
```

The cascade's spec covers it in three layers. Each proves something the other two can't:

- **The isolated example asserts the handover.** The enactor filed it and ran nothing,
  so the example claims the payload and leaves the run table alone:

  ```ruby
  it "hands over the account whose runs walked under the cancelled subscription" do
    expect(walk(:end_runs)).to have_enacted(:abandon_runs).with(account_id: "test_user")
  end
  ```

- **A `passthrough` leg per seam proves the real default runs.** In the same
  `type: :journey` group, `passthrough :abandon_runs` opens that one seam, so the real
  action writes the real table while every other seam stays shut, and the bench's
  passthrough guarantee fails the example if the seam never fell through to its
  default. An action that raises fell through all the same: its crossing is
  journaled at rung `:ran` with `escaped:` naming the error's class, never its
  message, and the stage snags as it would without the bench. One claim per place
  it writes is enough:

  ```ruby
  passthrough :abandon_runs do
    it "ends the account's runs for real, as a lapsed subscription" do
      run = persisted_run(account_id: "test_account", stage: "fetch_audio")

      walk(:end_runs)

      expect(Podhost::EpisodeImport::Record.find(run.id))
        .to have_attributes(failed: true, abandonment_reason: "subscription_lapsed")
    end

    # ...
  end
  ```

  The leg also has a `context` that overrides the host's reconciliation-run store
  with a fake and claims the other system's runs end too, and that another account's are
  left alone. The cascade's other seam, `uninstall_feed_hooks`, has its own leg against
  the accompanied fake hook store.

- **The sibling `type: :model` group proves what only a persisted journey can.** It
  opens a real cascade with `CancellationCascade.open!` and drives it with `traverse`, so
  the cascade has a row of its own and every stage commits before the next. That is
  where the file shows the cascade is never among the runs it ends, that it stands down
  when a new subscription arrives between stages, and that an outage in the other system's store parks it
  with the host's own runs already ended:

  ```ruby
  it "parks at end_runs having ended the host's own runs, and finishes once the store answers" do
    run = parked_run
    cascade = open_cascade

    with_overrides(feed_reconciliation_store: unreachable_store) { cascade.traverse }

    parked = described_class.find(cascade.id)
    expect(parked).to be_snagged.and be_at(:end_runs)
    # ...
    expect(Podhost::EpisodeImport.find(run.id)).to be_over

    expect(described_class.find(cascade.id).traverse).to be_succeeded
  end
  ```

Drop any one layer and something goes unproven: without the handover example the
stage's own logic is only ever seen through a real write; without the passthrough leg
the action is never run under the bench at all; without the `type: :model` group,
nothing shows what a commit, a reload or another writer does to the journey.

## What `type: :journey` installs

Tagging a group `type: :journey` installs the **standing outfit** every example in it
wears until a scout of its own dresses it — the same bench, whether or not the example
ever calls `retrace`:

- **provisions** that raise `UnmetNeed` on any unprovided need, even one with a default
  block, so a bare traversal cannot quietly reach the world;
- **accompaniments** that raise `UnmetCompanion` on any companion the example did not
  `accompany`, for the same reason;
- a **`PassthroughEnactor`** that records every handover and executes nothing, unless a
  name is explicitly passed through;
- a **`TestConcierge`** on the example's one **`clock`**, a virtual clock starting at
  `Time.utc(2000, 1, 1)` that every scout shares; it never blocks, never books, and
  never advances on its own, and the bench binds the framework's stamps to it with
  `Journey.clocked`, which an example never calls itself
  ([Asking the time](#asking-the-time));
- a **`SequentialMinter`** of its own for each example, numbering a bare traversal's
  fresh asks 1, 2, 3, … per name
  ([Fresh needs under the bench](#fresh-needs-under-the-bench));
- **strict diagnostics** — every crossing that stood in for a real answer or went
  unread is a finding, raised or warned depending on which (see
  [Strict diagnostics](#strict-diagnostics) below).

`PassthroughEnactor` carried the name `TestEnactor` until 2026-09-09. The new name says
what the double does beyond recording: a name passed through runs its action for real.

A scout wears its own kit, isolated from the moment it is built
([ADR-0030](../adr/0030-a-scout-starts-isolated.md)): `retrace` replays a travelog
with nothing reaching a real collaborator unless something in the spec named it. A
need nothing provided still falls to an archetype or a stand-in during that replay,
exactly as it would anywhere else, and an enactment on the way to the target stays
intercepted. Provide what an earlier stage reaches for, or pass
`retrace(integrated: true)` when the example's own point is proving those earlier
stages for real.

Give the group a **`given`** (or, where construction needs more, an explicit
`subject`). RSpec's implicit subject is `described_class.new` with no arguments, which
fails for a journey whose constructor takes required keywords. Scope fixture-building
`before` blocks that install instance-level overrides *out* of any outer `describe` a
`type: :journey` sibling shares.

### Standing answers

An application declares its own **standing answers** — the values every
`type: :journey` group starts with, until its own `provide` shadows them —
through one seam, called once, at load time:

```ruby
JourneyTestBenchSupport.configure do |bench|
  bench.register(:note_repository) { MyApp::Fakes::NoteRepository.new }
  bench.companion(:transcriber) { MyApp::Fakes::Transcriber.new }
end
```

`configure` yields two verbs over two registries. `bench.register` backs the lowest
rung a need resolves against: below an example's own `provide`, a travelog's, and a
group's (the three scopes in
[`provide`: one verb, three scopes](#provide-one-verb-three-scopes)). A standing
answer is what a need falls back to once none of those three said anything about it —
a group's own `provide(:name) { … }` shadows it for every example in that group, and
an example's or a travelog's own `provide` shadows that in turn. `bench.companion`
backs the same rung for companions, beneath every
[`accompany`](#accompany-one-verb-three-scopes). The two registries are separate, so
one name may be registered in both — a need of one journey and a companion of
another. An example's bare reader for a name in both reads the companion when the
described class declares it one, and the need otherwise. `configure` may run more than
once; each call adds to the same registries. A `type: :journey` example that
runs before anything ever called `configure` raises a clear error, so require the file
that calls it right after requiring the bench itself.

A second seam covers per-example setup that has to run before anything else in the
example — a host global a fake stands in for, reset ahead of the example's own
`before` blocks and `provide`s:

```ruby
JourneyTestBenchSupport.before_each { MyApp.telemetry = MyApp::Fakes::TelemetryAdapter.new }
```

Unlike a standing answer, this is not something a need resolves against on demand —
it is an imperative step that runs every time, whether or not the example ends up
needing it.

A third seam covers reading telemetry back: `have_emitted` (below) cannot name an
application's own telemetry facade directly, so an application declares how to read
it once, the same way it declares its fakes, naming the envelope its own `emit` adds
to every event so `have_emitted(...).with` can leave it out:

```ruby
JourneyTestBenchSupport.telemetry_events(envelope: MyApp::Telemetry::ENVELOPE_KEYS) do |name|
  MyApp.telemetry.events_named(name)
end
```

## The grammar

```ruby
RSpec.describe Podhost::FeedReconciliation, type: :journey do
  subject(:feed_reconciliation) { described_class.new(account_id:) }

  provide(:subscription_live) { true }

  travelog :a_merge, ends_at: :apply_results do
    provide note_repository:, summarizer:, candidates: [draft, duplicate], verdict: reconciliation_verdict
    traverse to: :ask_summarizer
    checkpoint :two_contested
    traverse
  end

  it "confirms what the summarizer cleared" do
    feed_reconciliation = retrace(travelog: :a_merge)
    feed_reconciliation.continue

    expect(feed_reconciliation).to have_enacted(:confirm_notes).with(notes: [draft])
    expect(feed_reconciliation).not_to have_enacted(:soft_deletions)
    expect(feed_reconciliation).to be_succeeded
  end
end
```

- **`travelog(:name, ends_at: nil) { … }`** declares a **bodied** story: what it
  provides, where it traverses to, the checkpoints it lays down. `ends_at:` bounds a
  bare `traverse` (and refuses `to:`/`through:` past it) so a story that would
  otherwise need to post mail to finish doesn't have to. A body runs only when a
  retrace walks it, inside the example retracing it, so it reads that example's `let`s
  and helpers directly.
- **`travelog(:name, from: :parent, at: :point, ends_at: nil) { … }`** declares a
  **branch**: a retrace replays `:parent` to `:point`, then runs this body from there.
  `:point` is a stage of the class — every stage is an implicit checkpoint, counted as
  reached only when the journey stands on it unsnagged — or a checkpoint `:parent`
  itself lays down. `:parent` must be declared before it, in this group or one it nests
  in, and must itself lay the point down or reach the stage: a checkpoint only a
  grandparent lays down is not on the parent's walk. `from:` binds the `:parent` in
  sight where the branch is written, so a nested group that later declares its own
  `:parent` leaves the branch on the one it named; `from: :default` names the class's
  `:default`. A snapshot parent takes a branch only at the stage it parks on. Each
  leg is checked before the next runs, so a branch body never runs from where its
  parent failed to stand:

  ```ruby
  travelog :summarizer_outage, from: :a_merge, at: :two_contested do
    provide verdict: :rate_limited
    continue
  end
  ```
- **`travelog(:name, at:, snapshot: {...})`** declares a **snapshot** story instead — a
  literal starting state no walk reaches, parked directly at the stage named by `at:`.
  `snapshot:` unwraps three optional channels — `attributes:` (a `Journey::Durable`
  class's fields), `error:`, `failed:` — plus any other keys, which become the class's own
  declared `snapshot` members:

  ```ruby
  travelog :ready_to_deliver, at: :deliver, snapshot: { message: "Welcome, Ada!" }
  ```

  ```ruby
  it "delivers the composed greeting" do
    welcome_sequence = retrace(travelog: :ready_to_deliver)
    welcome_sequence.continue

    expect(welcome_sequence).to have_enacted(:record_message).with(body: "Welcome, Ada!")
  end
  ```

  A snapshot travelog has no `from:` (it is always a root), no `ends_at:` and no body
  to drive further — its whole story *is* the stage it parks on, which is also where it
  ends. Naming an undeclared member raises when the travelog is retraced, because
  `Waypoint#park` checks the members against the class. A snapshot travelog can never
  stand a journey in for a stage it hasn't earned the right to hold state for.

  `at:` needs `snapshot:` or `from:` beside it; on its own it raises, because it means
  different things in the two forms.

  `snapshot:` is an argument to `travelog`, evaluated once when the group's class body
  runs, before any example exists: it cannot read a `let` or a helper, so its values are
  fixed at file load, so use literals or constants.

  Every journey class also has an implicit `:default` travelog — provide nothing and
  `traverse` — and it earns a generated whole-trip example. `:default` is the class's
  whole walk, visible from every group describing the class. `travelog :default`
  replaces it, and only the first `type: :journey` group describing the class may
  declare it: a group nested in another such group describing the same class is
  refused, so name its story (`travelog :quiet_walk`) instead. Declaring travelogs under
  other names does not replace it.
- **Where a travelog is visible.** Like a `let`: in the group that declares it and the
  groups nested in it, and nowhere else. A sibling group, or another file describing
  the same class, may declare the same name as its own; one group declares a name once.
  A nested group may shadow an enclosing group's travelog, and every declaring group
  gets its own generated "retraces :name to its end", a shadow's included. A `trip`
  applies to the travelog its group sees, never to a nested group's shadow. Snapshot
  travelogs follow the same rules. Retracing a name, or branching `from:` one, that is
  declared only out of sight is refused, naming each group that declares it among the
  loaded files; move the example or branch into that group, or declare the travelog in a
  group both share. A `retrace(to:)` naming such a travelog walks for a checkpoint of
  that name instead, since a checkpoint may share it, and when none is laid down the
  failure says where the travelog is declared:

  ```ruby
  RSpec.describe Podhost::TranscriptNormalization, type: :journey do
    subject { described_class.new(episode_audio: make_audio(transcript_text: "Hello world")) }

    describe "collapsing blanks" do
      travelog :an_episode do
        start { described_class.new(episode_audio: make_audio(transcript_text: "Hi.\n\n\n\nBye.")) }
        traverse
      end

      it "collapses three or more blank lines to two" do
        expect(retrace(travelog: :an_episode).normalized_transcript.body).to eq("Hi.\n\nBye.")
      end
    end

    describe "stripping noise" do
      travelog :an_episode do    # this group's own; the sibling's is out of sight
        start { described_class.new(episode_audio: make_audio(transcript_text: "Hi.\n\n[music]\nAda")) }
        traverse
      end

      it "drops the music cue" do
        expect(retrace(travelog: :an_episode).normalized_transcript.body).to eq("Hi.\n\nAda")
      end
    end
  end
  ```

  `make_audio` is the file's own helper building a `Podhost::EpisodeAudio`.
- **`start(journey)` / `start { … }`** inside a travelog body builds that travelog's own
  subject in place of the group's `subject`. The block runs in the example, so it may
  build from `let`s and helpers. It must be the body's first verb that needs a journey: a
  body that never calls it starts the group's `subject` on its first such verb, and a
  `start` after that raises "already started". A branch whose parent has started the
  journey inherits it, so `start` in that branch's body raises too. A stage branch point
  starts it too, since its contract checks the parent's standing on that stage. A
  travelog-body `given key: value` or `retrace(given: { key: value })` instead supplies
  constructor keywords, merged over the group's `given` defaults; call-level values
  override body values by key, shallowly. A body's or call's `given` must precede the
  walk and cannot combine with `start`; a `start` ignores the group's defaults. See
  [`given`: one verb, three scopes](#given-one-verb-three-scopes).
- **`retrace(to: nil, travelog: nil, reloaded: false, integrated: false, given: nil)`** replays a
  travelog's chain to a named checkpoint or stage and hands back the scout **standing
  there, isolated** — every stage of the replay, including the target, runs under
  interception unless `integrated: true` says otherwise. `travelog:` names which
  travelog is in play (`:default` when absent); `to:` names where to stop in it, left
  absent to walk it to its end. `to:` resolves lazily: a declared travelog's name, then a
  stage, then a checkpoint the travelog in play lays down — a name that is none of these
  fails once the walk ends without reaching it, with the class's stages listed, so a
  typo'd stage walks the travelog (and calls `subject`) before it fails. A checkpoint
  another travelog lays down is reached by naming that travelog:
  `retrace(travelog: :owner, to: :name)`
  ([ADR-0030](../adr/0030-a-scout-starts-isolated.md)):

  ```ruby
  retrace                              # the whole :default travelog
  retrace to: :download                # :default, stopped at a stage or a checkpoint it lays down
  retrace travelog: :a_merge           # a named travelog, whole
  retrace travelog: :a_merge, to: :ready_to_apply
  ```

  `given:` builds the journey from constructor keywords. It merges shallowly over the
  travelog body's `given`, which merges over the group's `given` defaults, with
  call-level values taking precedence
  ([`given`: one verb, three scopes](#given-one-verb-three-scopes)). Constructor
  keywords describe identity and input; use `provide` for needs and `accompany` for
  companions. A `given` is refused beside an explicit `subject`, for a snapshot travelog
  that builds its own journey, or after the walk has started.

  ```ruby
  retrace(given: { recipient: "Ada" })
  walk(:deliver, given: { recipient: "Ada" })
  ```

  A bare `retrace` with no `to:`/`travelog:` walks the whole story to its end this same
  isolated way. A leg is recorded only while the scout is isolated
  ([ADR-0030](../adr/0030-a-scout-starts-isolated.md)), so an isolated replay records one
  for every stage it replays (an integrated replay records none), and `walk(:late_stage)`
  credits each replayed stage with a leg as well as the walked one. What a retrace that
  merely passes through a stage never has is that stage *under test*: proving one stage's own seam
  needs `walk(:the_stage)`, which runs that stage as the example's subject; proving the
  pipeline stands up for real, end to end, needs `retrace(integrated: true)` said
  explicitly.
  **`reloaded: true`** additionally does a
  `find`-reload of the target before handing it back — for a durable (`Journey::Durable`)
  class only — which is what proves a stage's declared `snapshot` members really
  round-trip through a row rather than merely surviving in memory:

  ```ruby
  run = retrace(to: :transcribe, reloaded: true)
  ```

  The found journey is a new object, bound to the scout, so every matcher reads it:
  `scout_of(run)`, `have_needed`, `have_enacted`, `have_excursed` and `have_received_mail`
  answer from the scout's journal. The same holds for a journey that `reload` hands back
  later, in an example or in a travelog body.

  The `find` runs under the scout's own outfit. A restore asks no need, so a `provide`
  made before or after `retrace(..., reloaded: true)` is honored by the stage that
  reads it, and `have_needed` reports how the found run resolved it there. Mail held
  for the journey does not follow `find` (see [Crashes](#crashes)); post after the
  reload.
- **`walk(stage, travelog: nil, expect: nil, integrated: false, reloaded: false, given: nil)`** runs
  exactly `stage` and hands back the journey — the default way to prove one stage. It is
  `retrace(to: stage, travelog:, integrated:, reloaded:)` followed by one
  `continue(expect:)`, so it records the same legs that pair does, and the walked stage
  itself always runs isolated. It forwards `given:` to `retrace`, where it merges over the travelog body's and the
  group's `given`. `walk(:x)` *runs* `:x`;
  walking *to* a starting state, as
  `retrace(to: :x)` does ([ADR-0028](../adr/0028-a-starting-state-is-earned-by-walking.md)),
  stops just before it.

  ```ruby
  feed_reconciliation = walk(:ask_summarizer, travelog: :a_merge)
  ```

  - **A stage only.** A checkpoint or a travelog's end is refused; reach those with
    `retrace(travelog:, to:)` and `continue`. A travelog declared under a stage's own
    name is refused too, since a travelog name wins over a stage name — rename the
    travelog.
  - **The first arrival.** Like any stage target, the replay stops the first time the
    travelog reaches the stage, so whatever the travelog provides after that point never
    reaches the walked stage. Provide it before the travelog parks on the stage, as this
    chapter's `:a_merge` does with its verdict. A provision nothing reads fails its
    example, so an example that stops short of the stage walks a travelog that leaves
    that provision out. A travelog that provides only after parking must move those
    provisions earlier before its stage can be walked; otherwise the walked stage runs on
    the example's own provisions or a stand-in.
  - **System stages and diversions** are walkable only when the replay lands on them.
    `walk(:embark)` runs the stage a fresh journey already stands on; a diversion the
    replay never reaches fails the retrace as never reached.
  - **`expect:` names where the cursor lands next.** After `walk(:x)` the cursor stands
    on the stage after `:x`, so `walk(:x, expect: :x)` asserts a divert back to `:x` and
    fails on an ordinary commit. A snag, then its retry — an example-level `provide`
    outranks the travelog's, and `continue` is the bench's own verb:

    ```ruby
    provide verdict: rate_limited_verdict
    feed_reconciliation = walk(:ask_summarizer, travelog: :a_merge, expect: be_snagged)
    provide verdict: reconciliation_verdict
    continue(expect: :apply_results)
    ```

  - **Arranging something before the stage runs** — posting mail, elapsing time — parks
    with `retrace(to: :stage)`, arranges, then calls `continue`.
  - **A second `walk` or `retrace`** in one example replaces `current_scout`, as a second
    `retrace` does; `scout_of(journey)` still reaches the earlier scout.
- **`crash_in(stage, after: nil)`** kills the process running the durable journey parked
  on `stage`: at once with no `after:`, once the stage's body returns with `after: :body`,
  or right after the stage's first handover of an enactment named by `after:`, the
  journey's own or an excursed child's. The row
  stays at the boundary before `stage`. It returns a crash whose `.resume` finds the run
  from that row and hands back the found journey; see [Crashes](#crashes).
- **`checkpoint(:name)`** inside a travelog body records a named point, reachable by
  `retrace(travelog:, to:)` and by another travelog's `from:, at:`. Every stage lays
  down an implicit one named for the stage it lands on, so `retrace(to: :some_stage)`
  needs no checkpoint declared for a plain stage name. A checkpoint name may not be a
  stage name or `:finished` (refused when the body records it). It is always addressed
  through its travelog, so two travelogs may lay down the same name.
- **`passthrough(:name)`** — at the group level, on an example, or in a travelog body —
  opens that seam so its production default runs for real, credited to the
  sweep as a proven edge; every other seam on that leg stays intercepted. A group- or
  metadata-level `passthrough:` tag also tags `integration:`, so `--tag integration`
  sees it; opening the seam in an example or travelog body instead is visible only in
  the file, never to that filter. The group macro opens one seam. To open several, tag
  the group or example with an Array (`passthrough: %i[transcript drafting]`),
  which tags `integration:` with the same list, or pass several names to the body verb
  (untagged, as above). The `{need:|enact:|excursion:}` Hash form names one seam and its
  kind. The passthrough guarantee fails an example whose opened seam never falls
  through, so list only the seams it walks. A list that recurs across files is a frozen
  constant in a shared support file, in a module named for the journey and named for how far
  it drives it (`SummaryPassNeeds::CALLED`); a short list repeated in one file stays
  written out.
- **`trip :name do |journey| … end`** — an assertion block run against the generated
  whole-trip example for travelog `:name` (or `:default`), so a full end-to-end
  assertion doesn't need its own `it`.
- Prefer **fakes** over doubles wherever one exists; provide a block calling the real
  collaborator when the example asserts on call counts.
- **`post mail, to: journey.journey_handle`** posts real mail through the real courier
  ([chapter 12](12-mail.md)); **`elapse(seconds)`** or **`elapse(to: t)`** moves the
  example's clock without driving ([Asking the time](#asking-the-time)), which every
  scout and a bare traversal read alike; every other wake is made due by making it
  true.
- **`meanwhile(label = nil) { … }`** runs its block where it stands: the world changing
  between legs, such as a row rewritten or a fake's state moved. It journals a
  `:meanwhile` crossing under `label`, or the block's `file:line` when there is none, so
  the failure appendix lists the change in order; prefer a sentence. It never starts or
  drives the journey. See [The world between legs](#the-world-between-legs).

### `given`: one verb, three scopes

`given` names the constructor keywords a journey is built from: its identity and
input, never a collaborator
([ADR-0037](../adr/0037-needs-are-facts-companions-are-how-they-are-answered.md)).

```ruby
let(:name) { "Ada" }

given { { recipient: name, salutation: "Hello" } }        # group: a block, run in each example

travelog :to_bob do
  given recipient: "Bob"                                 # travelog body: pairs, before the walk
  traverse
end

retrace(travelog: :to_bob, given: { salutation: "Yo" })   # call: over everything
```

**Nearest wins**, as with `provide`: the group's defaults, an enclosing group's first
and a nested group's over them; then the travelog body's pairs, in the order the body
gives them; then the call's `given:`. The group defaults are always those of the
retracing example's group and the groups it nests in, the scope its `let`s resolve
through. Since a travelog is visible only there, they include the group that declared
it, for every travelog but the class's `:default`. `walk(:stage, given: { … })`
forwards to `retrace`. Every merge is shallow: a nested value is replaced whole, never
merged into. To vary one element of a list, name a helper that builds the whole value:
`given episodes: [episode_with(late_release)]`.

The group's block is lazy, like a `let`. It runs in the example, at most once, and only
when something builds from it: a `subject` read or a retrace. It therefore reads the
example's `let`s, a nested group's override of one included, and a `let` declared below
it. Two retraces in one example share its values, as they would share a `let`'s.

The group's `given` defines the subject, `described_class.new(**defaults)`, and no other
reader. A retrace that neither a travelog body nor the call gives to starts that
subject, so `retrace` hands back `subject`. A retrace either gives to builds a journey
of its own, and `subject` stays the one the defaults built: name the journey `retrace`
returns, and assert on that.

`given` never stands beside an explicit `subject`, `subject(:name)` or `let(:subject)`,
whether in the same group, an enclosing group or a nested one: keep one of them. Where
construction needs more than keywords (a positional constructor, a pre-built object),
keep the explicit `subject`, or build the journey with `start { … }` in a travelog. A
`start` beside group defaults is fine and ignores them; a `start` beside a body's or the
call's `given` is refused.

At group level, `given` takes a block that takes no arguments, once per group; pairs,
a block parameter and a second `given` are refused when the file loads, and a block
answering `{}`, or one reading `subject` (the journey it builds), when an example
reads it. At every scope, a key naming a need or a companion of the class is refused:
`provide` the need, `accompany` the companion.

### `provide`: one verb, three scopes

```ruby
provide(:note_repository) { FakeNoteRepository.new }   # a block, run when read
provide(note_repository:, transcriber:)                # pairs, standing values
```

A scout, and a bare traversal, run an example's or a travelog's block on every read.
A stage reading one address twice in one attempt is the `need_reasked` finding, whatever
answers it.
The bench's own standing provisions, which a later scout in the same example falls
back to, compute a block that takes no journey once per address asked and hand every
later scout that value. A block that takes the journey is computed once per address, asking
scout, and journey.

Written in an example, in a travelog body, or at group level. **Nearest wins**, in the
same order the provisioner itself checks: an **example's** own provision
outranks a **travelog's**, which outranks the **group's** (the registry rung, which
also holds the application's standing answers), which outranks the need's own **default**.
An example-level `provide` also answers a bare traversal. A group-level `provide`
answers scouts only; for a bare traversal, provide in a `before` block. A need is
asked by the stage that reads it, so a story provides the needs of the stages it
drives.

#### Answering a transact

`provide` answers a `transact` too ([chapter 5](05-enactments.md#declaring-and-asking-a-transact)),
by its name or one address, through the example's, then the travelog's, then the
group's provisions:

```ruby
provide(relaunch_chunk: 4711)                 # every address
provide(:relaunch_chunk, 3) { 4712 }          # this one first
```

The answer stands in for the effect, which never runs, and is recorded as the run's
receipt, so a later ask at that address replays it. A name passed through, or an
integrated scout with nothing provided, runs the effect for real. Nothing else answers
one: there is no archetype or stand-in rung, since the answer is the receipt recorded
with the handover, so an unprovided transact raises `UnmetNeed`. A provided answer
meets the declared `as:` (or `to:`) like any other, and the handover is filed either way, so `have_enacted` reads it.

A replay reaches neither the provisioner nor the enactor, so a `fail_at` scripted on an
address the ledger already answers never fires (`fault_unfired`), and a provision for
it is never read (`transact_replayed`, below).

#### One instance of a need

A journey that asks the same need more than once, by instance
([chapter 4](04-needs.md#asking-the-same-question-more-than-once)), is provided per
instance with `provide(name, id) { … }`, in an example, a travelog body, or a group:

```ruby
provide(:answer) { "every answer" }      # serves every instance of :answer
provide(:answer, 2) { "the second" }     # serves answer[2] only, ahead of the line above
before { provide(:answer, survey.first_question_id) { "the first" } }  # an id from a let
```

A bare name serves every instance; an address serves its one. The instance form takes
a block, and the block receives the journey, never the instance: one block answers one
address. Within each scope the address is checked before the name, but scope comes
first, so a nearer name-level provision still beats a farther one for a single
instance. `need(:x, i)` under a scout answers from the first of:

| Order | Rung | What answers |
|---|---|---|
| 1 | passthrough | `passthrough(:x)` opens every instance to the default |
| 2 | the example, its `before` blocks included | `provide(:x, i) { … }`, then `provide(:x) { … }` or `provide(x: value)` |
| 3 | the travelog body being replayed | `provide(:x, i) { … }`, then `provide(:x) { … }` |
| 4 | each group layer, nearest first, then the standing registry | that layer's `x[i]`, then its `x` |
| 5 | the default, on an integrated scout | the declared or inline default, handed `i` when it takes a positional parameter |
| 6 | the archetype, then a stand-in | each built per ask |

The journal and `have_needed`'s failures name each rung: `:passthrough`, `:provided`,
`:travelog`, `:registry`, `:default`, `:archetype`, `:stand_in`. A comment or a message
names the rung too, never its row number in this table. Only the mode decides
anything from `:default` down: the rungs above it answer the same on an isolated
scout and an integrated one, so a group's `provide` answers wherever the walk stops.

A standing registry factory (`bench.register` in `JourneyTestBenchSupport.configure`)
is called once per address asked, so `x[1]` and `x[2]` get separate values from one
name-level factory, while a group-level `provide(:x) { … }` answers every instance
with its one `let` value.

At group level, `provide(:x, i) { … }` answers that instance from the group's own
layer, ahead of the same layer's `provide(:x)`:

```ruby
describe "the second answer" do
  provide(:answer) { "every answer" }      # a let, and every instance
  provide(:answer, 2) { "the second" }     # answer[2] only; defines no let
end
```

No `let` can be named for an instance, so it defines none, and a same-group
`let(:answer)` beside it is fine. Its block takes no arguments, runs in the example
that reads it (so it can read the example's `let`s), and runs once per example: two
retraces in one example see one value. Its instance is a literal, because the group
body loads before any example runs; an id held by a `let` goes in
`before { provide(:answer, survey.second_question_id) { … } }`. A group provides an
address once, and never for a name an enclosing group `accompany`s, or for a companion.

The journal and the failure appendix print the address as `answer[2]`, and an
enactment's handover by its `unique_by:` discriminator the same way:
`enactment:store_canonical_note[4711]` ([chapter 5](05-enactments.md)). A
`fail_at(:x)` strikes every instance's ask, and `fail_at(:x, i)` that instance's,
ahead of every rung ([`fail_at`](#scripted-faults-fail_at)). A domain id from a
`let` doesn't exist when the group body loads, so an instance from one is provided in a
`before`. A fixture's instances are small integers or plainly fake strings
(`"first_question"`), never a real-looking address or support reference.

The bench never prints a String instance, since one may be listener data such as a
support reference. The journal's written form, the failure appendix, findings, matcher
failures and an address's `inspect` name it by class and length:
`enactment:charge_quota[<a String of 7 characters>]`. Integer instances and names
print as written. Matching still reads the instance itself, so
`have_enacted(:charge_quota, "summary")` finds that handover.

At **group level**, `provide(:name) { factory }` additionally defines `name` as a
`let` and registers this group's own registry layer to answer `:name` with that same
memoized value — a readable name for "the fake this file always uses here," shadowing
the application's standing answers beneath it, and lazy: the block runs only in an
example that reaches the need. A pairs value at group level is built once, when the
group body loads, and shared by every example in the group — prefer the block form for
anything with identity or state. For an eager, every-example, unread-checked provision
instead, write `before { provide(...) }`.

#### Fresh needs under the bench

A fresh ask's instance is an Integer in specs and a String in production
([chapter 4](04-needs.md#fresh-needs-every-ask-is-a-new-question)). Every scout holds a
`TestBench::SequentialMinter`, which numbers each fresh ask 1, 2, 3, … per name, so a
spec names the nth ask the way it names any instance:

```ruby
provide(:dice_roll) { 4 }             # every ask
provide(:dice_roll, 2) { 6 }          # the second ask only
fail_at(:dice_roll, 3, with: Timeout::Error)
expect(run).to have_needed(:dice_roll, 2).and_been_satisfied_by_provision(:example)
```

- **The count covers every ask the scout's journey tree makes**, the retrace's replay
  included: a stage the replay walked through has already asked its numbers, and the
  stage under test carries on from there. The journal prints an ask as `dice_roll[2]`,
  and the failure appendix as `need:dice_roll[2]`.
- **A retry asks anew.** After `fail_at(:dice_roll, 2, once: true)` snags the stage, the
  retry asks `dice_roll[3]`, never `dice_roll[2]` again.
- **The count lives as long as the scout.** It survives `reload` and
  `crash_in(...).resume`, which dress the run again from the same scout, so the resumed
  stage asks the next number rather than replaying. A second `retrace` builds a new
  scout, and its count starts again at 1.
- **An excursed child wearing no outfit of its own** shares its parent's outfit, and so
  the scout's count for each name. **A child wearing its own outfit** mints from that
  outfit's minter: its own count, or a UUID if its outfit derives from production's.
- **A bare traversal** mints from the standing outfit's own `SequentialMinter`, a new
  one per example, so it counts from 1 in each example.
- **Prefer the name-level answer.** `fail_at(:x, with:, once: true)` means the next ask;
  `provide(:x) { … }` means every ask. Neither counts. A number shifts whenever an
  earlier stage gains or loses a fresh ask, so use one only when the story is about the
  nth ask.
- **To answer each ask anew, `provide_fresh(:x) { … }`**, at any scope
  ([asking the time](#asking-the-time)). It runs its block at every fresh ask, hands it
  the minted instance when it takes one, and is refused for a need not asked fresh. A
  group-scope `provide(:x) { … }` answers every fresh ask in an example with its one
  `let` value, and an example's `provide` block, though it runs on every read, never
  receives the instance. Running a block on every read never licenses a second read:
  two reads of one address in one attempt are still the `need_reasked` finding.
- **Every other rung answers each ask on its own.** `passthrough(:x)` runs the default
  on every ask, and on an integrated scout the default rung hands a default taking
  `|id|` the minted Integer. An archetype makes a new value per ask, and every ask
  nothing answers gets its own stand-in.
- **`.with` is refused** on `have_needed(:x)` when every ask of `x` was instanced, as
  every fresh ask is: `.with` reads `@x`, which only a bare ask fills. A name asked both
  bare and by instance still reads `@x`.

### `accompany`: one verb, three scopes

A companion ([chapter 4](04-needs.md#companions-the-collaborators-a-journey-travels-with))
is answered the way a need is provided, through its own verb and its own registry:

```ruby
accompany(:transcriber) { FakeTranscriber.new }   # a factory, called once per scout
accompany(transcriber: adapter)                    # pairs, returned as given
```

- **Nearest wins.** An example's `accompany` outranks a travelog body's, which
  outranks the group's, which outranks the application's standing companions
  (`bench.companion`). `provide` never answers a companion and `accompany` never
  answers a need.
- **One answer per scout.** A factory is called once per scout, with no arguments: a
  companion is a collaborator, never computed from the journey. The fake an example
  reads is the one the journey travels with, and a second `retrace` gets fakes of its
  own. An example's `accompany` belongs to the scout it was written on, so a second
  `retrace` starts without it.
- **At group level** `accompany(:name) { factory }` also defines `name` as a `let`,
  and is lazy, as a group `provide` is: an example that never reads the companion
  costs nothing and is no finding. It refuses, at declaration, a name the same group
  already defines with `let` or `def`, a name an enclosing group `provide`s, and a
  name the described class declares as a need. A group `provide` likewise refuses a
  name the described class declares as a companion, or one an enclosing group
  `accompany`s.
- **A bare traversal** reads only the example's own `accompany`, as it reads only the
  example's own `provide`; a group's `accompany` and the standing companions answer
  scouts.
- **Nothing answers an isolated scout's companion** unless something in the spec
  said so. With no `accompany` and no standing companion, a read raises
  `UnmetCompanion` naming both fixes, for an optional companion as for a required one. The declared default runs instead on an
  integrated scout (`retrace(integrated: true)`, `scout.integrate!`), and the journey
  keeps what it built. Each fall-through is journaled as a `:companion` crossing at
  rung `:default`.
- **A passed-through need's default reaches the real companion, for that read
  only.** While the default of a need passed through with `passthrough` is the reader,
  the companion's declared default runs, and the journey does not keep the result: a
  later stage reading the companion directly on the isolated scout still raises. The
  need is matched by name, as the passthrough itself is, so an excursed child's need
  of the same name reaches its companions too. Passing an enactment through opens no
  companion: its action reading one raises unless the spec answers it.
- **No absent answer.** `accompany(name: nil)` is refused, and a factory or standing
  companion answering `nil` raises: an outfit's `nil` means unanswered, which would
  hand the read to the production default, so an optional companion cannot be made
  absent here.

No matcher reads companions: a companion is not an ask. A scout's `:companion`
crossings appear in the failure appendix's "Seams crossed" list.

### Canning an excursion: `excurse` and `can`

A stage that drives a sub-journey does it one of two ways, and the bench answers each
differently:

```ruby
class Onboarding
  include Journeys::Journey

  def initialize(recipient:) = @recipient = recipient

  stage def look_up_profile = @bio       = excurse(ProfileLookup, recipient: @recipient)
  stage def sign_off        = @signature = excurse(:signature) { signature_maker.call }
end
```

- **`look_up_profile`** is a **bare/class-form** excursion — a synthesized address
  (`:profile_lookup`, the demodulized child class). Left alone, it drives the real
  child; nothing raises. Canning it answers without driving, through
  **`current_scout.can(:address) { … }`** — never `provide`, because a bare/class-form
  address is not itself a world reach, and `for_excursion` never consults the
  provisioner:

  ```ruby
  current_scout.can(:profile_lookup) { ProfileLookup.new(bio: "Loves trains").traverse! }
  ```

  A canned class-form (or declared) excursion still journals the child's construction
  arguments, so `have_excursed(:profile_lookup).with(recipient: …)` reads them whether
  the child drove or was canned.
- **`sign_off`** is a **named** excursion (`excurse(:signature) { … }`) — sugar for an
  ordinary `need(:signature) { … }`. Left unprovided, it **raises `UnmetNeed`** like any
  other need under the bench's raise-on-unprovided posture. Supply it the way you would
  any need:

  ```ruby
  provide(:signature) { "Ada" }
  ```

The example-level **`excurse(:address) { … }`** verb writes both halves in one call —
`current_scout.can(address, &)` and `current_scout.provide(address, &)` — so it works
whichever form the target turns out to be. But only one half is ever read: for a
bare/class-form address (`:profile_lookup` above) the `provide` half is dead and trips
`provision_unread` under strict diagnostics; use `current_scout.can` alone there. Save
the `excurse` sugar for a named excursion, where the `provide` half is the only one
that matters:

```ruby
excurse(:signature) { "Ada" }   # exactly what provide(:signature) { "Ada" } does
```

### Scripted faults: `fail_at`

```ruby
fail_at(name, *instance, with:, once: false, after_effect: false)
fail_at(stage, after: :body, with:, once: false)
```

`fail_at` makes a crossing raise `with:` — a `StandardError` class or instance — the
next time the journey crosses it. The name is a need or an enactment; an instance
addresses every ask of that instance of a need
([One instance of a need](#one-instance-of-a-need)), or the one handover of an
enactment declared `unique_by:` whose discriminator it is. `fail_at("answer[2]", with: …)`
is the same address, written. An instance passed as `nil` is refused, never taken for
the bare name. The raise happens inside the bench's own seams, so the
journey's own stage attempt classifies it, as it would an outage:

```ruby
run = retrace(to: :read_artwork)
fail_at(:record_deferred_artwork, with: Podhost::Transcriber::TransientError,
                                  once: true, after_effect: true)

run.continue
expect(run).to be_snagged.and be_at(:read_artwork)

resumed = reload
resumed.traverse!

expect(resumed).to be_succeeded
expect(resumed).to have_enacted(:record_deferred_artwork).exactly(2).times
expect(summarizer.call_count).to eq(1)
```

- **`fail_at` scripts the error; `fail_on` decides what it means.** The error meets the
  stage's attempt like any raised error. A class the journey declares with `fail_on`
  ends the run `failed?`, with the declared reason in `error`. Anything else snags it,
  and the next `continue` retries the same stage. Script a terminal path with a
  `fail_on` error, and a recoverable one with any other.
- **`once: true`** fires at the first matching crossing and then disarms, so the retry
  gets past it. Without it the fault fires at every matching crossing on every attempt,
  which, with a `fail_on` error, is how a terminal path is told.
- **A need** fails at the ask, before any rung: nothing is journaled as `:need`, the
  default never runs, and no `need_resolved` is heard. A provision for a struck need is
  not reported unread, since the need was asked for.
- **An enactment, by default (before the effect),** rejects the handover before it is
  filed: the manifest is empty, the action never runs, and `not_to have_enacted(:x)`
  holds. It does not model an action that raised after filing.
- **An enactment with `after_effect: true`** raises once the handover is filed and
  journaled — and, passed through or on an integrated scout, once the action ran —
  but before the journey's ledger records it. `have_enacted(:x)` holds, the stage
  snags, and a retry hands the effect over again, past any `unique_by:`. That is the
  window an idempotent action has to survive: the effect landed and the run does not
  know it yet. `after_effect:` on a macro need is refused; on any other need the fault
  can never fire.
- **A stage's exit, with `after: :body`,** raises once the stage's body has returned
  normally and before its boundary is written. Everything the body did is in place:
  its members and fields as it left them, and every handover it made already on the
  ledger, since the ledger records a handover as its action returns. The stage snags
  there, so on a durable journey the row is written with the cursor still on the stage
  and the ledger holding the stage's effects; the retry re-enters the stage, and a
  `unique_by:` handover it repeats is elided. It works on an in-memory journey, where
  `continue` retries the same object, and on a durable one, where `reload` then
  `continue` resumes from the row. That is the story of a stage re-entered after its
  work was done: a rebuilt output that must not duplicate, or a guarded effect that
  must not repeat.

  ```ruby
  run = retrace(to: :draft_notes)
  fail_at(:draft_notes, after: :body, with: Timeout::Error, once: true)
  continue(expect: :snagged?)

  continue                     # the stage runs again over what it built
  expect(run.notes.length).to eq(1)
  ```

  The name must be a stage of the scout's own journey class; a stage that is also an
  enactment (`stage enact def charge!`) may be faulted at its exit too. An instance
  and `after_effect:` are refused beside `after: :body`, and `after:` takes nothing
  but `:body`. A body that throws its outcome (`fail!`, a wait) or raises never
  reaches its exit, so the fault does not fire there, and if nothing else fires it
  the `fault_unfired` finding says so. Only the scout's own journey has its exits
  faulted, never an excursed child's. The journaled `:fault` crossing records
  `at: :body`.
- **Script it after `retrace`.** `fail_at` arms the scout `retrace` handed back; called
  before any retrace it is refused, because the fault would fire during the replay, on
  the way to the target. `walk(:stage)` has already run the stage when it returns, so a
  fault scripted after it arms only later crossings; to fault the stage itself, use
  `retrace(to: :stage)`, `fail_at`, then `continue`. In a travelog body it arms the
  scout the replay is driving, and fires as the replay crosses it: script it right
  before the verb that crosses it, since a body stops at its target and never runs
  the lines after. An example that retraces to a checkpoint between a body's
  `fail_at` and its crossing inherits the fault still armed, and fails
  `fault_unfired` unless it crosses the name itself; script that fault in the
  example, after `retrace`, instead.
- **Deep by address.** An excursed child is driven under the scout's outfit, so it
  crosses the same seams: `fail_at(:transcript)` fires in whichever journey asks
  `:transcript`, and `fail_at(:answer, 2)` in whichever asks `answer[2]`. A `once:`
  fault is spent by the first ask in crossing order; which child asks first is not
  something a spec should rely on. What `fail_at` refuses (a stage name, `after_effect:`
  on a macro need) is read off the scout's own journey class only, not a child's. A
  child decides by its own `fail_on`: a snag snags the parent's stage, and a child that
  fails ends the parent failed with the child's reason:

  ```ruby
  run = retrace(to: :delegate)         # :delegate excurses a child that asks need(:answer, 2)
  fail_at(:answer, 2, with: Timeout::Error)

  continue
  expect(run).to be_snagged.and be_at(:delegate)
  ```

  A named excursion (`need(:@artwork_summary) { … }`) is a need and can be faulted; a
  bare or class-form excursion address cannot.
- **Macro needs** resolve when a stage reads them, so a fault on one fails that stage,
  on a resumed run too.
- **Names, not stages.** A stage name is refused unless `after: :body` faults its
  exit. A stage that is also an enactment (`stage enact def charge_transcription_quota!`)
  addresses the enactment, or its exit with `after: :body`. A name is one
  fault, whether the crossing is a need or an enactment; the journaled `:fault` crossing
  is the address it struck (`answer[2]`, `shelve[4712]`) and records which point
  (`:need`, `:before_effect`, `:after_effect`) it struck. A handover a `unique_by:`
  elides never reaches the enactor, so a fault on it never fires, instanced or bare.
- **One fault per address.** Scripting an armed address again is refused; once a
  `once:` fault has fired, the address can be scripted again. `fail_at(:x)` and
  `fail_at(:x, 3)` are two addresses and may both be armed. A bare fault strikes every
  instance's ask or handover; an instanced fault strikes its own instance, before the
  bare one does. Once an instanced `once:` fault has fired, the bare fault strikes that
  instance too:

  ```ruby
  run = retrace(to: :ask_all)
  fail_at(:answer, 2, with: Timeout::Error, once: true)   # the second ask fails once

  run.continue
  expect(run).to be_snagged
  run.continue                                            # the retry asks answer[2] again
  expect(run).to be_succeeded
  ```

- **An enactment is faulted by address.** A handover's instance is its `unique_by:`
  discriminator, so `fail_at(:shelve, 4712)` strikes the handover of item 4712 and
  lets 4711's through. With `once:` and `after_effect: true` it tells the retry of one
  handover among many: the ledger elides what already landed, and the struck one is
  handed over again:

  ```ruby
  run = retrace(to: :shelve_all)              # shelves 4711, then 4712
  fail_at(:shelve, 4712, with: Timeout::Error, once: true, after_effect: true)

  run.continue
  expect(run).to be_snagged
  run.continue                                # 4711 elides; 4712 is handed over again
  expect(run).to have_enacted(:shelve, 4711).once
  expect(run).to have_enacted(:shelve, 4712).exactly(2).times
  ```

  An enactment declared without `unique_by:` hands every effect over bare, so an
  instance on it is refused at the call (`:x declares no unique_by:`; script
  `fail_at(:x)`). `fail_at` keeps the instance grammar its other addresses do, so a
  discriminator outside it is refused at the call: the Integer `0` or `-3`, or a
  String that is empty, all digits, or holds a bracket or whitespace; script
  `fail_at(:x)` to fault the name. `have_enacted(:count_shelf, 0)`, which reads the
  ledger's own key, still matches such a handover. A negative's ledger key is its
  String, which the grammar admits, so `"-3"` addresses shelf `-3`:

  ```ruby
  run = retrace(to: :count_shelves)           # counts shelves 0 and -3
  fail_at(:count_shelf, "-3", with: RuntimeError)

  run.continue
  expect(run).to be_snagged
  expect(run).to have_enacted(:count_shelf, 0).once
  expect(run).not_to have_enacted(:count_shelf, "-3")  # struck before its effect
  ```

  An instance beside `after_effect:` on a name the scout's class doesn't declare is
  armed after the effect only, so it strikes a child's handover of that name and no
  ask can meet it. An instanced fault on a name the
  scout's class doesn't declare (a child's, say) strikes whichever crosses it; if it
  never fires and an enactment of that name was handed over, the `fault_unfired`
  finding says how: `:record_filing was handed over by name only, with no instance`,
  or `:shelve was handed over as shelve[4711], shelve[4712]`, at most three, String
  instances described by length.
- **`passthrough(:x)` with `fail_at(:x)` and no `once:`** never falls through, so the
  passthrough guarantee fails the example.
- **The error.** A class is raised fresh at each firing with the message
  `fail_at(:name) scripted fault` (`fail_at(:name, 3) scripted fault` for an instance,
  a String instance described by its length),
  so each backtrace is real, and one that cannot be built from a message alone is
  refused at the call; pass such an error as an instance.
  An instance is raised as given, so later firings keep the first one's backtrace. The
  journal records the error's class name, never its message. Write an instance's
  message as a fixed phrase; never put transcript text in it.

A fault scripted and never fired is the `fault_unfired` finding (see
[Strict diagnostics](#strict-diagnostics)). A fault lives on its scout, so a second
`retrace` starts without it, and a `reload` keeps it.

### Scripted fakes: `Fakes::Scripted`

`Podhost::Fakes::Scripted` belongs to Podhost, not to the journey framework:
an application using only the framework has `fail_at` and none of what follows. Pick
the tool by what the story is about:

| The story | Tool |
|---|---|
| the value a need asks for cannot be had | `fail_at(:need, with:)` |
| a handover fails before its effect | `fail_at(:enactment, with:)` |
| a handover fails after its effect landed | `fail_at(:enactment, with:, after_effect: true)` |
| a stage fails after its body did all its work, before the run records the step | `fail_at(:stage, with:, after: :body)` |
| a collaborator misbehaves inside one stage: a store raising on its second write, a write refused for one note, a note moving between the stage's own read and its write | `fake.failing` / `fake.answering` / `fake.after` |
| the world changes between two stages | [`meanwhile { … }`](#the-world-between-legs) |
| a run's own write is refused and answered: the job retries, the sweep counts, the launch refuses | [`refuse_write` / `refuse_ending` / `refuse_lodging`](#refused-writes-refuse_write-refuse_ending-refuse_lodging) |
| the process dies and resumes | [`crash_in(:stage, after:)`](#crashes) |

`fail_at` is for a crossing that fails and a fake that doesn't matter: the bench raises
at its own seam, and nothing the fake does is part of the claim. A script is for a story
where the fake's own behaviour is the point: which call it refuses, what it answers, what
lands before it raises.

```ruby
failing(method, with:, once: false, on_call: nil, matching: nil)
answering(method, once: false, on_call: nil, matching: nil) { |*args, **kwargs| answer }
after(method, once: false, on_call: nil, matching: nil) { |result, *args, **kwargs| ... }
```

The fakes that take scripts are `NoteRepository`, `AudioStore`, `Transcriber`,
`Summarizer`, `QuotaPolicy` and `PreferenceStore`, under `Podhost::Fakes`.
Script the reader the example already has, with no `provide`: the journey holds the
very object the example scripted.

```ruby
note_repository.store(x, winner, loser)
note_repository.failing(:store, with: RuntimeError, once: true)
provide(candidates: [x, winner, loser])
run = retrace(to: :apply_results)

run.continue
expect(run).to be_snagged.and be_at_apply_results
```

- **The three verbs.** `failing` raises `with:` in place of the call. `answering`
  returns its block's value in place of the call. Neither reaches the fake, so nothing
  the fake records moves: no `Transcriber#call_count`, no stored note. `after` lets the
  call reach the fake, then runs its block with the result and the call's arguments,
  and the caller gets the fake's result. "The write landed, then the call failed" is
  `after(:store) { raise ... }`.
- **Which calls.** Without options a script takes every call. `once: true` takes the
  first; `on_call: n` takes the nth. `matching:` is a callable over the call's
  arguments (`->(*items, **) { items.any? { _1.id == id } }`), and only calls it answers
  truthy for are taken or count towards `on_call:`; give it splat parameters, since a strict lambda of
  the wrong arity raises from inside the call. Each verb returns the fake, so scripts
  chain.
- **Several scripts on one method.** Replacing scripts (`failing`, `answering`) are
  offered a call in the order they were scripted, and the first to take it answers it,
  so `failing(:store, with: A, once: true).failing(:store, with: B, once: true)` raises
  `A`, then `B`, then calls through. A call nothing replaced reaches the fake, then every
  `after` script that takes it runs, in order.
- **Blocks run unscripted.** While a script's block runs, every call on that fake goes
  straight to it, uncounted: the block is the world acting, not the code under test
  calling. `after(:find, once: true) { |_found, id| note_repository.dismiss(*note_repository.find(id)) }`
  is a note dismissed between a stage's read and its write.
- **Inside one stage only.** A change between stages is the world acting, and the
  boundary between the two stages is what that story is about; act on the fake between
  `retrace` and `continue` instead.
- **Interception.** Under an isolated scout an enactment's action never runs, so a
  script on a method only that action calls never fires. Pass the enactment through
  (`passthrough(:name)`, or `passthrough enact: :name do … end` for a group), or use
  `fail_at` on it.
- **What a script can say.** A scripted error or answer must be one the real
  implementation can produce. Nothing checks that, and a scripted `OwnershipRefused`
  proves the caller's handling of the refusal, never that the store would refuse.
- **What can be scripted.** A public method the fake's class defines, or an ancestor
  defines below the port the fake implements, so a subclass of a fake can script what
  it inherits from it. A private helper, a method every object has, and a method the
  port supplies, its unimplemented stubs included, are refused, with a suggestion for
  a near-miss name. A frozen fake is refused.
  `with:` takes a `StandardError` class or instance, as `fail_at`'s does: a class is
  raised fresh at each firing with the message `Fakes::X#method scripted failure`, and
  one that cannot be built from a message alone is refused, so pass it as an instance.
  An instance is raised as given, so later firings keep the first one's backtrace.
- **A fake's own calls count.** A public method the fake calls on itself goes through
  the script.
- **rspec-mocks.** A script sees a call before any stub or spy on the same fake, so a
  call a script replaced never reaches `have_received`. A call it lets through does.
- **`Transcriber` and `Summarizer`** have a `raise_error:` option;
  `failing(:transcribe, with:)` is the same story told per call, except `call_count`
  stays 0 because the script raises before the fake runs.
- **Any kind of spec.** Scripting needs no bench: a `type: :model` example can script
  the fake it installs through `Podhost.overrides`, and the run it drives meets
  the script.
- **Copies and threads.** A `dup` or a `clone` of a scripted fake starts with no
  scripts, and scripting it leaves the original's alone. Scripts are for
  single-threaded specs.
- **One example.** Scripts are cleared after every example, so a fake shared across
  examples starts the next one unscripted, though what it stored stays stored. A script
  armed in the example, or in a `before` or `around` hook of it, is fine; one armed in a
  group body or a `before(:context)` hook is refused.

A script that never fired is the `script_unfired` finding (see
[Strict diagnostics](#strict-diagnostics)).

### A child a parent drives: `Fakes::FeedReconciliation`

A parent that excurses a child threads its own context into it and reads back how it
ended, so the child has to be a journey that really walks. A real `FeedReconciliation`
would really reconcile. `Podhost::Fakes::FeedReconciliation` (required on demand,
`require "podhost/fakes/feed_reconciliation"`) walks a single stage and ends as it was
built to: `.settling_nothing`, `.failing(reason:)`, `.failing_without_reason` (the bare
`fail!`) or `.snagging`, each taking `id:` and `account_id:`, and optionally
`episode_import_id:`. `.failing_without_reason` is there for a story about the framework's
bare `fail!` itself; a child that ends for a reason is `.failing(reason:)`.

```ruby
fake  = Podhost::Fakes::FeedReconciliation
child = fake.failing(reason: :faulty_record,
                     id: 4242, account_id: "test_account")
store = Podhost::Fakes::FeedReconciliationStore.new(run_class: fake)
store.add(child)
```

- **The store names it.** It is not a `FeedReconciliation`, so a store left at its default
  `run_class` holds a different kind of run: `store.add` refuses the fake with an
  `ArgumentError`; a maker minting the fake into it is a
  `reconciliation_store_mismatch` skip, and the story quietly stops driving the child.
  Assert on the child itself (`expect(child).to be_succeeded`), not only on what the
  parent did afterwards.
- **Lodged, not saved.** It is not durable. `store.add` holds the object, and `read`
  hands back that same object, so the parent drives what the example holds.
- **Never in the global store.** Don't install a store naming the fake through
  `Podhost.overrides.with(:feed_reconciliation_store, …)`: the reconciliation summary
  recorder hears every run of the global store's `run_class` and would write summaries
  for the fake. Hand the store to the run with `provide` instead.
- **Its name is its address.** A bare `excurse(child)` addresses the child by its
  demodulized class name, so the fake is `:feed_reconciliation`, as the real run is.
- **Disposable.** A fake that is over raises if it is driven again, and a fake restored
  from a snapshot has no ending and raises. A child the parent only reads back, already
  over, is a stored run (`reconciliation_persisted_run`) or a fake that was `abandon!`ed.

### Matchers over the journal

`be_at_<stage>`, `be_snagged`, `be_finished`, `be_failed` and `be_waiting` need no
matcher of their own — RSpec's built-in `be_x` → `x?` sugar already reads the
journey's own predicates.

`have_enacted`, `have_excursed` and `have_emitted` share one meaning for their
qualifiers. `.with` is an exact match, as RSpec's own `with` is; `.including` is the
subset form; giving both raises `ArgumentError`. `have_enacted` and `have_emitted` also
take a count; without one they claim at least one match, as `have_excursed` always
does. A count can't be negated, because `not_to … .once` could mean "never" or "any
number but one", so it raises `ArgumentError`; write `.never` or `.exactly(0).times`.
On a matcher given an address, the address narrows first: `.with`, `.including` and
the count then apply to that address's crossings alone. A failure lists what was
actually recorded under the name and how many matched.

- **`have_needed(:name)`** — true once the need was read at all, by any instance, at any
  rung. **`have_needed(:name, id)`** claims that one instance: `have_needed(:answer, 2)`
  holds when `answer[2]` was asked, whatever happened to `answer[1]`. Without a count,
  each address is judged by its own last ask, and the claim holds when any of them
  satisfies it. A failure lists the asks it judged, each with the rung that answered it
  (`found none: it needed answer[1] via :stand_in, answer[2] via :provided`).
  - **`.once`**, **`.exactly(n).times`**, **`.never`** — how many asks satisfy the
    claim, every ask counted rather than each address's last, and a failure lists every
    one of them. A bare name counts every instance's asks: three instances asked once
    each are `.exactly(3).times`. A macro need's resolution is an ask like any
    other, so it counts toward `.once` and `.exactly(n).times`; a restore asks none.
  - **`.and_been_satisfied_by_default`** — the need's own production block ran (it fell
    all the way to rung `:passthrough` or `:default`).
  - **`.and_been_satisfied_by_provision`** — an explicit `provide` answered, at rung
    `:provided` (example) or `:travelog`. Narrow to exactly one scope:
    `.and_been_satisfied_by_provision(:example)`, `.and_been_satisfied_by_provision(:travelog)`,
    `.and_been_satisfied_by_provision(:group)` — the last reads the registry rung: this
    file's (or an ancestor group's) own `provide(:name) { factory }`, or the
    application's own standing answers (see
    [What `type: :journey` installs](#what-type-journey-installs)).
  - **`.with(value)`** — composes only with `.and_been_satisfied_by_default`, and
    raises `ArgumentError` beside any other rung or none. It reads
    the value straight off an ivar named for the need (`@name`), which a macro need
    always has; an inline need only has one if you assigned it there
    (`@x = need(:x) { … }`) — assigned to a local instead, `.with` sees nothing. An
    instanced ask has no ivar of its own, so `.with` with an instance raises
    `ArgumentError`; assert on the reader the stage stored the answer in instead.
- **`have_enacted(:name)`** — the enactment was filed. Reads a scout's own journal for a
  journey a `retrace` of this example drove; for one no scout here ever touched — a
  bare traversal under the standing outfit — reads the enactor's manifest directly
  instead (and requires that enactor to be a `PassthroughEnactor`, raising a clear
  message otherwise). Enacted actions never run for real unless passed through or the
  scout is integrated when they fire; the declaration's own signature check still fires
  at handover either way. The filed payload is a copy, so compare with `==`-style
  matchers (`eq`, `having_attributes`), not `be(note)`.
  - **`.with(*args, **kwargs)`** — the whole payload.
  - **`.including(**subset)`** — the keywords named, among any others; args are not
    compared.
  - **`.once`**, **`.exactly(n).times`**, **`.never`** — how many filings match.
- **`have_enacted(:name, id)`** — that one handover, addressed by the effect's instance:
  the declaration's `unique_by:` discriminator as the ledger keys it, so a Symbol
  discriminator reads as its String (`have_enacted(:charge_quota, "summary")`) and an
  all-digit String one as its Integer (`have_enacted(:shelve, "4711")` is
  `have_enacted(:shelve, 4711)`). The written form `have_enacted("shelve[4711]")` says
  the same. The bare `have_enacted(:shelve)` covers every instance.
  `have_enacted(:shelve, 4711).once` counts the handovers of that address, intercepted
  or run, and `have_enacted(:shelve, 4711).with(item_id: 4711)` matches the payload of
  that handover only. A failure names the address (`have enacted shelve[4713]`) and
  lists every handover of the name, each instanced one under its written address
  (`shelve[4711] (item_id: 4711)`); a handover by name alone is listed by its payload.
  - Its instance is the ledger key, not held to the instance grammar `fail_at` uses, so
    `have_enacted(:count_shelf, 0)` addresses a handover discriminated by `0`, while
    `fail_at(:count_shelf, 0)` is refused.
  - A handover the ledger elides reaches no enactor, so it is no crossing and
    `have_enacted` never counts it; ask `enacted?(:shelve, item_id: 4711)` whether the
    ledger holds it.
- **`have_excursed(:name)`** — an excursion under that name crossed. Every crossing under
  the name is read, so a stage that excurses once per item matches on any of them.
  - **`.with(*args, **kwargs)`** — the child's whole construction arguments, apart from
    the keywords the framework adds itself (`journey_promoter:`, on a promoted child;
    the list is `HaveExcursedMatcher::FRAMEWORK_KWARGS`).
  - **`.including(**subset)`** — the construction keywords named, among any others.
  - Class/declared-form excursions only, driven or canned: the block and bare forms'
    payloads carry no args or kwargs of their own (the child was built elsewhere), so
    `.with` or `.including` against one raises, pointing at
    `journal.excursed(:name).payload[:child]` instead.
- **`have_received_mail(matching = nil)`** — true once the journey claimed mail matching
  `matching` (any `===`-responder; omitted, matches anything).
- **`have_posted_mail(matching = nil)`** — true once mail matching `matching` was posted
  into the scout through the bench's own `post` verb, or once a stage posted it for
  real. The two stay distinct crossing kinds in the journal — a real post carries only
  its recipient and class, the example's own the mail itself — so this reads either,
  never conflating who actually sent it.
- **`have_emitted("event.name", level:, handled:, exception:)`** — reads the telemetry
  adapter the example has overridden in (the fake, in a `type: :journey` example),
  never the outfit's own listeners (a journey's `emit` calls the facade directly).
  Available in every example type, `type: :model` and untyped groups included, and
  reads `Podhost.telemetry` only while the example has overridden it in. The keywords, each
  optional, narrow the events by `===` before anything else is compared, so
  `exception:` takes a class or a matcher, and an explicit `exception: nil` asks for an
  event that recorded none. `handled:` defaults to `true` on every `emit`, so
  `handled: true` matches every event that isn't reporting an unhandled error. Events
  belong to the example, not the journey: a count is over everything this example
  emitted under that name, a sibling journey's events included.
  - **`.with(**attrs)`** — the event's whole attributes, apart from the envelope `emit`
    adds to every event: `source:`, `journey:`, `journey_id:`, `root_journey:` and
    `root_journey_id:` (`Podhost::Telemetry::ENVELOPE_KEYS`). Name an envelope key
    and it is compared too.
  - **`.including(**subset)`** — the attributes named, among any others.
  - **`.once`**, **`.exactly(n).times`**, **`.never`** — how many events match.
- **`have_walked_in_order(*stages)`** — true once each named stage is in the journey's
  `log`, in the order given, whatever else walked between them. Name only the stages
  whose order the example claims:
  `expect(account_purge).to have_walked_in_order(:uninstall_feed_hooks, :abandon_runs)`. A
  failure prints the log and marks the first stage missing or out of order. A name
  repeated in the list claims a repeated walk: `(:fetch, :fetch)` needs `fetch` in
  the log twice. An empty list, or a name that isn't on the journey's `itinerary`,
  raises `ArgumentError` rather than passing vacuously or reading as "never walked".
  It reads only the log, so it works in a `type: :model` example too. A full `log` literal is for an example whose claim really is the whole walk.

## Asking the time

A journey that wants the time asks a need, and an isolated spec states the answer
([ADR-0040](../adr/0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md)).
What a wake is judged by is a different clock, the example's own:

- **`clock`** is the example's one clock, readable in the example, its hooks and its
  travelog bodies. The standing outfit's concierge and every scout's hold it, so a
  second `retrace` and a bare traversal read the instant the first scout did.
- **It starts at the epoch**, `Time.utc(2000, 1, 1)`. A spec that forgot to state its
  time shows it at a glance; a spec that cares says `elapse(to: t)`.
- **`elapse` is the one verb that moves it**: `elapse(5.minutes)` lets time pass,
  `elapse(to: t)` names the instant, earlier or later than now. It works before any
  `retrace` as readily as after, and it never drives.
- **A child wearing its own outfit has its own clock**, which `elapse` does not move.
- **The framework's stamps follow it.** The bench binds `Journey.clock` to `clock`, so
  a run's `ended_at` and `enacted_at` read `clock.now`, and a wait's `wake_at` is
  judged by it. ActiveRecord's `created_at`/`updated_at` read process time.
- **`:clock` names no need or companion**, nor does any other name the harness
  defines (`journal`, `elapse`, `post`, …). A group-level `provide` or `accompany` of
  one is refused, since its `let` would hide the harness's own; name the need for what
  it is, such as `:time_checked`.

**`provide` and `clock` are independent.** A time need's answer is whatever the spec
provides; the clock judges wakes. To have a need read the clock, say so:

```ruby
provide(:time_checked) { clock.now }
```

A fresh time need ([chapter 4](04-needs.md#fresh-needs-every-ask-is-a-new-question)) is
asked anew each time, and `provide_fresh` answers each ask anew. For a journey that
asks `need_fresh(:time_checked)` in a stage that runs more than once:

```ruby
provide_fresh(:time_checked) { clock.now }                  # the clock's instant at each ask
provide_fresh(:time_checked, &ticks(from: t, every: 300))   # t, t + 300, t + 600, …
provide_fresh(:time_checked) {|n| t + (n * 60) }            # the minted instance, when the block takes one
provide(:time_checked, 2) { t }                             # still pins the second ask
```

- **`provide_fresh` runs its block at every fresh ask and keeps no answer.** Like a
  declared default, the block receives the minted instance only when it takes a
  positional parameter, and never the journey. A block taking a keyword or two named
  parameters is refused.
- **It answers at the rung of the scope that wrote it**, as `provide` does, and is
  journaled `fresh: true`. `provide(:x, n)` still answers the nth ask ahead of it. In an
  example or a travelog body the later of two name-level provisions wins; a group
  provides a name once.
- **At group level** it runs its block in the asking example, anew at each ask, where
  a group's `provide` would answer once from its `let`. It defines no `let`. Its main
  use is `provide_fresh(:time_checked) { clock.now }` in a `before` or `describe`
  block.
- **`ticks(from:, every:)`** answers `from` at the first fresh ask and `every` more at
  each one after. `every` is whatever `from` adds: Numeric seconds onto a `Time`, or a
  duration. The series counts per scout and per name, like the minted instance it
  reads, so it carries on through `crash_in(...).resume`, and a retry, which asks
  anew, takes the next tick.
- **A need asked once per address refuses it.** A need the described class declares
  without `fresh: true` is refused at the call, with an `ArgumentError` naming the fix:

  ```text
  :time_settled on Settlement is asked once per address; provide one value: provide(:time_settled) { t }
  ```

  An ask that is not fresh raises `TestBench::ProvisionRefused`, a `StageError`, at
  the ask. The address says whether a minter named it (`Need#minted?`), so an inline
  `need(:x)`, or a `need(:x, 1)` naming an instance the minter also handed out, is
  refused, naming the call that answers it:

  ```text
  roll[1] was asked once per address, not need_fresh(:roll); provide_fresh(:roll) answers fresh asks only — provide one value: provide(:roll, 1) { … }
  ```
- **A block answering nil is refused at the ask**, since the journey reads a provided
  nil as unprovided: answer a value, or `passthrough(:x)`.

A time need nothing provided fails loudly. A need declared `as: Time` falls through to
a stand-in rather than a `Time` archetype, whose example would be the process's own
clock, and the stand-in's finding says what to write:

```text
stand_in_asked :time_checked at :check — asked #iso8601, and nothing provided it;
A Time need in an isolated spec is stated by the spec: provide(:time_checked) { ... }
```

A wake derived from a stated time need follows `elapse`. With a
journey whose `:check` stage stamps `need(:time_checked)` and whose `:hold` stage
waits until that stamp plus 300 seconds:

```ruby
it "reaches a wake derived from a stated time need once elapse passes it" do
  provide(:time_checked) { clock.now }
  run = retrace(to: :hold)
  traverse(through: :hold)            # parks until clock.now + 300

  elapse 300
  traverse
  expect(run).to be_succeeded
end
```

A claim about a default's real reading of process time is a `type: :model` claim
([`need_default`](#proving-a-default-by-itself-need_default)).

**A journey example never moves the process clock.**
- The bench refuses `travel_to`, `travel` and `freeze_time` at the call. The
  application's wrappers over them, `written_at` and `touched_at`, are refused at
  the `travel_to` they make.
- `Journey/TravelInJourneyExample` flags all five (`travel_to`, `travel`,
  `freeze_time`, `written_at`, `touched_at`), and `Journey.clocked`, under any
  `type: :journey` group or example.
- A journey example that needs a row the real default will find states the instant
  the journey measures from, relative to that row:

```ruby
def untouched_for(duration, row) = provide(:time_measured_from) { row.reload.updated_at + duration }
```

**No example leaves the process clock reassigned.** `Journey.clock=` sets the
process-wide seed, which every later example in the process reads, whatever its type.
Inside a journey example it does not even reach that example, since the bench's
binding outranks it. `Journey/ProcessClockAssignmentInSpec` flags the assignment in
any spec file unless it is restored: an enclosing group's `around` hook captures
`Journey.process_clock` and reassigns it, or an `ensure` around the assignment
reassigns what its body captured.

```ruby
around do |example|
  seeded = Journey.process_clock
  example.run
ensure
  Journey.clock = seeded
end
```

## Manufacturing mid-flight states

By stage **name**, never by step count, and always through a retrace:

```ruby
feed_reconciliation = walk(:ask_summarizer, travelog: :a_merge)          # runs :ask_summarizer under interception

feed_reconciliation = retrace(travelog: :a_merge, to: :ask_summarizer)   # cursor parked ON the stage, not yet run
feed_reconciliation.continue                                             # runs it
```

`walk(:stage)` is the default way to prove one stage: it replays to the stage and runs
exactly that stage. `retrace` parks without running — its target is a checkpoint name or
a bare stage name — for an example that arranges something first, or stops somewhere
that isn't a stage; `continue` (one stage) and `continue(expect:)` (a stage name, a
predicate, or a matcher, checked against what just ran) are how an isolated scout is
stepped from there. Step-count literals coupled to
itinerary shape (`5.times { … }`) are forbidden — they break silently when the
itinerary changes. A spec never calls a stage method directly; `send(:stage_name)` is
reserved for examples where bypassing the machinery is itself the point (and the raw
`name!` forms exist exactly for unit-testing an action or receive body off-manifest).

A state few real walks would ever produce quickly — many stages deep, or one no
production path reaches at all — is a **snapshot travelog** (above), not a longer walk
built by hand.

## Crashes

A snag is a failure the journey sees: the stage's attempt classifies the error and the
row is written. A crash is a process that dies mid-stage: nothing reacts, nothing is
written, and the next process finds the run where its last boundary left it.
`crash_in` is the crash:

| | the journey reacts | row written | the resumed journey's ledger |
|---|---|---|---|
| `fail_at` (a snag) | yes | yes, at the snag | as of the snag |
| `fail_at(stage, after: :body)` (a snag at the stage's exit) | yes | yes, with the cursor still on the stage | everything the stage handed over |
| `crash_in` | no | no; it stays at the previous boundary | as of the previous boundary |
| `refuse_write` (a refused write) | yes, in memory; the job, sweep or launch reacts to the classified error | no; it stays at the previous boundary | as of the previous boundary |

A snagged journey is still the one in memory, and `continue` retries it. A crashed one
is dead; the resumed journey is the one `find` builds from the row.

Park on the stage with `retrace(to: :stage)`, crash, resume, and drive on.
`walk(:stage)` has already run the stage, so it is the wrong way to arrive:

```ruby
passthrough enact: :charge_transcription_quota do
  context "with a real quota account" do
    provide(:quota_policy) { Podhost::QuotaAccount.for(account_id: "test_account") }

    it "debits once when the process died right after the charge landed" do
      run = retrace(to: :charge_transcription_quota)
      resumed = crash_in(:charge_transcription_quota, after: :charge_transcription_quota).resume
      resumed.continue

      expect(Podhost::QuotaEntry.where(kind: "transcription", source_id: run.id).count).to eq(1)
      expect(resumed).to have_enacted(:charge_transcription_quota).exactly(2).times
    end
  end
end
```

- **The three crash points.** With no `after:` nothing more runs. `after: :body` runs
  the whole body and dies once it returns normally; everything the body did in memory,
  ledger entries included, dies with it. `after: :name` dies right after the stage's
  first handover of `:name` reaches the scout's enactor — and, passed through or
  integrated, after the action ran — but before the handing journey's ledger records
  it. A per-item effect crashes after its first item.
- **Deep by address.** A child the stage excurses under the scout's outfit hands over
  through the scout's enactor, so `after: :name` takes its handover as readily as the
  journey's own: the first of that name in crossing order, child or parent, is the one
  that crashes. The crash escapes the child's attempt and the excursion unclassified,
  so neither the child's progress nor the parent's row is written, and the resumed
  stage excurses the child again from the row before the stage. A journey driven
  under its own outfit (a host's private journey under `Journey.private_outfit`) hands
  over through that outfit's enactor and never meets the crash point.
- **Isolated proves the re-handover; passthrough or integrated proves the world's
  dedup.** The ledger lost the entry, so the resumed stage hands the effect over again:
  `have_enacted(...).exactly(2).times` counts both, because the scout's journal and
  manifest carry across the crash. Only an action that really runs can show the world
  absorbing the second one, as the quota account does above.
- **The dead journey refuses to drive.** The in-memory journey `crash_in` killed raises
  `TestBench::DeadJourney` on its next drive, `abandon!` or `post`, so an example cannot quietly
  go on with a process that no longer exists. `crash.journey` keeps it for inspection;
  drive what `resume` hands back. `resume` finds the run once: asking the same crash
  again hands back the same journey.
- **Refusals, a crash that never happens, and a raise.** `ArgumentError` means the
  example is set up so no crash could mean anything — an in-memory class, a run whose
  haven has written no row yet, an unknown stage, a journey that already died, a run
  already over, or a scout not parked on the stage. If the stage returns, or throws its
  outcome (`fail!`, a wait), without reaching the crash point — a body that never makes
  the named handover, a handover `unique_by:` elides, one a `fail_at` fault strikes
  first, or a crash the stage rescued and went on from — `crash_in` raises
  `TestBench::ExpectationFailed` before the stage's outcome is applied. Its message
  names the crash point and when it fires: `crash_in(:apply, after: :shelve) never
  crashed; it fires on the first handover of :shelve to land through the scout's
  enactor, by this journey or a child it excursed`. If the body raises, `crash_in` raises that error itself, again before any
  outcome is applied. Either way nothing is written and the journey is dead, since what
  it did in memory never reached the row; `reload` (or the sugar's) finds the run again.

Limits:

- **`crash_in` models process death only.** A write the store refused and answered is
  [`refuse_write`](#refused-writes-refuse_write-refuse_ending-refuse_lodging).
- **A bench crash is a raise nothing rescues, not a kill.** Stage `ensure` blocks run,
  where a killed process would run none; whatever they leave behind is a bench artifact.
  A stage body that rescues `ScriptError` or `Exception` catches the crash; one that goes
  on from there fails the example as above.
- **Mail does not follow `find`.** A handle is flight-only
  ([ADR-0019](../adr/0019-mail.md)): mail posted to the dead journey,
  or claimed by it, is not delivered to the found one, and an `after: :body` crash in a
  `receive` stage parks on resume. Post after `resume`, as a sender in the resuming
  process would. Posting to a dead journey is not refused.
- **A child already written stays written.** An `after: :body` crash on a stage that
  excursed a durable child re-excurses on resume; whether the resumed stage finds that
  child or mints another is the stage's own concern. `EpisodeImport`'s
  `open_reconciliation` mints a second reconciliation run today.
- **A crashed stage leaves no leg.** Its needs are credited to the resumed leg of the
  same stage.
- **Abandoning stages.** A stage that calls `abandon!` has written its ending before an
  `after: :body` crash, so a crash there resumes nothing.
- **Travelog bodies.** A body may `crash_in(...).resume`, then drive on with the scout's
  own verbs.

## Refused writes: `refuse_write`, `refuse_ending`, `refuse_lodging`

A crash is a process that died: nothing more ran, nothing was written, the row stays at
the previous boundary, and nobody reacts until the next process `find`s it. A refused
write is a process that lived: the stage ran to its end, its outcome was applied in
memory, and the store refused to write it. The run's haven classifies the refusal
(`StoreError`, `FaultyRecordError`, `StaleStoreError`), which escapes the drive — never
the stage's own rescue — to whoever owns retries: the job retries the run or ends it,
the sweep counts it, the launch refuses.

The verbs and their `refusal_unfired` check belong to the RSpec support
(`lib/journeys/rspec/journey_store_faults.rb`); the framework ships the store faults
they script (`Journey::TestBench::StoreFaults`).

```ruby
refuse_write(subject, at:, with:, into: nil, once: false, times: nil)
refuse_ending(subject, with:, at: nil, once: false, times: nil)
refuse_lodging(klass, with:, once: false, times: nil)
```

Each answers the script it armed. The paid reconciliation call whose answer-carrying
write is refused until the job's retries run out:

```ruby
refuse_write(Podhost::FeedReconciliation, at: :ask_summarizer, into: :apply_results,
             with: ActiveRecord::ConnectionFailed.new("connection lost"), times: 3)
drive_parent
```

- **Any kind of spec.** With the bench's spec support loaded, every example writes its
  durable runs through the bench, so a
  refusal reaches a run a `JourneyJob` finds, a sweep loads or a launch builds, armed
  before or after the run was found, and no scout is needed.
- **The subject.** A durable class addresses every run that is one, subclasses
  included. A run addresses its id, whichever object holds it: the run in hand, the one
  a job finds, the one a sweep loads. `refuse_lodging` takes a class only, since a
  run's first write comes before it has an id. No stage writes a run's row; it is
  written when the run is launched, handed off through its launch strategy. A
  scout drives its subject in place and never launches it, so the scout writes a
  fresh durable subject's row explicitly before it first drives or reloads it,
  standing on `:embark`.
- **The three writes.**

  | Write | Which | Refused by |
  |---|---|---|
  | lodging | a new run's first write: a launch, a claim's stake, a `create!`, a waypoint's park, the scout's write of its unlaunched subject | `refuse_lodging` |
  | boundary | every later write: a stage's commit, a diversion, a snag, a wait, a launch of a stored run | `refuse_write` |
  | ending | `abandon!`, a declared failure, arrival | `refuse_ending` |

  The last stage of every itinerary is `:arrive`, so arrival is `:arrive`'s ending, and
  a declared last stage's commit is a boundary write. `refuse_write` never refuses an
  ending, so a run whose boundary write was refused can still be ended.
- **`at:` is where this run object's lodging stands; `into:` is where the write moves
  it.** `at:` is the stage the lodging last wrote, or restored the run at, not what the
  row holds now: a column write or a `meanwhile` behind its back does not move it, and
  two objects holding one run each keep their own. Name both when the stage can divert
  on a restored run: a `FeedReconciliation` found at `ask_summarizer` first diverts back to
  `query_candidates`, which is a write at `ask_summarizer` too; `into: :apply_results`
  addresses only the commit that carries the answer. `into:` equal to `at:` is a snag's
  or a wait's write.
- **What a refusal raises.** A `StandardError` is classified by the run's haven, as its
  store would classify it:
  - the ActiveRecord haven: a record fault or text PostgreSQL refuses is
    `FaultyRecordError`, `ActiveRecord::StaleObjectError` is `StaleStoreError`, anything
    else is `StoreError`;
  - the in-memory haven: always `StoreError`, with `refused_by` naming the cause.

  A `Journey::StoreError` is raised as given. The error carries no cause and names only
  the cause's class. A class is built afresh at each firing; one that cannot be built
  from a message is refused at the call, so pass it as an instance.
- **How many.** `once:` and `times:` count as they do for `fail_at` and
  `Fakes::Scripted`; with neither, every matching write is refused. The count lasts the
  example, through every `find` and job retry. A run's own scripts are offered before
  its class's, each in the order armed, and the first unspent one that matches strikes.
- **What it leaves.** The refused write never reached the store, so the row stays at
  the boundary the run last wrote, and a `find` sees that boundary. The run in hand
  keeps its in-memory outcome, and the ActiveRecord row object stays clean. A refused
  ending clears the run's in-flight fields first, as every haven's ending does.
- **What it never strikes.** It skips `claim_current`, column writes (`end_unloadable`,
  a sweep's column ending, a purge's redaction) and reads; a restore fault is
  raised by `find`, not by a write, and no verb scripts it.
- **The script.** `script.refusals` lists each refusal as `run_id`, `write`, `stage` and
  `error` (the raised error's class name); `script.fired?` says whether there was one.
- **A registry built from nothing is outside the bench.**
  `Journey.with_havens(HavenRegistry.new(…))` is refused. Build from
  `Journey.havens.with(…)`, as `with_memory_havens` does.
- **What the database saw is not the bench's.** For transaction depth or the SQL a
  write ran, subscribe to `sql.active_record`. Bench refusals are pure Ruby and never
  see the connection.

A script that never fired is the `refusal_unfired` finding (see
[Strict diagnostics](#strict-diagnostics)).

## The world between legs

`meanwhile { … }` is the world acting between two legs: a row another process
rewrites, a fake whose state moves. It changes the world the journey reads, never the
journey's own fields, which are the thing under test.

A durable journey sees such a change only once it is found again. A running process
holds its run in memory, so a change to the row reaches the run when the next process
finds it. Change the world, `reload`, then `continue`. Without the `reload`, the held
journey keeps its in-memory view and drives on as if nothing changed. Its next save is
refused as stale only when the change bumped the row's `lock_version`, which an
`update_all` does not.

```ruby
it "ends the run when its row is relabeled purged while it is in flight" do
  retrace(to: :persist_notes)
  meanwhile("a row relabeled behind a live run") { relabel_purged(current_scout.journey) }
  run = reload # the next stage runs in a process that finds the relabeled row

  run.continue

  expect(run.error).to eq(:account_purged)
end
```

Which tool tells which story:

| The story | Tool |
|---|---|
| The world changes between two legs | `meanwhile { … }`, then `reload` for a durable journey |
| A collaborator misbehaves inside one stage, such as a race between a read and a write | a scripted fake: [`fake.failing` / `fake.answering` / `fake.after`](#scripted-fakes-fakesscripted) |
| An answer fails | [`fail_at`](#scripted-faults-fail_at) |
| The process dies mid-stage | [`crash_in(:stage, after:)`](#crashes) |
| A run's own write is refused | [`refuse_write` / `refuse_ending` / `refuse_lodging`](#refused-writes-refuse_write-refuse_ending-refuse_lodging) |

- **`meanwhile` changes the world, not provisions.** To change an *answer* between legs,
  `provide` a need's new value before the stage that reads it, or script it with `fail_at`.
- **A `meanwhile` in a travelog body runs on every replay of that body.** Two retraces
  through it in one example run its block twice; each retrace's scout journals its own
  run of it.

## The standard coverage for a journey

- Every stage with logic of its own has an example that **claims something about what
  it did** — usually a `walk(:stage)`. A leg is the side effect of walking: the replay
  that reaches a stage already credits the sweep with it, so the claim is the example's
  job. The final stage is the exception: no replay concludes it, and the generated
  whole-trip example is integrated and records none, so only an isolated example that
  runs it credits it. A host can lint for an example
  whose every claim is about the cursor (`be_at`, `be_past`, a `log` or `cursor`
  equality, a `walk`/`continue` whose `expect:` names a stage); a cursor claim beside
  any other claim is a guard and passes, and so does `be_finished`. Where the journey
  goes *is* the behaviour — a divert back, a resume going back for more, an order —
  the file's count is held in the lint's configuration, with the reason.
- Each recoverable snag, scripted with `fail_at` or on a scripted fake, and that
  stepping again retries the same stage.
- Each terminal `fail!`/`fail_on` path, and that it marks `failed?` without retry.
- The disposability guard (driving a finished/failed journey raises).
- `succeeded?`/`snagged?`/`failed?` transitions.
- For AR journeys: a `find`-reloaded record resumes with declared members intact
  (`retrace(..., reloaded: true)`).
- For a durable stage whose effect and boundary can part: `crash_in(:stage, after: :effect)`,
  then `resume`, proving the effect lands once.
- For waiting journeys: the park is observable, and the anchor holds across
  re-entry.
- For chartered journeys: an undeclared handover is refused — and, once needs are
  chartered too, an undeclared need.
- **The sweep** names exactly what is missing across the whole atlas
  (see [The sweep](#the-sweep)).

### A journey that transforms its input

Some journeys only turn their input into an answer: no needs, no enactments, one stage.
Such a class is a journey only because another journey drives it as an excursion;
undriven, it would be a plain object
([ADR-0001](../adr/0001-a-process-is-a-journey.md),
[When a plain function is right](18-where-behaviour-goes.md#when-a-plain-function-is-right)):

```ruby
class RefundEligibility
  include Journeys::Journey

  RETURN_WINDOW_DAYS = 30

  def initialize(days_since_purchase:, opened:)
    @days_since_purchase = days_since_purchase
    @opened = opened
  end

  def eligible? = @eligible

  stage def decide = @eligible = !@opened && @days_since_purchase <= RETURN_WINDOW_DAYS
end

class RefundRequest
  include Journeys::Journey

  excursion :check_eligibility, RefundEligibility
  # ...
end
```

Its spec has one shape. The group's `given` is the ordinary case, which the `:default`
travelog walks. Each other scenario is a travelog named for it, whose body gives only
what makes it that scenario
([`given`: one verb, three scopes](#given-one-verb-three-scopes)). Each scenario's claim is an example of one line, and
`trip` holds the claim about the whole trip:

```ruby
RSpec.describe RefundEligibility, type: :journey do
  given { { days_since_purchase: 3, opened: false } }

  travelog :opened_box do
    given opened: true
    traverse
  end

  travelog :last_day_of_the_window do
    given days_since_purchase: 30
    traverse
  end

  travelog :past_the_window do
    given days_since_purchase: 31
    traverse
  end

  trip :default do |refund_eligibility|
    expect(refund_eligibility).to be_finished.and be_eligible
  end

  it "refunds an unopened box on the window's last day" do
    expect(retrace(travelog: :last_day_of_the_window)).to be_eligible
  end

  it "refuses an opened box" do
    expect(retrace(travelog: :opened_box)).not_to be_eligible
  end

  it "refuses a purchase past the window" do
    expect(retrace(travelog: :past_the_window)).not_to be_eligible
  end
end
```

That is the whole file. It has no example for `embark` or `arrive`, and
no travelog bounded with `ends_at:` to stand one on. Each `retrace(travelog:)` walks
its scenario isolated to the end, so it records a leg for every stage, the final one
included. None of those three stages has logic of its own, so the
[coverage rule](#the-standard-coverage-for-a-journey) asks nothing more of them. The
scenario examples are the claims about `decide`. The `trip` runs in the generated
whole-trip example, which is integrated and credits no stage, so it never replaces a
scenario example.

## Strict diagnostics

Every `type: :journey` example runs at `posture: :strict` — everything the framework
registers raises — with one exception: an `archetype_answered` finding warns.
An example or group tagged with another posture (`posture: :development`) wears
that one instead, for a spec about how a posture reports.

Seven findings are the bench's own, read straight off a scout's own journal after the
example body has already passed, and never replacing a genuine assertion failure:

| Finding | Fires when | Mode | What it means |
|---|---|---|---|
| `stand_in_asked` | a need fell all the way to the last rung — nothing (no provision, no registry answer, no default, no archetype) said anything about it, and something then read it | raise | provide the need, or find why its production default never ran |
| `archetype_answered` | a need resolved through its declared `as:` archetype rather than a real default or provision | warn | works as a placeholder, but the real collaborator or value was never exercised here |
| `provision_unread` | a `provide` was written and nothing ever read it | raise | dead setup — usually a name mismatch, or a provision at the wrong scope for what actually reads it; for a companion's name, the message says to `accompany` it. Matched by exact address, so `provide(:x)` is reported when only `x[3]` was asked and read `provide(:x, 3)`. A travelog body's provision shadowed by the example's own answer to the same address is not reported; when the read happened is not considered |
| `transact_replayed` | a `provide` for a transact's address went unread because a replay at that address answered from the ledger | raise | the answer was recorded by an earlier walk, usually a travelog's, so the example's provision never stood in; provide it before the walk that first asks it, or drop it. Reported in place of `provision_unread` for that provision. A transact's answer accounts only for the provision of the source that gave it |
| `accompany_unread` | an example's or a travelog body's `accompany` was written and no companion read answered from one | raise | dead setup, as `provision_unread` is; a group's `accompany` is lazy and never reported |
| `untagged_passthrough` | a seam was opened with the in-body `passthrough(:name)` verb rather than a static tag | warn | it works, but `--tag integration` can't see it; tag it statically (metadata, or the group macro) instead |
| `fault_unfired` | a `fail_at` was scripted and nothing crossed its address afterwards | raise | dead setup: a typo, a fault scripted after its crossing, an `after_effect:` fault on a need, a handover the ledger elided, or an instanced fault on an enactment handed over under other instances, which the message lists |

The rest are registered on `Diagnostics.registry` and fire live, the moment the
crossing happens, rather than waiting for the example to finish:

| Diagnostic | Fires when | What it means |
|---|---|---|
| `snapshot_round_trip` | at every resting state (a committed or snagged stage, a failure, a wait), a class's snapshot comes back different after capture, restore, and re-capture | a resumability bug — the member that drifts needs a custom conversion, or an ivar the class forgot to declare |
| shadowed needs (`no_shadowed_needs`) | an inline `need(:key) { … }` in a stage body shadows a key the class already declares | move the block into the declaration, or read the ivar instead of resolving the need again |
| undeclared edges (`undeclared_edges`) | a journey hands over an effect its class never declares, on a class that declares at least one enactment | declare the enactment, or don't hand it over |
| re-asks (`need_reasked`) | a stage attempt asks one need address, name and instance, a second time | name each ask (`need(:x, id)`), assign the first answer to a local, or declare the need `fresh: true` if every read must be live; a retry or a resume is a new attempt |
| actions that write state (`effect_wrote_state`) | an action that really ran (passed through, or integrated), an enactment's or a transact's, wrote a snapshot member, a field or an ivar of its journey, a helper's write included | a result the journey reads is a need, or a transact if repeating the effect would be harmful ([ADR-0041](../adr/0041-enactments-are-one-way.md)); see [What an action wrote](#what-an-action-wrote) |

Every diagnostic in this table raises under `:strict`, whatever mode each defaults to
on its own — the posture a host wears is what decides, not the listener.

The postures a host or an example can wear:

| Posture | Diagnostics | Mode |
|---|---|---|
| `:strict` | every registered one | raise |
| `:development` | `no_shadowed_needs`, `need_reasked`, `effect_wrote_state` | warn on every occurrence |
| `:guarded` | `no_shadowed_needs`, `undeclared_edges`, `need_reasked` | tally: the 1st, 10th, 100th, … occurrence of each fingerprint ([ADR-0043](../adr/0043-production-diagnostics-are-tallied-not-silent.md)) |
| `:production` | none | — |

A spec about tallying wraps its walks in
`Diagnostics.throttling_with(Journey::RepeatThrottle.new) { … }` so its count starts
at zero and does not reach the next example. Its assertions read the reported
`Finding`'s `message`, `suppressed` and `key`.

### What an action wrote

`effect_wrote_state` sees only an action that really runs: an intercepted one writes
nothing, so only a walk that passes it through or runs integrated reports it, and a
`type: :model` walk wears no posture at all. A persisted snapshot member and a field are
compared by their serialized data, so a write in place shows; every other ivar, a
`persist: false` member included, by identity, so one mutated in place does not. A memo
first filled inside an action is a write like any other: fill it in the stage. A journey
the watch cannot picture (a capture hook that raises) is reported as not watched, naming
the exception's class. An application with actions still to reshape holds them by
registering, under the same name, a subclass whose `held_writes` names each effect and
the names it may write.

One more belongs to Podhost, not to the framework, whose own findings are the
registered ones in the second table; an application using only the framework has no `script_unfired`. It runs after
every example of any type, not only `type: :journey` ones: **`script_unfired`**, a
[`Fakes::Scripted`](#scripted-fakes-fakesscripted) script that never fired by the end
of an example that otherwise passed. It raises, failing that example. It is dead
setup: a `matching:` that never matches, an `on_call:` past the last call, a script
armed after its call, or a method only an intercepted action reaches. A failed or
pending example keeps its own verdict, and a generated whole-trip example is not
checked.

**`refusal_unfired`** runs after every example of any type: a
[refusal](#refused-writes-refuse_write-refuse_ending-refuse_lodging) scripted with no
count that refused nothing, or one with `once:` or `times:` that refused fewer writes
than it named. It raises, failing that example. It is dead setup: a stage that never
reaches the store, an `at:` or `into:` the run never writes, a subject the example never
writes, or a run written under a registry built from nothing. A failed, pending or
generated example is not checked, so a generated example cannot be relied on to arm a
refusal.

## The sweep

Separate from the diagnostics above: an accounting pass over the whole atlas, built at
the end of a suite run from what every `type: :journey` example actually walked. A
class inherits the DSL from a superclass without re-including it, so a subclass reaches
the atlas and the sweep too — a class that declares `abstract` charts nothing on its
own account, and a concrete descendant answers for the itinerary instead.

- **It reports by default, on every run**, and reporting is all it does — nothing about
  it fails a spec run by itself. A host's rake task can reprint the last run's
  report without re-running anything.
- **`JOURNEY_SWEEP=strict` is an opt-in** a person runs deliberately
  (`JOURNEY_SWEEP=strict bundle exec rspec`), and it only enforces anything when the
  whole suite ran with no filter — a narrowed run (one file, a `--tag`) warns "partial
  run; sweep not enforced" instead of claiming an atlas it couldn't fully see is clean.
  A host's CI sets it on its full-suite step, so a strict
  finding fails the build there.
- Each finding names a journey class, and usually a stage and a name:

| Finding | Means |
|---|---|
| `unshaken` | no example ever drove this stage at all — no leg exists for it |
| `unrehearsed` | every leg for this stage opened a `passthrough` — nobody proved the stage's own logic with every seam shut |
| `unopened_read` | a need's production default ran at this stage, and no leg at the stage opened it with `passthrough` |
| `unopened_enactment` / `unopened_excursion` | an effect's, or a sub-journey's, own real default never ran — every leg intercepted it |
| `hand_waved` | every leg that read this need met a stand-in or an archetype rather than a real value |
| `missing_walk` | the class's `:default` travelog never reached `:finished` |
| `untagged` | a hint, not a gap: some example opened a seam with the in-body `passthrough` verb instead of a static tag |
| `shared_default` | inventory, not a gap: a read declared `default_of:` runs a block its class declares under another name, proven where it is declared. A source with no block of its own (answered by `name!` or a provision) credits nothing, and the read stays an `unopened_read` |

Every finding but `untagged` and `shared_default` counts toward the strict tally;
those two are reported and never enforced. A seam is credited by a leg, and only an
isolated example records legs: an example whose walk reaches the stage with the seam
passed through clears its `unopened_*` finding, while an integrated one
(`retrace(integrated: true)`, the generated whole-trip example) shows the default
fired and credits no seam. Where the per-example diagnostics above catch one
crossing inside one example, `hand_waved` here looks across every leg the whole
suite recorded for that stage — one leg answering the need for real is enough to
clear it. The report ends with a pasteable skeleton for each strict finding — a
`passthrough` block, a `provide`, or a whole `type: :journey` file — so closing one
is copying, not composing from scratch.

[Chapter 17](17-guardrails.md) walks through these mistakes as short stories: a
journey that looks fine, the spec that catches it, the failure it prints, and the
fixed code.

## The charter and the manifest are different objects

A spec touches both, and it is worth knowing which one just spoke. `have_enacted`
reads the **journal** (a scout of this example) or the **manifest** (a bare traversal):
what the enactor recorded *this run* doing. The **charter** is what the class declared
it would *ever* do ([chapter 5](05-enactments.md)).

An entry is a copy, as deep as the payload class's own `dup` — one dup past a Hash,
Array or Set. `ShowNote#initialize_dup` copies its `sources`, so a stage folding in
a later episode's provenance cannot reach back into an entry already filed; a payload
class that shares a mutable member would share it here too.

A journey is the exception: it is filed as itself. A journey is a process with
identity, and a row-backed one's `dup` is a template for a new row with no id. Anything
else that wants identity does not belong in a payload at all — hand over a reference.
`EpisodeImport`'s charge names the run as `to_global_id`, a value whose copy is equal to
what was handed over, and one that cannot be taken of an unsaved run, so the
charge's replay key is never silently absent.

What a reference costs is that it says *which* record and never what its columns held
at the time. It is why a purge assertion names an account rather than reading a
record's attributes back out of the manifest.

A listener is handed no entry. An `effect_enacted` payload is the live payload the
enactor received, so a stage that goes on writing to what it handed over rewrites what
the listener holds ([chapter 15](15-listeners-and-telemetry.md)). The bench's journal
is a listener, so an excursion crossing names the child's live construction arguments —
for the length of the example, the same bounded price the bench pays elsewhere for
driving real objects.

So on a chartered journey an improvised effect never reaches an expectation. It raises
`UndeclaredEnactment` at the handover, from the class, before any assertion runs — and
that is the charter working rather than the spec being wrong. The same goes for an
inline `need(:key)` on a journey that took `charter :needs`: it raises `UndeclaredNeed`
however you provide it, because the macro never declared the key. Declare the effect or
the need, or probe an unchartered class.

`require_charter` is checked on the **first drive**, not at class load — so a subclass
that never chartered fails inside its own spec, with a message naming the class that
imposed the requirement. It looks like a load-time mistake and surfaces at drive time,
which is the one place a reader will be looking.

## Where `type: :journey` ends

Recording effects is interception: behavior that only means something when the effect
really happens — transactional rollback, purge-cascade completeness, a notification genuinely
delivered, the real subscription boundary refusing — stays a **`type: :model`** spec driving
the journey for real (overrides through `Podhost.overrides`, not per-instance
setters). The `type: :journey` section alongside it, plus a `passthrough` leg per seam
that has a real default worth proving, covers everything else in domain language rather
than framework mechanics.

A section that stays `type: :model` is one of four kinds, and its comment names the kind
in words ("— real rows"), never by number:

- **Real rows** — transactional rollback and cascade completeness.
- **The subscription boundary** — refusing below the seam, in `AccountServicesFactory`, which no
  provisioner reaches.
- **Across a process** — a `find`-restored run, content-free members, a `JourneyJob`
  resume, `StaleStoreError` on a moved row. `JourneyJob` finds its run outside any scout,
  so no scout's answer reaches it; a scripted store refusal does, through the run's
  haven ([`refuse_write`](#refused-writes-refuse_write-refuse_ending-refuse_lodging)).
- **The effect landed** — a delivered notification, a purged store, a charged ledger row.

A `type: :journey` example never asserts on a store an enactment would have written —
the enactor filed the handover and never ran it, so any store an action would have
touched stays exactly as the example's own setup left it. Read the payload the run
handed over instead (`enacted(:name).sole.payload[:kwargs][:member]`, `sole` because "exactly one
handover" is usually part of the claim); if the property really is that a write landed,
that is the `type: :model` spec above, not this one.

A subscription is a premise, not a collaborator. The bench registers no standing answer for
`subscription_live`, so a spec says whether the account is subscribed: `provide(:subscription_live) { true }`
for the walk, `false` where the early exit is the point. That answer only decides the
journey's own exit; the subscription check that refuses a write sits in the factory's wrappers,
below the bench, so a `type: :model` example drives it with real subscription rows and no
provided answer. Each stage that reads the fact keeps one `passthrough need: :subscription_live`
leg, so the default that asks `Podhost.subscribed?` runs for real at that stage.

The **step cap** guards every example: an accidental stage loop raises
`StepCapExceeded` carrying the tail of the log — the loop's own confession — instead
of hanging CI. Raise the cap per example for a legitimately long walk.

## Pitfalls

| You wrote | Instead |
|---|---|
| `allow(Thing).to receive(...)` in a journey spec | `provide` — if it can't be provided, a seam is missing; fix the journey |
| Hand-wrapping a collaborator to make an answer or a handover fail once (an `and_wrap_original` counter, `allow_any_instance_of`) | `fail_at(:need_or_enactment, with:, once: true)`; for one ask of a need asked more than once, `fail_at(:need, id, with:, once: true)`; for one handover of a `unique_by:` enactment, `fail_at(:enactment, id, with:, once: true)` |
| `allow_any_instance_of(Record).to receive(:save!)`, a stub on the row read out of a run's lodging (`instance_variable_get(:@row)`), or a stub on a lodging's `write`, to make a run's own write fail | `refuse_write(run_or_class, at:, with:)`, `refuse_ending`, `refuse_lodging`: the store refuses the write, and the run's haven classifies the refusal |
| Counting calls on a fake to pick the nth fresh ask | `fail_at(:x, n)` or `provide(:x, n) { … }` |
| `Class.new(SimpleDelegator)`, `define_singleton_method` or an `and_wrap_original` counter around a fake, to make one of its own calls misbehave | `fake.failing` / `fake.answering` / `fake.after` on the fake itself, with no `provide`. Some specs still wrap fakes this way; don't copy them |
| `fail_at` before `retrace` | Refused; script it on the scout `retrace` hands back |
| `journey.some_field = …` to stand for the world changing between legs | `meanwhile { change the row or the fake }`, then `reload` for a durable journey; the journey's own field is the thing under test, not the world |
| `have_received(PayoutMail)` to check a journey's mail | `have_received_mail(PayoutMail)` (or `have_posted_mail`) — `have_received` is rspec-mocks' message spy, here as everywhere |
| `walk(:x)`, or `retrace(to: :x)` then `continue`, with only a cursor assertion | Claim what the stage did, or delete the example if the stage has no logic of its own — the replay already credited every stage it walked. Keep one for the final stage, which no `retrace(to:)` concludes. A host's lint can report it |
| A comment explaining how the bench works | A finding in [`testing-findings.md`](../testing-findings.md); a design reference cites this guide, the glossary or an ADR |
| `provide(:a_companion)` | `accompany(:a_companion)` — `provide` answers needs only, and trips `provision_unread` |
| `excurse(:address) { … }` to can a bare/class-form excursion | `current_scout.can(:address) { … }` — the `provide` half of the sugar is unread and trips `provision_unread` |
| Asserting DB/fake state an enacted action would have written | The action never ran, so the fake holds exactly what the example's own setup put there and the assertion passes whatever the code does. Assert the handover (`have_enacted(...).with(...)`, or `.not_to` for a write that must not be asked for), or pass the enactment through when the claim is that a write landed |
| Digging one handover out by payload, `journal.enacted(:shelve).map { _1.payload[:kwargs][:item_id] }` | `have_enacted(:shelve, 4711)`, with `.with(...)` or a count on that address |
| A whole-itinerary `log` literal to claim that one stage precedes another | `have_walked_in_order(:first, :second)` — the literal breaks on every unrelated stage added, and hides which order mattered |
| Loosening an assertion to get past interception | Never — convert it, value-for-value |
| `enact(:improvised)` in a probe against a chartered journey | The charter refuses it before the assertion runs; declare the effect, or probe an unchartered class |
| Implicit subject | `given { { … } }`, or an explicit `subject(:name)` |
| A nested `let` named like the subject, to vary the subject a travelog starts | `given` in that travelog's body; `start { … }` for a construction `given` can't express. The `let` shares one memoization key with the subject, so which value an example walks depends on which it reads first |
| `start { described_class.new(…) }` to vary one keyword | `given key: value` in the travelog body, or `retrace(given: { key: value })` |
| A collaborator in `given` (`given transcriber: fake`) | `accompany` it ([ADR-0037](../adr/0037-needs-are-facts-companions-are-how-they-are-answered.md)); `given` carries identity and input only, and refuses a declared need or companion |
| `Time`/`sleep`/`Timecop`/`travel_to`/`freeze_time`/`written_at`/`touched_at` in a journey spec | `provide` the time need; `elapse` the example's clock; a claim about process time goes in the `type: :model` sibling |
| Providing a static transcript when counting adapter calls | Provide a block that calls the fake, so the call actually happens |
| A hung spec on a mail/wait loop | The step cap already converted it into `StepCapExceeded`; read the log tail it carries |
| A local variable named `run`, or the class name shortened to a verb-reading word | Name it after the class's own demodulized name (or an unambiguous single-word noun shorthand) — `run` reads as an instruction, not a subject |
| A hand-built object standing in for "many stages deep" | A snapshot travelog (`travelog :name, at:, snapshot: {...}`) — declared, not typed into an example |
| Nesting a `type: :model` group inside a `type: :journey` one | Top-level siblings in the same file — the outer group's standing outfit is exactly the isolation the inner one exists to drive past |
