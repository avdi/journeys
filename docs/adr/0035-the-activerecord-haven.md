# ADR-0035 — The ActiveRecord haven

**Status:** accepted

## Context

[ADR-0034](0034-a-journey-is-durable-where-its-class-has-a-haven.md) makes a journey
durable wherever a deployment registers a haven for its class, and leaves each data-access
layer to write its own. Podhost's journeys live in its own tables, so its first haven
is the ActiveRecord one, and `EpisodeImport` is the first journey to move onto it from row
mode. Four things need settling for that layer: which class holds the rows, how a family's
declarations are checked against its table, what a lodging keeps next to a run, and how
the host application still ask questions of stored runs once the journey answers none.

## Decision

**A durable journey's rows belong to a record class of their own, checked against the
journey's declarations before the first write; the haven writes and restores through it;
queries go to it, never to the journey.**

- **The record class** includes `ActiveRecordHaven::Record` and names the journey it
  persists (`persists "Podhost::EpisodeImport"`). It keeps what is ActiveRecord's —
  the log column's coding, associations, validations, the register scopes
  (`journey_in_flight`, `journey_ended_before`…) — and lists as `own_columns` the columns
  something other than the run writes, each with what erasure does to it
  (`own_columns acknowledged_at: :keep`): an own column is kept only by saying so, and one
  declared `:clear` is cleared by `redact` with the fields it names. Its `inspect` masks
  what the declarations make private (`journey_masked_columns`): members, the fields an
  erasure capability masks, the fields the ending clears, own columns declared `:clear`,
  the wake matchers and the error register.
- **The column audit** runs when the family is first admitted — its first `new` or `find`
  — never at boot, so a precompile or a fresh migrate needs no table. It holds the record's
  table to the declaring journey: every column is a field, a member, one of the haven's own
  (`REQUIRED_COLUMNS` and the rest of `HAVEN_COLUMNS`, which include `lock_version`,
  `ended_at` and `anonymized_at`), or the record's own; every field and persisted member has
  a column; each declared default matches its column's; a column that refuses nil has a
  default or is a required field.
- **The lodging** holds the run's row. It writes registers and members through
  `RowProjection` and fields beside them, and it answers the lodging verbs:
  `write_isolated` (a savepoint of its own, so a refused insert — the unique index a claim
  rides on — rolls back alone), `claim_current` (the block's writes, then a touch that fails
  the optimistic lock if the row moved, in one savepoint; any other refusal escapes
  classified, and one met by a run that has moved since is that lost race) and `lodged_at`
  (the row's creation, a run's own start).
- **Ending and redaction** are column writes: `end_unloadable` is `ColumnEnding`, and
  `redact` drives `AccountPurge::RunAnonymization`, the haven's private journey, under an outfit
  derived from the ambient one, given an `ActiveRecordHaven::Redaction`, which says what each
  column becomes. Both classify what the store refuses into the `StoreError` family, through
  `Journeys::Store::Refusal`.
- **Queries go to the storage.** The host application reaches its stored runs through
  `klass.journey_rows`, the rows object (`ActiveRecordHaven::Rows`) the haven's `:rows`
  capability answers for a durable class.
  Hosts reach them through the journey's own query object — `EpisodeImport.stored`, whose
  relations are record rows and whose `find` restores the run within its scope, so the
  owner-scoped lookup a show page makes is still one call.

```ruby
Journeys.havens.register "Podhost::EpisodeImport",
  ErasingHaven.new(haven: ActiveRecordHaven.new(record: "Podhost::EpisodeImport::Record"))

EpisodeImport.stored.owned_by(account_id:).order(created_at: :desc)  # rows
EpisodeImport.stored.owned_by(account_id:).find(params[:id])         # the run
```

## Consequences

- A run's column facts that no journey register holds — `created_at`, `ended_at`,
  `acknowledged_at` — are read from its row. `RunStanding.of_row` is the reading of one run's
  standing; a journey has no `standing` of its own.
- A polymorphic type written for a run (a usage charge's `source_type`) names the journey,
  as its GlobalID does, never the record class.
- `FeedReconciliation` and `ListenerSurveyJourney` are durable journeys like any
  other; `journey_rows` reaches every durable class's rows through its haven, so every
  collaborator reaches them the same way.
- `feature(:rows)` is a contract: it answers a rows object holding the record class and the
  declaring journey (its `record` and `declarer`), and the queries over them — the rows in
  flight, each read back as a run, the failure detail an ended row keeps, its
  `ColumnEnding`. A write that changes a run — an ending, a redaction — is the haven's own
  verb (`journey_end_unloadable`, `journey_erase`), which writes through those rows.
