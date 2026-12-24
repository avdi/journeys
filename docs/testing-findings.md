# Where Journey testing falls short

A log of the cases where a spec of a host's journey could not be written
straightforwardly through the Journey testing surface (travelogs, `retrace`,
`continue`, `traverse!`, `provide`, `have_enacted`, `have_needed`, `find`), and
what would fix each.

Each entry: the spec, what the test needed, why the surface could not give it,
and the proposed fix, classed as a journey design fault, a missing affordance,
or the spec's approach.

A spec that reaches into a journey rather than driving it (`send`,
`instance_variable_get`, `instance_eval`, `allow_any_instance_of`, a helper that
rewrites a run's row or ledger by hand) is the symptom this log exists to explain.
Each entry below is a reach-in the surface cannot yet replace.

## What the surface covers

How a spec of `EpisodeImport` writes the cases the surface does cover:

- A resume is `find` followed by `traverse!`. `find` rebuilds the run from its
  columns and snapshot, so the members that do not persist are gone.
- An in-process retry is a second `traverse!` of the same in-memory journey.
  It keeps every member the first attempt held, so it does not stand in for a
  resume.
- "Read what the stage computed" is an assertion on a stored field
  (`chapters_found`, `episodes_fetched`), a fake's `last_request`, or a spy on
  the collaborator.
- "Restore with a member removed" is a snapshot travelog.
- A transient fault at a need or an enactment, the summarizer's paid call or
  the cover art it defers, is `fail_at` in the journey group.
- A stage that snags after its effect landed and before its ledger recorded
  it is `fail_at(:effect, once: true, after_effect: true)`, then `reload`
  and `continue`. A change made to the world while the run is parked goes in
  a `meanwhile` before the `reload`.
- A resume where a collaborator misbehaves, the summarizer snagging or the
  audio store failing or no longer holding an episode, scripts the fake
  (`failing`, `answering`) on the leg it misbehaves in, and resumes with
  `reload`.
- A run re-entering a stage whose ledger already holds the stage's effect, a
  charge it handed over or notes it published, is
  `fail_at(:stage, after: :body, once: true)`, then `reload` and `continue`.
  The scout's journal records no elision, so an example that claims the
  retry elided a charge listens for it with `elisions_heard_by`.
- An account purge reaching a run in flight is `relabel_purged` in a
  `meanwhile`, then `reload`; the journey group asserts the stage it ends at
  hands nothing over.
- A reconciliation child the run drives is a `Fakes::FeedReconciliation`
  ([guide](guide/16-testing.md#a-child-a-parent-drives-fakesfeedreconciliation)).
- A resume across a process boundary is `reload` and `traverse!`, with the
  seams the claim reads passed through; a canned child's snapshot round-trips
  through `retrace(..., reloaded: true)`.

## 1. Child journeys provided as verifying doubles

Specs: the `provide(:interpretation)` default and `canned_interpretation`
(`instance_double(ChapterInterpretation)`), the `provide(:cover_art_review)`
default, and the `instance_double(CoverArtReview)` doubles in "importing
cover art" and "gathering show notes".

These stand in for a collaborator at the need level, which is what `provide`
is for. Each one stubs `to_journey_snapshot: nil`, though, because the parent
snapshots the member at every boundary. That is the framework's protocol
leaking into the spec.

The same kind of double, with no snapshot stub because nothing snapshots it
there, stands in for a child journey's readers where the child is read, never
driven, as with `FeedFetch` in a settlement spec.

Proposed fix (missing affordance, deferred): if the stub spreads to the other
clusters, a bench `child_double(klass, **readers)` that answers the snapshot
protocol would keep it out of the specs.

## 2. A run moved while the sweep loads it

Spec: `archive_sweep_spec.rb`, "leaves a run touched while it loaded to the
next sweep". It wraps `EpisodeImport.find` so the run's row is touched, which
moves its `updated_at` and `lock_version`, before the original `find` loads
it for the sweep.

Needed: another writer moving the row between the sweep reading the stale ids
and loading the run. Why not: both happen inside one stage, against the run
class's own `find`, so there is no stage boundary for `meanwhile` and no fake
to script.

Classification: the spec's approach. The wrap sits on the read the race is
about, which is the narrowest place to put it.

## 3. A snag between the paid call and the end of the stage

Specs: "pays again when reading the paid answer snags" and "records both calls
when reading the paid answer snags" for `EpisodeImport#summarize`. Each wraps
`AnswerReading.read` so its first call raises a connection error.

A run snapshots no completion, so a restored run never holds one
([ADR-0008](adr/0008-snapshots.md)): the answer's text is read inside the stage
that paid for it, and only what was read from it persists. A retry restores the
run from its row in a new process, which holds no completion, so the retry pays
for a fresh call, and the call ledger records each one.

Needed: a snag after the paid call and before the stage commits, so the
examples can show the retry paying for a second call, and the ledger keeping
a row for each. Why not: no crossing sits in that window. The stage's needs
(`:prompt_messages`, `:completion`) are asked before the call returns,
`AnswerReading` is not a need, and the stage hands over nothing after the
call.

No production path makes this snag today. `AnswerReading` does no I/O and
raises only `TruncatedAnswer` and `UnreadableAnswer`, which the run declares
terminal with `fail_on`. The stories pin a second paid call if a retryable
fault ever lands in that window, so they stay at their stubs.

A fault at the stage's exit, `fail_at(:summarize, after: :body)`, does not
strike this window. It lands once the body has returned, with the read answer
already in a snapshot member the snag's save writes, so the retry returns early
and pays nothing: the opposite story. No verb faults a stage between two lines
of its body. Classification: the spec's approach; no fix is named.

## 4. A ledger holding a handover of a note the run does not hold

Spec: `episode_import_spec.rb`, "a run whose ledger holds a handover of a note
not in hand leaves every kind nil", in "publishing notes". Its helper
`add_stray_publish_entry` writes the run's ledger with `update_all(enacted:)`,
adding a `publish_show_note` entry for a note id the run does not hold.

At stake: the run's per-kind handover counts. `HandoverTally` keeps all three
nil rather than kinds that miss the total, and this story pins that the run
hands the tally its ledger's count beside the notes in hand.

Needed: a found run whose ledger counts a handover that none of its notes in
hand matches.

Why not: the notes in hand are a snapshot member written beside the ledger at
every boundary and every snag, and a note's id is fixed when the note is built.
A snag at the publishing stage's exit leaves the two agreeing. A `meanwhile`
can change the note repository or the audio store, but the stage reads neither
back to decide what it holds. No sequence of verbs writes the row.

Classification: the spec's approach. The row is one only a hand edit or an
earlier release could write, and the claim is the run's defence against it.
A verb that writes ledger entries would let any spec forge the state a
reach-in lint exists to catch, so the helper stays and a lint counts it.
