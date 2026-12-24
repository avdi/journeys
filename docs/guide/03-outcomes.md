# 3. Outcomes: snags, failures, `fail_on`, `abandon!`

Four things can become of a stage — it completes, it snags, someone declares the
run lost, or it waits ([chapter 13](13-waiting.md)) — and the framework never
guesses which. Terminality is declared, from inside or outside, never inferred
([ADR-0003](../adr/0003-terminality-is-declared.md)).

## Inside a running stage

```ruby
stage def fetch_audio
  audio = audio_store.fetch(@enclosure_url)    # raises on outage → snag, retryable
  error!(:nothing_fetched) if audio.empty?     # explicit snag, non-exception value
  @audio = audio
end

stage def check_subscription
  fail!(:subscription_lapsed) unless subscription.current?   # terminal: retrying is meaningless
end
```

- **Normal return** → the stage commits: appended to the log, `error` clears,
  cursor advances.
- **`error!(value)`** or a raised `StandardError` (sugar for the same thing) → a
  **snag**: cursor holds on the snagged stage, `error` set, retryable by
  stepping again. The transient default.
- **`fail!(reason)`** → terminal, business-declared. `failed?` and `over?` become
  true. A bare `fail!` fails with `true`, and `false` is a reason like any other;
  `fail!(nil)` raises `StageError`, since an empty `error` would read as no failure.
- `error` may hold an Exception or any interpretable value; it clears when the
  parked stage later succeeds, so it always reflects *current* state.

## `fail_on` — terminality declared once per class

A raised error snags, which is right for an outage and wrong for an answer:

```ruby
class EpisodeImport
  include Podhost::ActiveModelJourney

  # A lapsed subscription does not renew by being retried.
  fail_on Podhost::SubscriptionRequired, reason: :subscription_lapsed
end
```

Matchers are anything answering `===` — a class, a module, a lambda
(`fail_on ->(err) { err.message.include?("permanent") }, reason: :permanent`), or a
block (`fail_on(reason: :unretryable) {|err| !err.retryable? }`, which is the same
thing, since `Proc#===` calls the proc); declarations accumulate and inherit.

One matcher answers to one reason. Declaring a class or module that an earlier
declaration already covers (a subclass of it, or a class that includes it) under a
different reason raises at the declaration, because the earlier one is asked first
and the later could never be reached. Only matchers that use Ruby's plain `===` are
compared; a module or class defining its own `===` is accepted, since what it
matches cannot be read off its ancestry. The other order is fine: a narrower matcher
declared first wins for its own errors and a broader one catches the rest. Nesting
under the same reason is fine too.

Three things follow from "an earlier declaration":

- The including module's own declarations count. A journey redeclaring
  `TranscriberNotConfigured` under another reason raises, because `Podhost::Journeying`
  declared `TranscriberNotConfigured` when it was included. A broader class such as
  `StandardError` is accepted, and never fires for an error the module's matcher
  answers to.
- Declarations inherit, so a subclass narrowing a parent's matcher under another
  reason raises too. A class cannot give an inherited matcher a second reason.
- A lambda or block cannot be compared, so it is always accepted, but accepted is
  not reachable: a lambda declared behind a covering module is asked after it, and
  is dead for every error the module matches.

The `reason:` is required, and it is what the run ends as — the value that lands in
the error register and in `abandonment_reason`, where a host matches it. Use a plain
symbol (`:subscription_lapsed`, `:provider_refused`), for this verb and for `abandon!`
alike, and keep a host's list of reasons in one place.

Two things declaring buys over remembering terminality at every raise site:
it **reaches raises you don't own** (an adapter or library raising inside your
stage), and it **survives an excursion boundary** (a child that `fail!`s reaches
you as terminal instead of downgrading into an endlessly retried snag — a child
that merely snagged still snags you, correctly, since that child is parked and
resumable).

