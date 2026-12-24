# 1. Journeys and stages

A Journey models one run of a multi-step, non-transactional process
([ADR-0001](../adr/0001-a-process-is-a-journey.md)). The class declares the process;
the instance is one specific execution of it, and its own record of how that
execution went.

## Declaring a journey

```ruby
class EpisodeImport
  include Journeys::Journey

  attr_reader :show_notes

  stage def fetch_audio      = @audio = need(:audio) { audio_store.fetch(@url) }
  stage def transcribe       = @transcript = excurse(TranscriptAcquisition, audio: @audio)
  stage def generate_notes   = @show_notes = compose_notes(@transcript)

  def initialize(url:) = @url = url

  private

  def compose_notes(transcript) = "…"
end
```

- **Name it as a noun-ified process** — `EpisodeImport`, `FeedReconciliation`,
  `CandidateSelection`. Never `FooJourney`; the same rule holds for inner classes
  (`FeedReconciliation::CandidateSelection`).
- `stage def name … end` declares a method and adds it to the **itinerary** in
  declaration order. `stage :a, :b` registers already-defined methods, and
  `stage(:name) { … }` captures the body as a block — one name only, since one body
  cannot be two stages. `diversion` takes all three the same way.
- **Stage bodies are private** (as are `embark`/`arrive` overrides and diversions).
  The machinery resolves stages by name internally; a public stage invites callers
  to run stages out of order, outside the commit-or-snag transaction. A journey's
  public API is verbs (`traverse`/`traverse!`/`continue`/`launch`), predicates, and
  the domain readers over accomplished state.
- Stage bodies communicate through plain ivars (`@audio`, `@transcript`) — the
  composed-method pattern. Declare with `snapshot` anything a later stage depends on
  across a process boundary ([chapter 14](14-snapshots-and-persistence.md)).

## An application's own module

An application writes one module of its own, `MyApp::Journeying`, and its journeys
include that module, never the framework directly. Its inclusion hook includes
`Journeys::Journey` into the including class, then declares whatever every
journey of the application shares
([ADR-0037](../adr/0037-needs-are-facts-companions-are-how-they-are-answered.md)).
An application with ActiveSupport writes it as a Concern:

```ruby
module MyApp::Journeying
  extend ActiveSupport::Concern

  included do
    include Journeys::Journey
    companion(:features_adapter) { MyApp.features_adapter }
  end
end

class EpisodeImport
  include MyApp::Journeying
end
```

A Concern's `included` block runs once per lineage: a subclass that includes the
module again declares nothing twice. A plain `self.included` hook runs on every
include, so without ActiveSupport the hook guards against a subclass's re-include
itself:

```ruby
module MyApp::Journeying
  def self.included(journey_class)
    return if journey_class.superclass.include?(self)

    journey_class.include Journeys::Journey
    journey_class.companion(:features_adapter) { MyApp.features_adapter }
  end
end
```

- **The framework goes into the class.** `Journey`'s inclusion hook extends
  whatever includes it with the DSL, so a module that includes the framework in
  its own body puts `stage`, `need` and `companion` on the module's singleton
  class instead of on the journey class.
- **A durable journey still writes one include.** An application's own durable
  module composes its `Journeying`, so a durable journey includes that and nothing
  else.
- **A base class is optional.** An application may define one that includes its
  module, but the framework never asks for one. It ships no standard needs and no
  standard companions: every one an application's journeys read is declared in
  the application's own code.
- The examples elsewhere in this guide include `Journeys::Journey` directly,
  as the smallest form that runs on its own.

Podhost's is `Podhost::Journeying`, which `Podhost::ActiveModelJourney` composes.

## The itinerary and lifecycle

Every itinerary is: `:embark`, the declared stages in order, then `:arrive`, then
the reserved `:finished` sentinel. A fresh journey's cursor stands on `:embark`.

`embark` and `arrive` are blank, overridable hooks — setup (guards, counters) and
finalization respectively:

```ruby
def embark
  super                       # always first line
  ensure_subscribed!
  emit("episode_import.started", level: :info, episode_id: episode.id)
end

def arrive
  emit("episode_import.succeeded", level: :info, note_count: @show_notes.length)
  super                       # always last line (before any early return's fallthrough)
end
```

**Every override calls `super`** — first line for `embark`, last for `arrive`. The
base hooks are no-ops today; the convention future-proofs base-hook additions, and
a host can enforce it with a cop.

