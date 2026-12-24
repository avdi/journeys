# 5. Enactments: every outbound effect declared, mediated, recorded

An **enactment** is the dual of a need: a one-way output — a write, a delete, a
send, a recorded charge. Declared, it becomes assertable (specs read a
manifest), interceptable (the bench's enactor records instead of running the action), observable
(listeners see it), and guardable under retry (the ledger remembers it)
([ADR-0006](../adr/0006-enactments.md)).

**The bright line:** anything the journey reads back, even only that the effect was
done → a `need`, or a `transact` when repeating the effect would do harm. Nothing comes
back — the call exists only for its effect — → `enact`. `enact` returns `nil` always,
and its action writes nothing the journey reads, so the line cannot blur
([ADR-0041](../adr/0041-enactments-are-one-way.md)).
`Journey/EnactmentAction` reports an action body that writes journey state, emits,
loops, rescues, ends its own run, or runs past one statement. What a helper the body
calls writes is the `effect_wrote_state` diagnostic's: under `:strict` and
`:development` it reports each member, field or ivar an action that really ran wrote,
a transact's included.

## Declaring effects

```ruby
# def-capture — canonical: the bang is in your face, the effect name derives from it
enact def store_canonical_note!(note:) = note_repository.store(note)

# block — for a closure or a one-liner that doesn't want a method
enact(:clear_preference_store) { preference_store.set(:release_day, nil) }

# bare name — backward-looking only: confirm_notes! already exists above,
# and its real job is carrying options
enact :confirm_notes
```

Each declaration generates the **mediated entry point** a stage calls —
`store_canonical_note(note:)`, the declared name itself. Call the generated
method, not `enact(:symbol, …)`: the symbol form throws away Ruby's typo guard —
`enact(:stroe_canonical_note, note:)` is working Ruby that invents a manifest entry —
and the generated method hands it back. Name effects as **verbs**, so a stage body
reads as the thing it does, and prefer **keyword payloads**: a manifest is read by name, and
`have_enacted(:x).with(notes: […])` says what `with([…])` does not.

## Firming up by degrees

```ruby
docket unique_by: ->(note:) { note.id }, given: { note: ShowNote }
enact def store_canonical_note!(note:) = note_repository.store(note)

docket guaranteed: true do
  enact def confirm_notes!(notes:) = note_repository.confirm(*notes)
  enact def dismiss_notes!(notes:) = note_repository.dismiss(*notes)
end

charter :enactments
```

| Declared | Checked |
|---|---|
| the declaration | name (typo → `NoMethodError`), plus arity and required keywords off the action's own signature — **at handover, even for a name a `PassthroughEnactor` intercepts rather than runs** |
| `given: { key: matcher }` (or `from:`) | each annotated keyword input via any `===`-responder, resolved through `Archetype.for` (so `[Klass]` is an array of Klass); a key naming no parameter raises at class load |
| `unique_by:` | one ledger entry per discriminator; a repeat handover is **elided** — skipped with `:effect_elided` firing in place of `:effect_enacted` |
| `charter :enactments` | the journey is held to its charter; undeclared → `UndeclaredEnactment` (inherited — a chartered family stays chartered) |
| `guaranteed: true` | reaching `:finished` without it → `UnfulfilledEnactment` (success path only) |

**`charter` is the keep-me-honest switch.** Until you write it, a declaration block
is documentation: accurate the day it was written, advisory afterwards. After it, the
block is the contract — a name that is not in it does not quietly become a new one.
It is what catches `enact(:stroe_canonical_note, note:)`, the typo above that is
working Ruby and invents a ledger entry; and `need(:transcripter)`, which resolves
through its own default block and never mentions that nobody provided it. Both are
mistakes that pass their specs and reach production as a silence.

**Bare `charter` is the usual spelling** — it holds the journey to every axis, so
you never have to name the ones you meant. `charter :enactments` narrows to this one,
which is what the fleet writes today: chartering needs as well requires a journey with
no inline `need` calls left, since an inline need is a key no macro declared
([chapter 4](04-needs.md)). An unknown axis raises rather than chartering nothing. It
goes wherever it reads best — the charter is consulted at drive time, not at the close
of the class body.

`charter` was `seal_enactments!` until 2026-09-08. The old name described a mechanism
the framework never had — chartering closes nothing, and a chartered family keeps
declaring, since every subclass adds to the charter it inherits. What it does is hold
a journey to what it declared: undeclared is refused at runtime.

`unique_by:` takes a callable over the payload, or subscript sugar (a Symbol keys
the keyword payload, an Integer the positional). Discriminators must be
String/Integer/Symbol — the ledger rides the snapshot into a JSON column, and
`unique_by: :note_id` keeps a `ShowNote` (and its excerpt) out of a store that
persists. Prefer a minimal, opaque identifier that could address the affected
world-side thing later: a note id or provider-assigned reference, not the
object itself and never body text, prompt content, a paraphrase, or another
user-readable value copied from a transcript. A scalar type is not a privacy
classification; an intentionally transcript-derived handle makes the register sensitive
derived data with the corresponding retention and purge obligations. A good
identifier makes the ledger useful for diagnosis and leaves a future reversal with
a viable handle, without claiming that every effect is reversible or that the
ledger alone contains everything an inverse would need
([0031-DRAFT](../adr/0031-DRAFT-a-reversal-is-a-journey-never-a-hook.md),
which is unresolved and non-normative).

**The discriminator is also the handover's instance.** Each handover is an
`Effect` ([ADR-0038](../adr/0038-instance-identity-and-freshness.md)): the name, and
for a `unique_by:` enactment the discriminator as the ledger keys it, so the journal
prints `store_canonical_note[4711]`. A Symbol reads as a String (`charge_quota[summary]`),
and a String spelling a positive integer the way `to_s` prints it as that Integer, so
`4711` and `"4711"` are one instance exactly as they are one ledger entry, while
`"0"` and `"007"` stay Strings. The instance is not held to the address grammar: `0`,
`""` or `"a b"` are discriminators the ledger takes, so an effect carries them too.
A name-only enactment, or a `unique_by:` one handed over with no payload, is a bare
`Effect`. Elision is unchanged. The enactor is called `call(name, args, kwargs,
action)`, or, if it answers `for_effect`, handed the whole Effect as
`for_effect(effect, args, kwargs, action)`; `NullEnactor` takes the name, the bench's
enactor the Effect. A `transact` is handed to `for_transact(effect, args, kwargs,
action)` when the enactor answers it, and the value it returns is the answer; any other
enactor delivers it as an enactment, and the action's value is the answer. An enactor
that wraps another forwards both. An enactment's name is lowercase snake_case, like an address's:
`enact` refuses any other where it is written, and handing over or asking `enacted?`
about an undeclared one raises `StageError`.

## Stages that are one handover

A stage whose whole body is one effect declares itself as one — mediating macro
innermost, payload derived from the journey (a stage takes no arguments):

```ruby
docket payload:   -> { { operation_type: :episode_import,
                         minutes:        @import_batch.remaining_episodes.sum(&:minutes),
                         source:         to_global_id } },
       unique_by: :operation_type
stage enact def charge_transcription_quota!(operation_type:, minutes:, source:)
  quota_policy.record_usage(operation_type:, minutes:, source:)
end
```

`stage enact def` declares a stage that is logically one enactment, and its body is an
action like any other, held to every rule below. Where a stage does more than hand
over, a `stage def` calling an `enact def` says more with the same number of names.

A class that exists to hold two effects for a stage, built and called from an action,
is the same mistake one level out: dissolve it into the journey as one-line handovers,
one per effect ([chapter 18](18-where-behaviour-goes.md#a-collaborator-that-only-sequences-effects)).

## An action is one-way

An enactment hands something to the world and returns `nil`; the ledger's record of it
is "we tried, and when". The action's body is the handover and nothing else. It:

- writes no journey state: no `@ivar`, no snapshot member, no persisted column on the run;
- emits no telemetry. An emit about the result goes in the stage, which reads the result
  as a need; an emit about the handover is a listener on `:effect_enacted`
  ([chapter 15](15-listeners-and-telemetry.md)), or nothing, where that event already
  says it;
- never loops over effects: that loop lives in the stage;
- has no `rescue`: trouble raises out of the handover, which leaves no ledger entry,
  for the stage to rescue or `fail_on` to classify;
- never ends its own run with `fail!` or `abandon!`. Only a stage decides how the run
  ends, and `fail!` may also come from its entry seam; abandoning another run, as
  below, is an ordinary handover;
- is one statement, ideally one call to one collaborator.

Each rule protects a path the bench and a retry take. An isolated scout never runs the
action, so whatever it would have written stays as `initialize` left it; a `unique_by:`
elision skips it, so a re-drive never writes it.

A check that should stop the stage goes in the stage or, when it holds for every stage,
in `journey_around_stage` ([chapter 1](01-journeys-and-stages.md)). The stage-entry
seam is part of the stage crossing, so it may `fail!`; `SubscribedRun` is the example,
and with it no handover of a purged run's stage starts at all.

### Taking a loop out of an action

A pass over stranded runs written as one `stage enact def` runs its loop, its per-run
decisions, its tally and its reports inside the action:

```ruby
docket payload: -> { { cutoff: cutoffs.archive } }
stage enact def abandon_stranded_runs!(cutoff:)
  references = InFlightRuns.untouched_since(cutoff).references
  @outcomes = Outcomes.tally(references.map {|reference| sweep(reference, cutoff) })
  report_summaries(@outcomes)
end
```

Isolated, that action never runs: the count answers zero, and the per-run decisions
and the reports are reached only by running the whole pass against a database. The
one-way shape puts the loop and every decision in the stage, and leaves each per-run
effect a one-line enactment, as in `ArchiveSweep`:

```ruby
stage def abandon_stranded_runs
  cutoff = cutoffs.archive
  references = need(:stranded_references) { InFlightRuns.untouched_since(cutoff).references }
  @outcomes = Outcomes.tally(references.map.with_index(1) {|reference, position|
    outcome_of(reference, position)
  })
  report_summaries(@outcomes)
end

def outcome_of(reference, position)
  abandon_loaded(need(:stranded_run, position) { reference.load })
rescue Journey::FaultyRecordError => fault
  end_faulted_by_column(FaultedRun.new(reference, fault), position)
end

def abandon_loaded(run)
  return :contended unless run

  abandon_run(run:)
  :abandoned
rescue Journey::StaleStoreError
  :contended
end

enact def abandon_run!(run:) = run.abandon!(:archive_window_elapsed)
```

The stage derives its cutoff and reads its scope, `:stranded_references`, as a need
whose default runs the query
([chapter 4](04-needs.md#what-is-never-a-need-or-a-companion)). Each run is asked for
by its position among the references, not its id: the references span three run
classes whose ids collide, and a host's store hands back ids the instance grammar may
refuse. `abandon_run` is a name-only enactment, so it elides no handover: every run
it is handed is abandoned, whatever its id, and an abandoned run leaves flight, so
nothing lists it twice.

The per-run answers come back as needs and as exceptions the stage rescues. A faulty
row is ended by a column write, `need(:rows_ended_by_column, position)`, which answers
how many rows it ended. Asking it again ends nothing: the write is scoped to runs
still in flight and untouched since the cutoff.

A spec provides the references, the runs and the column write's answer, and asserts
the tally and the reports without a database. `fail_at` scripts only a
`StandardError`, so a store error comes from a provided stand-in: a run whose
`abandon!` raises `StaleStoreError` under `passthrough :abandon_run`, or a reference
whose reader raises `FaultyRecordError` under `passthrough :stranded_run`.

The sweep's resume pass has the same shape, with one more kind of effect: one whose
answer is the outcome. Each pending cancellation cascade is claimed, a one-line
enactment that answers nothing and raises on a lost claim, then handed over, and the
handover's answer is the cascade's outcome, so it is an effectful need:

```ruby
def cascade_outcome_of(reference, position, untouched_since:)
  cascade = need(:pending_cascade, position) { reference.load } or return :contended

  claim_cascade(cascade:, untouched_since:)
  handover_outcome(cascade, position)
rescue Journey::StaleStoreError
  :contended
rescue *PASSED_OVER => trouble
  report_faulty_cascade(FaultedRun.new(reference, trouble), resting_at(cascade))
  :faulty
end

def handover_outcome(cascade, position)
  need(:cascade_handover, position) { cascade.hand_over_to_launch_strategy }
end

enact def claim_cascade!(cascade:, untouched_since:) = cascade.claim_for_resumption!(untouched_since:)
```

The handover is a need rather than a `transact` because it is asked once per cascade
per sweep: a stage driven again gathers again and reaches only cascades still
unclaimed, since a claim moves the row.

A stage's per-item rescue names the trouble one item can bring, and never the rest of
the `StageError` family. `PASSED_OVER` lists a store's refusal,
`Journey::ConfigurationError` and `Journey::Quarantinable`. An unmet need or
companion, an undeclared enactment, a bench's refusal or a `:strict` diagnostic is the
machinery saying the journey's own declarations are wrong, the same for every item,
and folded into a per-item outcome it would read as one item's fault while every spec
stayed green.

## A result the journey reads: `need` or `transact`

A value, a report, a count, or only "yes, it was done": if the journey reads it, the
call was not an enactment. It is one of two things.

- A **need** ([chapter 4](04-needs.md)), asked again each attempt, its answer never
  recorded by the framework. A need's default may act on the world to get its answer,
  as a paid transcription does, so long as asking again does no harm.
- A **`transact`**, answered once per address for the life of the run. The address is
  the docket's `unique_by:`, or the name alone without one. The first ask runs the
  effect, and what it answers is recorded with the handover as its **receipt**: the
  record of an attempt, what was handed over, when, and what the store reported. A
  retry or a resume returns the recorded receipt instead of repeating the effect. A
  need answers with the world's state, which can be asked again; a receipt is a fact
  about one call that the world cannot re-tell, which is why it is recorded. A
  receipt records an attempt, so it is small — ids, counts, outcomes — and `as:` (or
  `to:`) is required to say its type.

Reach for a `transact` when repeating the effect would do harm, such as launching a
child run twice; a need serves everything else. Anything heavier than "try, and on
these errors do that" per item is an excursion ([chapter 6](06-excursions.md)).

### Declaring and asking a `transact`

```ruby
docket unique_by: ->(chunk:) { chunk.first.id }, from: { chunk: Array }, to: Integer
transact def relaunch_chunk!(chunk:) = launcher.launch(chunk).id

stage def relaunch
  @run_ids = chunks.map { relaunch_chunk(chunk: _1) }
end
```

The forms are `enact`'s, bang and all: `transact def name!(…)`, the block form
`transact(:name, to: …) {|…| … }`, and a bare `transact :name, unique_by: …` that adds
options to an earlier declaration. The raw `name!` is the effect; the generated `name`
is what a stage calls, and it returns the receipt. `unique_by:`, `guaranteed:`,
`payload:` and the inputs' `given:` (or `from:`) mean what they mean on `enact`: a
malformed input is refused at the handover, before the address is taken or the
effect runs. This repository writes a transact's options `from:`/`to:` and an
enact's `given:`; each pair is one option, refused when written both ways, and a
refusal names the word you wrote. A transact is listed with the enactments,
so `charter :enactments`, `guaranteed:`, the sweep and `enacted?` all count it as a
handover.

- **`as:` (or `to:`) names the receipt, and is required.** A receipt records an
  attempt, so only three kinds are admitted, and any other type is refused where it
  is declared. The type resolves through `Archetype.for`, and these three are a policy
  over the resolved archetype:

  | `to:` | The receipt |
  |---|---|
  | `Integer` | an id or a count, within 64 bits |
  | `Symbol` | an outcome tag, lowercase snake_case of at most 32 characters (`:ended`, `:contended`) |
  | a `Data` class | an instance of exactly that class whose members are Integers, `true`, `false` or `nil` |

  `String`, `Hash`, `Array`, a `Struct` or an ActiveRecord class carries content
  rather than the record of an attempt, so none is a receipt type. A Symbol receipt
  comes from a closed set written in code, never from text turned into a Symbol. An
  `enact` has no receipt, so it refuses `as:` and `to:`.
- **The first ask at an address hands the effect over** and records its receipt
  with the handover's time. Every later ask at that address, on a retry or after a
  resume, returns the recorded receipt without reaching the enactor. A transact with no `unique_by:` is answered once
  per run by its name alone; one with `unique_by:` asked with no payload is refused.
- **A receipt its type does not admit** snags with `Journey::UnanswerableTransact`,
  naming its class, never its value. The effect already ran, so the handover is
  recorded with no receipt, the snag's boundary save keeps that, and every later ask,
  after a retry or a reload, snags the same way rather than handing it over again. So
  does a handover recorded before its name was a transact, and a recorded receipt that
  no longer reads back as its type. A `fail_on` may end the run on it instead. The
  error answers `transact` (the name) and `refusal` (`:answer_refused`,
  `:no_answer_recorded` or `:recorded_answer_unreadable`), so a run can report which
  without quoting its message.
- **Its guarantee is the stage boundary's.** The handover and its receipt reach the
  row at the stage boundary, so an effect that lands and then loses its process
  before that save is asked again when the run is reloaded. An effect that must never repeat also carries a key its
  collaborator recognizes, as `QuotaLedger`'s replay key does.
- **Only this run's receipts answer.** A successor does not replay its predecessor's
  receipts, as `unique_by:` elision does not, though `enacted?` walks the chain.
- **No event carries the receipt.** The first ask notifies `:effect_enacted`; a replay
  notifies `:transact_replayed` with the effect and its discriminator.
- **Review reads the address too.** A `unique_by:` discriminator is written into the
  record beside the receipt, so key it by an id or a digest, never by text, and read
  every `unique_by:` beside every `to:`.

One `transact` is one round trip, and its body follows the action rules above: a loop
inside one makes a batch one ledger entry.

A count of handovers is assigned in the stage from the ledger,
`self.notes_handed_over = enacted.entry_count(:store_imported_note)`, never `+=`
inside an action. `entry_count` counts a `unique_by:` effect's addresses; a name-only
effect is asked `enacted?`. A count of what the world answered is assigned from the
recorded receipts, `self.notes_refused_moved = transact_answers(:confirm_notes).sum(&:moved_count)`:
`transact_answers` is the one way to read receipts back. It decodes every receipt this
run recorded under the name, in no promised order, skips a handover recorded with no
receipt, and refuses a recorded receipt that no longer reads back as its type, as a
replay would.

## At-least-once, and the ledger

A stage that enacts and then snags enacts again when re-stepped, unless the
effect declares `unique_by:` (the snag writes the ledger, and the handover
elides an entry it already records) or the stage guards it with `enacted?`. A
stage that escapes without an outcome — the `StageError` family, a refused
boundary write, a dead process — leaves the row's ledger at the last boundary,
so even a `unique_by:` effect enacts again when the run is reloaded, and the
whole stage is replayed. `enact` is a seam, not an exactly-once guarantee. What
makes that checkable is the **`enacted` ledger**: the fourth register, effect names against handover times,
written when the enactor returns without raising, surviving arrival and the
process boundary:

```ruby
stage def send_publish_notice
  return if enacted?(:deliver_publish_notice)
  deliver_publish_notice(episode_id: episode.id)
end
```

`enacted?(:name)` (optionally with a payload for discriminated effects),
`enacted_at(:name)`, and the register itself are the public readers. For paid or
externally visible effects needing finer keys than a name, copy the `QuotaLedger`
pattern: a replay key backed by a partial unique index and `create_or_find_by!`. The
ledger holds names and times, never payloads; a `transact`'s small receipt is recorded
with its handover. Purging a run empties its ledger, receipts included. A
child's ledger is its own; across a succession the guard walks the predecessor link
([chapter 10](10-succession.md)).

The ledger names a handover: did this run hand this over, when, and under which
addresses. A transact's receipt is recorded beside that record and reports what the
store said at that call. A name, a scope or a metric that reads the ledger says what
was handed over ("sent", "handed to the store"), never what the world did with it
("delivered", "stored").

## How it's tested

Effects never execute in `type: :journey` groups; assertions read the manifest:

```ruby
it "confirms the cleared notes and dismisses the duplicates, once each" do
  provide note_repository: repository, summarizer: summarizer, verdict: reconciliation_verdict
  provide(:candidates) { [draft, duplicate] }

  run.traverse!

  expect(run).to have_enacted(:confirm_notes).with(notes: [draft])
  expect(run).to have_enacted(:dismiss_notes).with(notes: [duplicate])
  expect(run).not_to have_enacted(:soft_deletions)
end
```

The declaration's free half closes the harness's one blind spot: a payload missing a
required keyword raises at handover even though the action never ran, so a spec
cannot pass over a payload production would reject.

A transact is answered on the bench by `provide`, as a need is, and handed over for real
only when passed through or under an integrated scout; nothing else answers it. Its
handover is filed either way, so `have_enacted` reads it
([chapter 16](16-testing.md#answering-a-transact)).

**The migration hazard**, learned the hard way: once a call becomes an enact, the
bench's `PassthroughEnactor` intercepts it — so any downstream assertion that reads
state the action would have mutated silently measures stale state *without failing*.
Convert those assertions to `have_enacted` with the same pinned values; never loosen a
behavioral assertion. Behavior that only means something when the effect really
happens — transactional rollback, purge-cascade completeness, a notification genuinely
delivered — stays a `type: :model` spec driving the journey for real.

## Pitfalls

| You wrote | Instead |
|---|---|
| An outbound write/delete/delivery called directly in a stage | `enact def verb!(payload)` + the generated `verb` the stage calls |
| `enact(:symbol, …)` at a call site | The generated method under the declared name — take the typo guard back |
| Using an enact's return value | It's always `nil`; that call wanted to be a `need`, or a `transact` |
| `stage transact def` | A stage that calls the transact and reads its receipt |
| `transact …, to: String` | An Integer id, a Symbol tag, or a `Data` report of Integers and flags |
| `enact …, as: { note: ShowNote }` | `given: { note: ShowNote }` — `as:` and `to:` name a transact's receipt, which an enact has none of |
| `@x =` inside an action, to read the result later | A need for the result, or a `transact` if repeating the effect would do harm |
| `emit` inside an action | The stage emits what it read back; a listener on `:effect_enacted` reports the handover |
| A loop or a `rescue` inside an action | The loop and the rescue in the stage, around a one-line enactment |
| `@count += 1` beside a handover | `self.count = enacted.entry_count(:name)` in the stage |
| A ledger read named "delivered" or "stored" | Name the handover: "sent", "handed to the store" |
| A per-item guard by hand (`return if @stored.include?(id)`) | `unique_by:` — the same guarantee as a declaration, with an observable elision |
| Choosing a `unique_by:` discriminator when a stable world-side id naturally serves the same idempotency question | Prefer that minimal opaque id; never copy transcript prose |
| A once-per-run guard forgotten under retry | `return if enacted?(:name)` at the top of the stage |
| `enact stage def name!` | Mediating macro innermost: `stage enact def name!` — the outer macro rejects a queued docket rather than swallowing it |
| An implementation named without the bang | Bangless is mediated, bang is the action ([ADR-0007](../adr/0007-the-mediation-convention.md)) |
| Calling `name!` from a stage body | Off-manifest — call the mediated form |
| An action that calls `SomeHelper.new(…).call` holding several effects | One handover per effect, sequenced by the stage ([chapter 18](18-where-behaviour-goes.md)) |
