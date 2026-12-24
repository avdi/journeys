# ADR-0039 — If a gate must be applied consistently to every access to a resource, put the gate in front of the resource

**Status:** accepted; amended 2026-10 (subscription events carry a purpose; the check sits at the
resource because callers multiply)

## Context

Some rules must hold for every access to a resource, whoever makes it. An active subscription is
one: once it lapses, no new derived data (transcripts, show notes) may accumulate for the account.
The callers that write derived data multiply — journeys, controllers, sweeps, a host's own code —
and each sits above the provisioner, which exists so collaborators can be substituted
([ADR-0005](0005-needs-substitute-collaborators-never-authority.md)). A check repeated in each
caller holds only while every caller remembers it and nobody substitutes it.

> **Amended 2026-10-21:** the check sits at the resource because callers multiply and
> a collaborator held since before a cancellation goes stale; substitution is not the
> threat, since a seam is a substitution point for specs and configuration, not a
> trust boundary ([ADR-0005](0005-needs-substitute-collaborators-never-authority.md)).
> Every subscription-conditioned effect still keeps its `type: :model` spec driving the real
> check. See [ADR-0041](0041-enactments-are-one-way.md).

## Decision

**If a gate must be applied consistently to every access to a resource, put the gate in front of
the resource.**

- **The factory owns the subscription check.** `AccountServicesFactory` hands out every
  transcriber wrapped in `SubscriptionGatedTranscriber`, which reads the subscription at
  `transcribe`, the note repository wrapped in `SubscriptionGatedNoteRepository`, which reads it at
  `store`, `publish` and `mark_updated`, the preference store wrapped in
  `SubscriptionGatedPreferenceStore`, which reads it when `set` gives a plan-scoped preference a
  value, and the audio store wrapped in `SubscriptionGatedAudioStore`, which reads it at `fetch`
  and `prefetch`. The subscription is read when the collaborator is used, so one held in an ivar
  since before a cancellation still refuses.
- **A subscription authorizes accumulation; cancellation authorizes removal.** The repository
  wrapper refuses the verbs that add a note or advance one toward publication, and passes every
  read and every deletion, so the cancellation cascade, which runs after the CANCELLED row, empties
  the store. The preference store wrapper passes every read, every durable setting, and a clearing
  of a plan-scoped one (`nil`, `""`, or `false`), so the cancellation, a renewal's clean-up and the
  purge clear those keys after the subscription is gone.
- **In a journey, the subscription is a fact.** A journey reads `need(:subscription_live)`
  (`subscription_live?`, `ensure_subscribed!` in `Journeys::Journeying`), whose default reads the
  world directly through `Podhost.subscribed?(account_id:)`. It uses the fact for an early exit that
  spends nothing and for an honest reason in telemetry. A run that includes
  `SubscriptionRecheckedOnResume`, as `EpisodeImport` and `FeedReconciliation` do, reads it where it
  starts work: in `embark` when fresh or restored at `:embark`, and before the first later stage a
  run restored from its row enters. The duty of refusing stays with the factory's wrapper: a journey
  told the subscription is live is still refused there.

  > **Amended 2026-10-21:** the resume recheck lives in `SubscribedRun`, which `EpisodeImport` and
  > `FeedReconciliation` include, beside the stop for a run whose account a purge has taken. The
  > stop runs first, so a purged account is never asked for its subscription.

  `SubscriptionRenewal` reads no subscription: it clears plan-scoped preferences and ends the runs
  a lapsed plan left in flight every time it runs, and `SubscriptionManager#renew!`, which is not a
  journey, leaves an already-subscribed account alone.
  `CancellationCascade` does not read the fact: whether a removal still stands is a different
  question, so it asks the fresh need `:renewed_again`, whose default reads the subscription ledger
  for a renewal newer than its cancellation.
  The `Podhost/JourneyReadsSubscriptionAsFact` cop keeps the subscription manager out of
  journeys, and the bench registers no standing answer for `subscription_live`, so a spec states
  the subscription as a premise.
- **Every port verb is filed.** A verb added to the port is listed as gated or passed before it
  ships. The wrapper's spec fails on one that is not.
- **The check is about transcription for show notes.** Subscription events carry a purpose, and
  the wrappers read `show_notes` only; a listener survey's opt-in is a different purpose with its
  own action, so a `show_notes` reader never sees it.
- **A ledger is not a resource behind a check.** `quota_policy` is a balance a journey asks and
  charges, so it stays a companion
  ([ADR-0037](0037-needs-are-facts-companions-are-how-they-are-answered.md)).

## Consequences

- The handed-out repository is a wrapper, not the host's object. It answers the port's verbs and
  `account_id` and nothing else, so a host's own methods are not reached through it. A host asks
  `gating?`, and a host factory that overrides the plain `note_repository` drops the check; the
  shared `"a factory whose note repository is subscription-checked"` example holds a host to the
  bang form. The handed-out preference store is a wrapper in the same way, answering `get`, `set`
  and `account_id`, and `"a factory whose preference store is subscription-checked"` holds a host
  to `preference_store!`. A caller that checks the subscription itself keeps that check for the copy
  it shows, and rescues the wrapper's `SubscriptionRequired` for a cancellation landing after it.
  The handed-out audio store is a wrapper too, answering the port's verbs and `account_id`, so a
  host page showing its own library reads its own store, and `"an account-scoped audio store"`
  holds a host to `audio_store!`.
- The check reads the subscription and then writes. A cancellation committing between the two is
  not seen. With the cancellation cascade on, the cascade abandons the run and its purge removes
  what it wrote; with it off, a write in that window survives under the host's stated choice to
  keep data. A plan-scoped preference written in that window can land after the cancellation's own
  clearing, whichever the cascade setting; it stands until the next renewal's clean-up clears it,
  before that renewal is recorded, so it never carries into a new plan.
