# ADR-0003 — Terminality is declared, never inferred — from either side

**Status:** accepted

## Context

Frameworks habitually infer failure from exceptions, which makes an outage and an
answer indistinguishable: an expired OAuth token (retry fixes it) and a lapsed
subscription (no retry ever will) both surface as a raise. Inferring terminality either
kills retryable runs or — worse — retries forever against a run that can never move,
holding episode-derived columns the whole time. Separately, real systems need to end
runs *from outside*: purges, cancellations, retention sweeps, and stranded jobs all had
to improvise (`update_all(failed: true)` hand-rolled in a privacy sweeper) because
the framework named no verb for it.

## Decision

A stage signals its outcome by how it returns, and only business logic may declare an
outcome terminal:

- **Normal return** → the stage commits.
- **`error!(value)`**, or a raised `StandardError` (sugar for the same thing) → the
  journey **snags**: cursor holds, `error` set, retryable. `error?` true,
  `failed?` false.
- **`fail!(reason)`** → terminal, business-declared failure, spoken from *inside* a
  running stage. The framework never infers failure from an exception.

  > **Amended 2026-10-21:** `fail!` is spoken from inside a running stage or from the
  > stage-entry seam, `journey_around_stage`. `Attempt#run` calls the seam inside
  > `catch(:journey_outcome)`, so the throw becomes that stage's outcome, and the body
  > never runs. `CancellationCascade#stand_down_if_granted_again` and `SubscribedRun`'s stop
  > for a purged identity end runs this way. An enactment's action never ends its own run:
  > neither `fail!` nor `abandon!` on itself belongs in one. See
  > [ADR-0041](0041-enactments-are-one-way.md).