`embark` runs once per run, unless the run is restored at `:embark` itself; a run
restored at a later stage re-enters at its cursor and never passes it again. A guard
that must hold on every resume overrides `journey_around_stage(name)`, which fires
before every stage body, and calls `super` with the block, without which the stage
does not run. The override is part of the stage crossing: `Attempt#run` calls it inside
its `catch(:journey_outcome)`, so a raise from it is classified as a raise from the
stage would be, and a `fail!` thrown from it before `super` is that stage's outcome,
with the body never run. A host's `SubscribedRun` does both. First it ends a run found on a row
naming a purged account: the run fails `:account_purged` at whatever stage it enters next,
`embark` and `arrive` included. Otherwise it rechecks the subscription behind
`journey_restored?`, once per restored instance, before the first stage the run
re-enters, or before the stage after `embark` when restored at `:embark`, whose own
body reads the subscription first. It does not see a lapse that lands after that read.

`embark` carried the name `depart` until 2026-09-08. The rename is recorded here
because a stage name is stored data, not only a method name: `log` and `cursor`
persist the symbol verbatim and `Position#restore` trusts what it reads, so a
durable run parked under the old name resumes into a stage the plan no longer has.
Renaming any stage is a data migration over every stored `log` and `cursor`
([chapter 14](14-snapshots-and-persistence.md)).

Reordering a stage is hazardous for the same reason, and quieter than a rename.
The cursor names a stage as a string and completing a stage advances the counter to
the successor in the *current* plan, so a run parked at a stage that has since moved
resumes at the new position and re-walks every stage that now follows it, paid calls
included. The reverse holds too: a stage added earlier under a new name never runs for
a run already parked past it. The safe pattern is to add a stage under a new name where
the work now belongs and leave the old name at its old position, re-asserting
everything the work covers for a run parked there (idempotently). Retire the old stage
only once no run can be parked at it.

`stage :finished` in user code raises `StageError` — a journey reaches `:finished`
only by exhausting the itinerary through `:arrive` (ending early is `stage :arrive`).

## Redirects and diversions

Inside a running stage, `stage :other` **provisionally** redirects the cursor; the
redirect commits only if the stage completes normally
([ADR-0002](../adr/0002-registers-itinerary-transactional-step.md)). This is the
divert-back idiom for re-deriving lost state:

```ruby
stage def fetch_audio
  @audio = audio_store.fetch(@enclosure_url)
  @audio_refetched = true                          # what a restore cannot carry
end

stage def transcribe
  return stage :fetch_audio if restored_without_audio?   # go re-derive, then come back through
  need(:@transcript) { transcript_for(@audio) }
end

def restored_without_audio? = journey_restored? && !@audio_refetched
```

Divert only on state a restore lost, and have the target mark what it
re-derives, so the divert cannot cycle: a plain ivar holds no snapshot and no
column, so it says "this process derived it" and is gone after every restore.
A divert keyed on the content itself loops whenever the re-derived content
reads the same as the lost content, as an empty answer from a paid call does.

A **diversion** is a jump-only stage: on no itinerary, reachable only via
`stage :name`, and falling through afterward to wherever the cursor last sat on the
itinerary — a one-shot excursion off the plan, not a rewrite of it:

```ruby
diversion def pause
  wait for: @schedule.interval(@attempts)
  stage :attempt
end
```

## Declaration order

One order in every journey, by the stepdown rule
([ADR-0007](../adr/0007-the-mediation-convention.md)): class-wide facts (AR setup,
`snapshot`, `snapshot_version`, `fail_on`), then **stages** (the table of contents),
then **needs**, then **enacts**, then **excursions**. `charter` goes wherever it
reads best — at the top, as the mode the declarations belong to, or last, as *that
was all of them*; it is consulted at drive time either way. A reader who knows where
to look in one journey knows where to look in all of them.

## When to reach for a journey

