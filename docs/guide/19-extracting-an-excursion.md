# 19. Extracting an excursion: a chapter leaves home

A long journey is allowed to be long ([ADR-0036](../adr/0036-a-long-journey-may-be-long.md)).
But sometimes one chapter of it has a life of its own. It takes something in, hands one
product back, and wants its own file, its own names and its own specs. This chapter is how
that chapter leaves home, as a child excursion its parent holds
([ADR-0045](../adr/0045-a-chapter-leaves-as-a-held-excursion.md)).

| Rung | What you do | The child has |
|---|---|---|
| 0. Pick a chapter | ask the seam finder | nothing yet |
| 1. Clear the blockers | refactor inside the one journey | nothing yet |
| 2. Move it | one PR: the child, the stage that drives it, the parent's specs | its own class, names and ledger, held in its parent's row |
| 3. Its own specs | move examples about its internals to its spec | specs that drive it alone |
| 4. Its own identity | *proposed* | a durable identity in a slot of its parent's row |
| 5. Its own table | *proposed* | its own haven |

Most chapters stop at rung 2 or 3. Rungs 4 and 5 are for a child whose effects can't be
made safe at its parent's boundaries, and no chapter has needed them yet; they're in the
[draft](../adr/DRAFT-excursion-extraction-path.md).

A journey you never extract from pays nothing for any of this.

## The example

`EpisodeImport` reads cover artwork in three stages: drive the summarizer pass, mark the
episodes whose artwork went unread, charge for the calls the pass made. Abbreviated:

```ruby
stage def fetch_artwork
  need(:@release_day) { preference_store.get(:release_day) }
  need(:@artwork_summary) { summary_pass }
  self.summary_failure_kind = @artwork_summary.last_summary_failure_kind
end

docket payload: -> { { episode_ids: deferred_episode_ids, deferred_at: time_artwork_deferred_at } }
stage enact def record_deferred_artwork!(episode_ids:, deferred_at:)
  RunEpisodeLedger.new(self).mark_deferred(episode_ids, at: deferred_at)
end

stage def charge_for_summary
  calls = @artwork_summary&.summary_call_count.to_i
  return unless calls.positive?

  charge_summary_quota(operation_type: :artwork_summary, count: calls, source: to_global_id)
end
```

`gather_notes` reads `@artwork_summary`'s notes later, and `record_run_episodes` reads its
deferred ids.

## Rung 0: is it a chapter?

A chapter is worth extracting when you can name what goes in and what comes out
([ADR-0026](../adr/0026-every-input-and-output-is-named.md)). Ask the
[seam finder](../seam-finder.md):

```
irb> puts Journeys::Journey::SeamFinder.seam(EpisodeImport, :fetch_artwork, :charge_for_summary)
EpisodeImport fetch_artwork..charge_for_summary
  inputs      @audio_refetched @drafting @heuristic_candidates @release_day @download source_episodes account_id
  product     @artwork_summary
  local       —
  reaches     charge_summary_quota excurse preference_store time_artwork_deferred_at
  blockers
    field write     summary_failure_kind
    self escape     RunEpisodeLedger.new
```

One product, and inputs the parent already has: it's a chapter. Without a window,
`SeamFinder.candidates(EpisodeImport)` lists every window of two to six stages with no
blocker and at most one product.

The finder reads the stages' source, and the class's own helpers they call. Its
blockers:

| Blocker | What it is | When it's fixed |
|---|---|---|
| diversion out | `stage :fetch_audio` from inside the window to a stage outside it | before the move: a child can't move its parent's cursor |
| shared write | an ivar the window assigns that the parent also assigns outside it | before the move: give each side its own |
| ending | `fail!` inside the window | before the move, or the driving stage interprets the child's ending ([ADR-0014](../adr/0014-a-childs-trouble-is-the-owners-to-interpret.md)) |
| field write | a durable field the window assigns | at the move: the driving stage writes it after the drive |
| self escape | `self` handed to a call the finder can't see into | at the move: the child takes the parent as an input |
| dynamic access | `send`, `instance_variable_get` and the like | read it yourself |

## Rung 1: clear the blockers