- **`abandon!(reason)`** → terminal, declared from *outside* a parked run: the world
  lapsed the run's plan (a purge, a cancellation, a retention sweep, a stranded
  job). Same register footprint as `fail!` — no new state, no new predicate — but a
  register write plus a boundary save rather than a throw, so it works on a run
  nobody is stepping. Cursor and log stay put (how far it got stays diagnosable);
  snapshot columns clear, because resumability is over. It guards disposability
  first, so a settled outcome is never rewritten. (`cancel!` was rejected: it
  collides with domain cancellation and implies the traveler's own polite choice.)
- **`fail_on Matcher, reason:`** declares, once per class, which *raised* errors are
  answers rather than outages, and what the run ends *as*. Matchers are anything
  answering `===` — the semantics are Ruby's own exception matching — and
  declarations accumulate and inherit. It reaches raises the stage never sees (an
  adapter, a gate, a library) and survives an excursion boundary: a child that
  *snagged* still snags the parent (parked is resumable), while a child that *failed*
  fails it, carrying the reason the child decided.
  `fail_on StandardError` is inference wearing a declaration's coat and ends retry as
  a concept; declare the errors that are genuinely answers.

  The reason is required, and it is what makes the declaration a *translation* rather
  than a classification. Left to the raised object, what lands in the error register
  is whatever that object happened to be — a message its raise site can reword under
  a reader matching on it, and for a Proc or a Module matcher, a shape no raised
  object carries at all. Declared, the matcher's shape stops mattering. The framework
  asks only that a reason exist; which reasons are sayable is the application's, and
  in practice that is a published set of plain symbols (`:provider_refused`,
  `:subscription_lapsed`) that both `abandon!` and `fail_on` write into. A host that
  ends runs for reasons of its own publishes those the same way.

  The first test for declaring: can the condition change on its own? A lapsed
  subscription cannot. But retryability is not the only claim on the answer — a run that
  parks holds whatever its columns hold for as long as it parks, so an exhausted
  allowance is declared terminal on `EpisodeImport`, whose columns are episode-derived
  ([ADR-0008](0008-snapshots.md)), and left retryable on
  `TitleSuggestionJourney`, whose are not. What a parked run *costs* can
  outrank whether it could eventually move.
- **`StageError`** (in the `ScriptError` family) means the machinery was misused; it
  is never caught by the failure-handling path and never parks the cursor.

Predicates read the registers: `succeeded?` = finished with no error; `snagged?` =
`error?` && !`failed?`; `halted?` = nothing left to step right now; `over?` =
`finished?` || `failed?` — the disposability guard's question. `error` may hold an
Exception or any interpretable error-ish value; `traverse!` raises it (wrapping
non-exceptions in `JourneyError`).

**A raised message names its trouble; it never quotes it.** An exception message is
the one string that reaches an error tracker verbatim, and a tracker has no purge
reach. So `JourneyError` and `ChildFailed` render their value through
`Journeys.trouble_reference`: a reason `Journeys.nameable_reason?` vouches for names
itself (the host application answers with its registered reasons, since a Symbol can be built
at runtime from anything), and anything else names only its type — a provider's refusal can quote the prompt it refused. The
prose still reaches the store's `error_message` column, which is the user's own row
and which both the purge and the retention sweep empty.

**An ending has a family, and the family belongs to its reason.** What a caller
does about a failed run differs by kind: a *defect* wants a fix, a *transient*
failure may want a retry (and once retries run out, an ending that says so), a
*client* error wants the caller to change what it asked for, and a *cancelled*
run failed without fault — the plan was withdrawn and nobody is told. A
journey answers `failure_family` for one that failed (this journey's ending; a
caller of a relay chain asks `journey_last_leg`), and a `JourneyError` raised for a
failed run answers `family`, so a caller switches on the family instead of
matching reason symbols. A `family` means something only for a run that failed:
a snag that carries a Symbol has not ended. The family is looked up from the reason through
`Journeys.reason_family_check=`, the twin of `nameable_reason_check=`: the
framework knows the four families and none of the reasons, and an ending
nobody registered — an exception register, or a Symbol the application does not
vouch for — is a defect. It is not a property of an exception class, because
the same exception is terminal in one journey and a retryable snag in another,
and only the journey that declares the ending knows which; terminality is
declared, and so is family.

A queue worker's question is whether a retry could do anything, which is a
different one. A job completes only when its run failed on a registered reason:
the run is at rest — a retry finds it `over?` — and the family decides only how
the ending is reported, a defect going to the error reporter because the failure
set no longer carries it. Every other error-carrying ending raises: a snag, so
that retries fire, and a failure whose evidence is an exception or a Symbol
nobody registered.

A snag nothing will ever retry is an abandonment in fact: `ArchiveSweep` is
scheduled abandonment over runs untouched past the resumability window, not a new
mechanism. The sweep retries, before it abandons, the runs whose claim is paid:
a cancellation cascade, and an `EpisodeImport` past its episode-import charge
(`journey_retried_by_sweep?`). The resumability window, not a retry budget,
releases that claim: it is read off when the run opened, so a resume that touches
the row never lengthens it, and the first sweep past it abandons the run.

**One window covers every run class the sweep ends, deliberately.** They are all moved by the
same schedule — `JourneyJob`, whose `retry_on` policies are declared on the job
rather than per journey — and none of them parks on a `wait`, so they share one
retry horizon whatever else differs between them. The window is a backstop
against runs nothing will ever step, not a scheduler expressing each class's
patience. A class that genuinely needed to sit longer would need its own
schedule before it needed its own window.

Being swept is terminal. A swept run is `over?`, so the disposability guard
refuses to step it and an operator cannot re-drive it by hand — the same
sentence above, read forwards.

## Consequences

- Retry loops cannot spin on permanently-dead runs, and transient outages cannot kill
  runs that a retry would have saved.
- "Which side may end a run" is answered by the class, not by whoever wrote a given
  `raise` or `rescue` site. Rescuing an error just to `fail!` on it is a smell —
  that's a `fail_on` declaration.
- Hand-rolled `update_all(failed: true)` bypasses the boundary save, the listener
  notification, and the column clearing; `abandon!` is the verb.
- Waiting is *not* an error and gets its own outcome — [ADR-0020](0020-waits.md).
- A class answering `journey_retried_by_sweep?` (`CancellationCascade`) is a removal
  owed, not a straggler. Its runs are on no list the sweep abandons: once
  `JourneyJob::RETRY_HORIZON` has passed with nothing moving one, the sweep launches it
  again, never abandons it, and reports a faulty one each pass, leaving it for repair.
  `JourneyJob` and `PersistedRun#launch` leave such a run pending where they would end
  any other for want of a retry.