Use one when any of these hold: the work isn't safely retried as a single
transaction; intermediate state matters to the caller; a stage calls an external
service, spends quota, or waits; you want multiple named outputs. A pure query,
calculation, or single safe transaction stays a plain method — and a single
outbound effect belongs in a `enact` action, not a class invented to hold it. A
one-stage journey is a fine starting point for work that will grow steps; most
world-touching work does. The test is the shape of the work, not who runs it: an
evaluation or a backfill with no user in sight qualifies
([below](#nobody-has-to-be-watching-a-corpus-run)).

### Nobody has to be watching: a benchmark run

Nothing user-facing has to run a process for it to be a journey. An evaluation, a
backfill, or a measurement over a reference set is a multi-step, non-transactional
process that calls an external service and ends in a recorded outcome, and that is
the whole test. `Transcription::BenchmarkRun` is one: it asks the transcription API
about every sample episode of a reference set, scores the answers against the
reviewed transcripts, records a report and holds the report to its thresholds.

```ruby
class BenchmarkRun
  include Journeying

  snapshot :report              # declared, never persisted

  stage def check_runnable      # fail! when it should decline to start
  stage def transcribe_samples  # one transcription request per sample, through need
  stage def build_report
  stage def record_report       # skipped when a sample was lost
  stage def announce
  stage def hold_to_thresholds  # fail! when the report falls short
end
```

Each part of the design is a chapter's idea used as written:

- **World reads are needs.** The whole per-sample transcription (`need(:outcome)`),
  the sample-set digest, the reviewed-transcript
  count, the improvements against the last report and the threshold check
  (`failure_reasons`) each cross the seam ([chapter 4](04-needs.md)). The spec
  `provide`s `outcome`, which wraps the transcription requests, along with the digest, the
  reviewed-transcript count, the improvements and `failure_reasons`.
- **The one outbound effect is an enactment.** `enact def write_report!(report:, dir:)`
  writes the report; a spec reads it off the manifest with `have_enacted(:write_report)`
  and never touches the disk ([chapter 5](05-enactments.md)).
- **Every way of stopping is a declared ending.** The run refuses to start with
  `fail!` when the reference set has no transcript files, when a partial run was
  requested, or when too few transcripts are reviewed (that check runs before any paid
  request); it `fail!`s after transcribing when every sample errored, and again in the
  last stage naming the thresholds the report missed. A lost sample leaves the report
  unwritten, so a partial run never replaces the committed one, and the thresholds
  `fail!` names the lost sample. An error nobody declared an answer for is a snag
  ([chapter 3](03-outcomes.md)).
- **No persistence.** It includes `Journeying`, not `ActiveModelJourney`: it is
  built, traversed once, and read for `report`, `written_path` and its ending. No row
  backs it. It does declare `snapshot :report`, the member a resumable run would carry
  across a process boundary; with no store, nothing ever persists it
  ([chapter 14](14-snapshots-and-persistence.md)).

**Name it for the concept, not the mechanism.** A name like `EvalTask` says how the
process is invoked and hides what it is. `BenchmarkRun` names one execution of the
process, a run over a reference set, and naming that is what makes the stages visible. A
class ending in `Task`, `Service`, `Runner` or `Handler` that carries several steps and
calls an outside service is a smell that a journey, or a smaller object, is hiding
inside: ask what one execution of the process is, and name that (`BenchmarkRun`,
`EpisodeImport`).

Its spec is the in-memory style of [chapter 16](16-testing.md): `type: :journey`, a
`travelog :default` that provides every answer and traverses, a `trip :default` pinning
the log, and groups that each drive one outcome (declining a partial run, declining
unreviewed transcripts, every sample lost, a whole run, a run that lost a sample, a run
under its thresholds) and assert `be_failed`, `error` and `have_enacted`. The
no-transcript-files ending has no example. Strict diagnostics report a `provide` nothing
read as `provision_unread`, so the unreviewed-transcripts example, which stops before the
API is asked, provides the reviewed-transcript count and nothing more
([strict diagnostics](16-testing.md#strict-diagnostics)).

## How it's tested

The stage list is pinned by driving, and position asserted by name:

```ruby
RSpec.describe EpisodeImport, type: :journey do
  subject(:run) { described_class.new(url: "https://…") }

  it "walks fetch, transcribe, notes in order" do
    provide audio: fake_audio, transcript_acquisition: done_acquisition
    provide(:completion) { canned_completion }

    run.traverse!

    expect(run).to be_succeeded
    expect(run).to be_past_transcribe
  end
end
```

Never assert `log.include?("transcribe")` or step-count literals
(`5.times { … }`) — they hard-code the log's string shape and the itinerary's
length where `past_transcribe?` and `traverse(to:)` say the same thing robustly.
Chapter 16 covers the harness in full.

## Pitfalls

| You wrote | Instead |
|---|---|
| `class FooJourney` | `class Foo` — noun-ified process, no suffix ([ADR-0001](../adr/0001-a-process-is-a-journey.md)) |
| A public stage method | Stages under `private`; expose readers over accomplished state |
| A `*Task`, `*Service`, `*Runner` or `*Handler` class that runs several steps and calls an outside service | Name the process (`BenchmarkRun`) and declare its stages ([above](#nobody-has-to-be-watching-a-benchmark-run)) |
| One monolithic stage | Named `stage`s that read as a table of contents |
| Returning a result hash/struct from a stage | Store on the instance; expose `attr_reader`s |
| Business logic in the controller/job that drove the journey | Move it into stages |
| An `embark`/`arrive` override without `super` | Add it |
| Renaming a stage with runs in flight | It is a data migration; rewrite the stored `log` and `cursor` too ([chapter 14](14-snapshots-and-persistence.md)) |
| Needs declared above the stages | Stepdown order: stages, needs, enacts, excursions ([ADR-0007](../adr/0007-the-mediation-convention.md)) |