The first test for declaring: **can the condition change on its own?** A
lapsed subscription cannot — declare it. But ask a second question too: **what does a
parked run hold while it waits?** An exhausted transcription quota replenishes, so
`TitleSuggestionJourney` leaves it retryable — while `EpisodeImport` declares it
terminal, because a run parked on quota holds transcript columns for the length of the
wait. `fail_on StandardError` is inference wearing a declaration's
coat and ends retry as a concept.

## `abandon!` — ending a run

Account purges, cancellations, archive sweeps, and stranded jobs need to end a run nobody is
stepping:

```ruby
InFlightRuns.for(account_id:).each {|run| run.abandon!(:account_purged) }
```

`abandon!(reason)` writes the registers and saves rather than throwing an outcome:
`failed?` and `over?` become true (so the disposability guard and `JourneyJob`'s
`over?` check treat the run as done), cursor and log stay put (how far it got stays
on the record), and snapshot columns clear (resumability is over). Nobody claims the
business failed — that is `fail!`'s word. Hand-rolling the effect with
`update_all(failed: true)` bypasses the boundary save, the listener notification,
and the column clearing.

`ArchiveSweep` is scheduled abandonment: every run untouched past
`Podhost.resumability_window` (an upper bound on the retry schedule) is
abandoned, so a snag nobody will retry stops holding its columns. A run whose
class answers `journey_retried_by_sweep?` is the exception: it is a removal owed,
so the sweep launches it again and never abandons it.

## Calling `abandon!` from inside the stage it ends

The same verb works from *inside* a running stage, not only from outside one: the
registers write and the boundary save happens immediately, before the stage body
returns. Once `abandon!` returns, the run is over — whatever the stage does for the
rest of its body, including returning normally, cannot commit, advance the cursor,
or revive it.

## Misuse is its own family

`Journey::StageError` (in the `ScriptError` family) means the machinery was used
wrong — `stage :finished`, an unmet need, an undeclared handover, a broken listener,
a refused store write. It is never caught by the failure path, never parks the
cursor, and never converts into a business outcome. If you find yourself rescuing
one in a stage, the bug is upstream of the rescue.

## How it's tested

Each path is a straight-line spec — no mocks, and the "world recovers" move is just
providing a different answer before stepping again:

```ruby
it "snags on an outage and retries the same stage" do
  provide(:transcript) { raise Transcriber::Error, "503" }
  run.traverse
  expect(run).to be_snagged.and be_at_transcribe

  provide(:transcript) { good_transcript }
  run.traverse!
  expect(run).to be_succeeded
end

it "fails terminally on a lapsed subscription, even from inside the child" do
  provide(:transcript_id) { raise Podhost::SubscriptionRequired }
  run.traverse
  expect(run).to be_failed
  expect { run.traverse }.to raise_error(Journeys::Journey::StageError)  # disposed of
end

it "abandonment ends a parked run without erasing where it got to" do
  run.traverse(through: :fetch_audio)
  run.abandon!(:account_purged)
  expect(run).to be_over
  expect(run).to be_past_fetch_audio    # the log holds
end
```

## Pitfalls

| You wrote | Instead |
|---|---|
| `rescue SomeError; fail!(e)` in a stage | `fail_on SomeError, reason:` at the class level — it also reaches raises inside excursed children |
| Inferring `failed?` from a rescued exception | Only `fail!`/`fail_on`/`abandon!` mark terminality |
| `fail_on StandardError` | Name the specific errors that are answers, not outages |
| `update_all(failed: true)` from a sweep or purge | `abandon!(reason)` |
| Retrying a `failed?` run | Meaningless — build a new journey (or let a guide re-create it, [chapter 8](08-guides.md)) |
| Rescuing `StageError` to keep going | It's a logic error; fix the misuse |
| `fail!` (or a helper that calls it) inside an `enact` action | An action never ends its own run. Check in the stage, or in `journey_around_stage` when the check holds for every stage: the stage-entry seam is part of the stage crossing, and it may |