The artwork chapter has none that must go first. Its neighbour, the transcript chapter
(`transcribe..charge_transcription_quota`), does: three of its stages divert to
`:fetch_audio` when a resumed run has lost its audio. That divert has to become something
the parent decides before the chapter can leave. It's an ordinary refactoring, and it
ships on its own.

## Rung 2: move it

The stages move into a class of their own, nearly word for word:

```ruby
class EpisodeImport
  class ArtworkReading
    include Journeying

    snapshot artwork_summary: ArtworkSummary
    attr_reader :artwork_summary

    def rethread(run:, pass_input:)
      @run = run
      @pass_input = pass_input
      self
    end

    def deferred_episode_ids = @artwork_summary&.deferred_episode_ids.to_a

    private

    stage def fetch_artwork = need(:@artwork_summary) { summary_pass }

    docket payload: -> { { episode_ids: deferred_episode_ids, deferred_at: time_artwork_deferred_at } }
    stage enact def record_deferred_artwork!(episode_ids:, deferred_at:)
      RunEpisodeLedger.new(@run).mark_deferred(episode_ids, at: deferred_at)
    end

    stage def charge_for_summary
      calls = @artwork_summary&.summary_call_count.to_i
      return unless calls.positive?

      charge_summary_quota(operation_type: :artwork_summary, count: calls, source: @run.to_global_id)
    end
    # … summary_pass, the need, the companion and the charge enactment
  end
end
```

The parent keeps one stage in their place, and holds the child:

```ruby
snapshot artwork_reading: ArtworkReading

stage def read_artwork
  need(:@release_day) { preference_store.get(:release_day) }
  reading = @artwork_reading ||= ArtworkReading.new
  unless reading.journey_finished?
    excurse(reading.rethread(run: self, pass_input: summary_pass_input), on_error: :propagate)
  end
  self.summary_failure_kind = reading.artwork_summary.last_summary_failure_kind
end

def artwork_summary = @artwork_reading&.artwork_summary
```

That's the held child:

- **Assigned before it's driven.** A snag leaves the same child in `@artwork_reading`; the
  retry redrives it, and the parent's next boundary writes it, ledger and all.
- **`rethread` on every drive.** The pass's input carries cover artwork, and the run
  itself is an input, so neither is a member. The parent hands them back each time; a
  restored child gets them back the same way.
- **Not driven once it arrived.** Stepping a finished journey is refused.
- **`on_error: :propagate`.** The child's trouble is `read_artwork`'s own: a subscription
  refusal reaches the parent's `fail_on`, a snag snags the run.
- **Blockers carried across.** `summary_failure_kind` is written by the parent after the
  drive; `RunEpisodeLedger` and the charge's source take the run the child was handed.

### What the move changes

- **Names.** The parent's itinerary has `read_artwork` where the three stages were. The
  child's stages are its own: `ArtworkReading#past?(:record_deferred_artwork)`.
- **Ledger.** The child's handovers are in the child's ledger, riding its snapshot.
- **Record.** The child is one by-value member, `artwork_reading`, holding its cursor, log,
  ledger and the pass. A migration adds its column and drops the pass's.
- **Parent code that names a stage.** `RunStanding::PHASE_BY_STAGE` maps a stored stage
  to a phase, and reads a stage it doesn't know as `underway`. Search for the moved
  names; a spec that every stage of the itinerary has a phase keeps the table honest
  from then on.
- **Stored runs.** A run parked anywhere from `fetch_artwork` through
  `record_run_episodes`, the last stage reading the chapter's product, would restore
  without it. Deploy when none is in flight there:

  ```ruby
  EpisodeImport::Record.where(ended_at: nil)
    .where(stage: %w[fetch_artwork record_deferred_artwork charge_for_summary gather_notes
                     resolve_release_days tweak_notes open_reconciliation record_run_episodes]).count
  ```

### The parent's specs

Every spec line naming a moved stage fails, with `:charge_for_summary is not a stage of
EpisodeImport`. That's the list of what to change:

| The spec | Becomes |
|---|---|
| `retrace(to: :charge_for_summary)`, `walk(:fetch_artwork)`, `be_at(:record_deferred_artwork)` | the driving stage: `retrace(to: :read_artwork)` |
| a run that has to stop *inside* the chapter | stop it with a snag at one of the child's effects: `fail_at(:charge_summary_quota, with: Timeout::Error, once: true)`, then `continue(expect: :snagged?)` |
| a stand-in pass that answered only the first stage | it answers the child's later stages too: the driving stage runs the whole child |
| a stored pass written into its old column | nested in the child's snapshot, under `members.artwork_summary` |

What doesn't change: `have_enacted(:charge_summary_quota)`, `provide(:artwork_summary)`,
`passthrough enact: :record_deferred_artwork` and `fail_at(:record_deferred_artwork, …)`.
The bench names a crossing by its bare name, and the parent's provisioner and enactor
are threaded into the child, so assertions on the chapter's effects keep working from the
parent.

### The rule that comes with it

**A held child is written and checked only at its parent's boundaries.**

- A process killed partway through the child resumes it from the parent's last write. An
  effect that landed since may be handed over again, and the child's ledger won't remember
  it.
- The parent's version, a purge relabeling its row, and its subscription check are checked
  when a run enters `read_artwork`, not between the child's stages.

So check each effect the child hands over:

- `charge_summary_quota` is replayed by its source and reason where it lands: safe.
- `record_deferred_artwork` marks only rows not yet marked, and `RunEpisodeLedger` claims
  the run itself (`StandingWrites.held_by(run)`) before writing: safe.

An effect that's neither idempotent where it lands nor claimable against the parent
needs a child that writes at its own boundaries: rung 4.

**Stopping here is normal.** The child has its own file, names and ledger; it keeps its
state in its parent's row, as `ArtworkSummary` and `FeedReconciliation::ResultApplication`
do.

## Rung 3: its own specs

Write the child's spec the way you'd write any journey's ([chapter 16](16-testing.md)),
building it the way its parent does:

```ruby
RSpec.describe EpisodeImport::ArtworkReading, type: :journey do
  subject { described_class.new.rethread(run:, pass_input:) }

  it "charges for the calls the pass made, naming the run it read for" do
    provide artwork_summary: pass(summary_call_count: 2)
    reading = walk(:charge_for_summary)

    expect(reading).to have_enacted(:charge_summary_quota).once
      .including(operation_type: :artwork_summary, count: 2, source: run_reference)
  end
end
```

Then move the parent's examples about the chapter's internals here, as you touch them.
What stays in the parent's spec meets the child at `read_artwork`. Nothing counts what's
left; it's a judgement, not a migration.

## Rungs 4 and 5 (proposed)

A child whose effects can't be made safe at its parent's boundaries gets a durable
identity: its parent's identity plus its address, lodged in a slot of its parent's row
under a version of its own (rung 4), and later moved to a table of its own (rung 5). The
[draft](../adr/DRAFT-excursion-extraction-path.md) has the design. It also proposes
`excursion :artwork_reading, ArtworkReading, held: true`, which would write the hold for you.

## How each rung is tested

| Rung | The parent's spec | The child's spec | Stored runs |
|---|---|---|---|
| 0 | unchanged | none | unchanged |
| 1 | whatever the refactoring needs | none | unchanged |
| 2 | moved stages renamed to the driving stage; stops inside the chapter become snags at the child's effects | optional | drained before the deploy; the migration moves the column |
| 3 | examples about the chapter's internals move out | drives the child alone | unchanged |

## Pitfalls

| You wrote | Instead |
|---|---|
| `excurse(ArtworkReading.new(…))` inside the stage | Assign the member first (`@artwork_reading ||= ArtworkReading.new`), then drive it. A child built inside the call is lost when it snags, and the retry pays again |
| The pass input as a snapshot member of the child | Hand it in through `rethread` on every drive. A member persists, and it carries cover artwork |
| Driving a child that already arrived | Check `journey_finished?` first; stepping a finished journey is refused |
| An effect in the child that isn't safe to repeat, and doesn't claim the parent | Make it idempotent where it lands, claim the parent with `StandingWrites`, or wait for rung 4 |
| A lookup table keyed by stage name, left as it was | Rename the moved stages there too, and tie the table to the itinerary with a spec |
| The move deployed with runs parked in or after the chapter | Count them first; deploy when none is in flight from the chapter through the last stage that reads its product |