- A cancellation commits its CANCELLED row and its cascade's row together and returns. A store the
  cascade reaches being down parks it; `JourneyJob` and the archive sweep resume it until the
  abandonment and the purge have run. A renewal before then ends it at the next stage; one landing
  during a stage is seen at the stage after, by which time a purge may have run in part.
- `SubscriptionManager#renew!`'s already-subscribed check is not atomic: two truly concurrent first
  renewals both pass it, and the later renewal's clear can remove a preference written between
  them, and can end, as `subscription_lapsed`, a run launched under the earlier one.
- `ShowNoteSource.cite` reads the subscription itself. The table is the host's own and `cite` is
  its only adding verb, so the check sits on that verb, below every provisioner; `retype` and
  `absorb` move or relabel rows that exist and pass, as the repository's `dismiss` and
  `soft_delete` do. A run that snags between a note's `store` and its `cite` resumes with the
  `store` elided, so the cite's own check is the one that refuses it. A cancellation landing in
  that window leaves the note stored and uncited, and a host that keeps data keeps it that way.
- `ShowNoteFeedback.create!` has no wrapper in front of it. It records the listener's own rating,
  which holds ratings and identifiers only, and is taken after cancellation on a host that keeps
  data, since it rates a note the host kept; the next purge deletes it with the rest. The title
  suggestion a rating can lead to sends note content to the summarizer and is refused like any
  other transcription-API call. Moving the rating behind a wrapper follows this ADR.
- A merge onto a dismissed survivor can apply in half on a host that keeps data: its `dismiss`
  passes, and a cancellation landing before its `store` refuses the merged content, so the survivor
  stays dismissed with its old content and its duplicates are not retired. Nothing is lost: each
  note keeps its own content and citations. A draft left behind stays a draft: `publish` is refused
  while the subscription is lapsed, and after a renewal `StrandedDraftPublication` leaves what a
  run made under the earlier plan, so only a later reconciliation, settling the group again,
  decides it. A purge removes it with the rest.
- An early exit is still owed where the wrapper does not cover the effect: `FeedRebuild` flushes a
  feed through a deletion the wrapper passes.
- Raw audio is read through `SubscriptionGatedAudioStore`. `fetch` reads the subscription, and so
  does `prefetch`, because a store may start reading every file of a set as it is announced;
  `normalize_retrieval_id` and `durations_for` answer without audio and pass. The subscription is
  read once per episode fetched. `AudioRetrieval` raises the refusal through instead of counting it
  as a store that could not be read, so a run meeting it ends as a lapsed subscription and does not
  park for a retry that meets the same refusal. A cancellation landing inside one walk refuses the
  next file that walk asks for. A subscription read that fails on the database raises
  `SubscriptionUnreadable` through the retrieval, never counted as the store being unreadable, so a
  queued run is retried by `JourneyJob` (and ends `retries_exhausted` if the read stays unreadable)
  and an inline launch hands it on as it does an unreadable store, rather than dropping the
  episode.
- A listener survey is sent, and reads its source episode, under its own opt-in: the listener's
  confirmation of that submission, recorded as a `listener_survey` subscription event when they
  check the box. One authority, `SurveyAuthority`, answers two questions, each from one read of the
  asking row. The journey asks `refusal_to_send` before it sends anything, the note included, and
  before it reads the episode again on a resume; `survey_audio_store`, built in the factory for the
  asking survey, asks `refusal_to_read` on every fetch, and not the show-notes subscription. Both
  need the asking row owned by the asking account, still in flight and not yet delivered, and the
  confirmation it points at to be that account's, no older than `Podhost.survey_opt_in_window`,
  with no cancellation written after it. A read also needs the row and the confirmation to name the
  episode asked for; a confirmation that named an episode still covers a note sent alone, which
  sends less. Every term is judged against the event the row points at, never a newer one. The
  window is not overridable per request, and its floor, `RETRY_HORIZON`, keeps it no shorter than
  one retry cycle; a host leaves room for queue latency on top. A refusal is counted
  (`listener_survey.send_refused` or `.read_refused`, with a cause from `SurveyAuthority::CAUSES`)
  and ends the survey `subscription_lapsed`; a database fault met asking raises
  `SubscriptionUnreadable` and is retried. The send also needs the row to name the confirmation and
  episode the run gathered its content under: a row resubmitted since raises `StaleStoreError`, and
  the job re-reads it rather than send. The journey's own check that the episode is one the
  account's runs read is the second half of the read's guard. A cancellation leaves the
  confirmation record in place and abandons every survey in flight, so one pending at cancellation
  is refused when it next asks; one confirmed after cancelling is sent with its source episode. A
  read completed before a cancellation is not taken back. The cascade and a renewal abandon every
  survey in flight, so one confirmed after the cancellation but before either runs ends
  `subscription_lapsed` too. A note sent alone reads no episode, so the store is never asked.
- `RunEpisodeLedger` reads the subscription before each write, as `cite` does. A row records an
  episode analysed under the plan, so a cancellation landing after a walk's last fetch and before
  its record of what it retrieved refuses that record, and the run ends as a lapsed subscription.
- A run a cancellation did not abandon ends as a lapsed subscription when it resumes, at the stage
  it was parked on, before it reads audio or writes a row.
- Every subscription-conditioned effect keeps a `type: :model` spec driving the real subscription
  check its effects cross, with real subscription rows and no override of the subscription manager.
- An outfit's `companions:` sits above the factory, as a provisioner does, so a raw adapter
  supplied there is never wrapped and skips the check. Only the bench and test code supply
  companions; a host must not.
