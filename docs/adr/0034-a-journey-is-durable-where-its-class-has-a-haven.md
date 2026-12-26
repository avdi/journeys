# ADR-0034 — A journey is durable where its class has a haven

**Status:** accepted

## Context

[ADR-0033](0033-a-durable-journey-is-persisted-by-a-mapping-to-its-row-or-record.md)
says a durable journey is persisted by a mapping written for its data-access layer,
and assumes nothing about how that layer stores it. That leaves three questions: what
a journey declares so that any mapping can persist it, how a deployment says which
mapping persists which journey, and where the state a mapping wants to keep beside a
run lives.

In row mode the answer to all three is the journey's own class. Including
`ActiveRecordJourney` into a model makes it durable, makes the model's table its
storage, and makes the table's columns its state — every column a reader and writer
the schema generates. A migration can change what a journey answers; a child journey
is durable wherever its class happens to be a model, whether or not a deployment has
the table. And one deployment can keep different entities in different stores:
A podcast host might keep some in Postgres and some in a document store.

## Decision

**A journey class declares its durable state and is durable; a deployment registers a
haven for it; the haven persists it.**

- **`Journeys::Durable`** is the layer-neutral include. It knows no data-access layer
  and no Rails. A durable class declares `field`s beside its `snapshot` members, is
  built with `new`, restored with `find`, and answers no queries (ADR-0033).
- **A haven** is the mapping for one data-access layer — ActiveRecord, a dataset, a
  document store, memory. It writes a run, restores it (the only road back), and
  classifies what its storage refuses.
- **A lodging** is what a haven issues for one run: the place it keeps what is worth
  holding next to that run — the layer's object for its row, a lock version. A haven
  with nothing to keep is its own lodging. The lodging is the journey's scribe store
  (ADR-0010), so a run is written exactly where its haven says and only at a boundary.

### Fields: what outlives the run

A snapshot member is what a run needs to resume; it lives exactly as long as
resumability, and every ending clears it (ADR-0008). A **field** is what the world
needs to know after the run: who it was for, what it cost, what it did. It lives past
the ending and maps to storage of its own.

A field declares its name, its default, whether a new run must be given it
(`required:`), and **metadata**. One key is the framework's own: `ending: :clear`
marks what lived only while the run could resume, which every ending clears and every
haven masks when it shows the run's storage — the same lifetime ADR-0008 gives a
member. Every other key names a **capability** of the haven that persists the class,
  and that capability reads it. How long a run's record is kept, and what is stripped
  from it and when, differ from one application to the next, so the framework declares
  no retention model; a haven that has one offers it as a capability, checks every field
  carries its key, and acts on it. A key no capability of the class's haven reads is
  refused when the class is first built or found, so a misspelt one never passes
  silently.
Fields — and persisted members — are declared once, on the declaring journey: a
subclass declares neither, and no field takes a name its class already answers or is
taken by a method defined after it.

### A haven is composed by decoration

A deployment registers one haven per class, however that haven is built. The protocol
every haven answers is declared once, on `Journeys::Haven`:

- `lodge(journey)` and `restore(klass, id)` — write and read back. A refusal escapes
  classified: `FaultyRecordError` for one run's own fault (not there, or not readable),
  `StoreError` for the store's;
- `end_unloadable(klass, id, reason:, untouched_since:)` — end a run that cannot be
  restored, where it is stored: the registers record the ending, every member and
  in-flight field goes, and the moment is stamped once;
- `redact(klass, owned_by:, clear:, replace:, reason:, at:)` — end the runs of an owner
  still in flight, then take their members, error and enacted ledger, return each
  field in `clear` to its default and set each in `replace`. It carries no retention
  vocabulary; a capability that has one says what to clear and replace. It reaches only
  what this haven stores — every other store a journey writes needs its own purge path;
- `admit(klass)` — whether it can persist the class, raising `ConfigurationError` if
  not;
- `feature(name)` and `feature?(name)` — the object providing a named capability, or
  nil.

> **Amended 2026-10-22:** the protocol gains `refusal(klass, cause, verb: "stored")`: the classified store error a haven answers when its storage refuses to store a run of `klass` with `cause`, built and not raised. The base haven classifies nothing — every refusal is a `StoreError` naming the cause's class in `refused_by`; the ActiveRecord haven answers through `Store::Refusal`, as every write of its rows is classified. Declared on `Journeys::Haven`, so every decorator forwards it.

A lodging answers the scribe's two writes (`write`, `write_without_members`), two
more — `write_isolated`, one write whose refusal rolls back alone, and
`claim_current { … }`, whose block's writes stand only while the run is still the
version the lodging holds, raising `StaleStoreError` otherwise — and `lodged_at`, when
the haven first stored the run: nil before its first write, and never moved by a later
one. The in-memory lodging
proves only the version check: it holds no transaction, so a stale claim's block has
already run. Outside the test bench no haven decorates a lodging, so these are answered by every
haven's own lodging; the test bench's wrapper, which refuses the writes a spec scripts,
forwards `claim_current` and `lodged_at` untouched.

> **Amended 2026-10-22:** the scribe writes through the run's lodging as it stands at each outcome, read only when there is something to write. A haven that re-lodges a run it restores, in a lodging of its own, is therefore the one written through. The test bench does exactly that in a spec: it wraps every lodging a haven issues, to refuse the writes a spec scripts (`refuse_write`, `refuse_ending`, `refuse_lodging`). A new run is lodged by its first write. A copy rebuilt from a snapshot (`from_snapshot`) is never lodged, so its first write refuses with `ConfigurationError`, unwrapped.

Podhost reaches the stored runs of its own journeys — the retention sweep, the
faulty-record ending, an identity's purge — through `klass.journey_rows`. A durable
class is reached that way only when its haven offers the `:rows` capability, as the
ActiveRecord haven does: `feature(:rows)` answers a rows object (`ActiveRecordHaven::Rows`)
whose record class answers the queries over the rows, while restoring, ending and erasing
go through the haven's own verbs (`journey_end_unloadable`, `journey_erase`). A haven
without rows — the in-memory one, a document store — leaves its classes without them, and
`journey_rows` raises `StoreError` for such a class, as it does for a journey that is not
durable at all; such a class is reached through a store port of its own, the way
reconciliation runs are reached through theirs.

A haven that adds to another decorates it: a `DelegateClass(Journeys::Haven)` taking
the haven below as `haven:`, answering what it changes and forwarding every other verb
of the protocol. A verb a haven family adds is declared on `Journeys::Haven`, which is
what makes every decorator forward it. The framework asks for a capability by the
metadata key that names it — `haven.feature(:erasure)` — and never walks the
decoration: a capability with rules for fields answers `admit_fields(klass)`, one that
masks answers `masked_fields(klass)`, and a decorator answers only for its own.

Podhost's retention model is one such decorator, `ErasingHaven`, the `:erasure`
capability. Every field says what erasure does to it: `:owner` (the one field naming
whose run it is — anonymized, readable), `:anonymize` (it names a person or what they
singled out — anonymized, masked), `:clear` (private content — removed, masked) or
`:keep` (a count, a cost, a model — kept, readable). `erase(klass, owner:, at:)` turns
those fates into a redaction by the haven below: the owner field takes
`Identities::PURGED`, and each field erasure anonymizes or clears returns to its
default. The host application's check refuses a registration whose erasure capability cannot
erase.

### A durable run is held by identity

A durable run's storage is found by its id, and its fields live beside its snapshot,
never in it. So a durable run is never rebuilt from a snapshot, and never held by value
as another journey's member — either would lodge it afresh and write a second row for
the same run. A parent holds a durable child's **id** as its member and restores the
child with `find`; a waypoint parks a durable run by building it with its fields and
writing it through its lodging.

### The haven registry

**Which haven persists which journey is registered once for the whole deployment**
(`Journeys.havens`, a `HavenRegistry`), keyed by class name:

```ruby
Journeys.havens.register "Podhost::EpisodeImport",
  ErasingHaven.new(haven: ActiveRecordHaven.new(record: "Podhost::EpisodeImport::Record"))
```

- **Deployment-level, not outfit kit.** Where a run lives must be the same for every
  process and every drive — the request that launched it, the job that finds it, the
  retry that finds it again — whatever outfit each wears
  ([ADR-0013](0013-outfits-are-derived-never-manufactured.md)). A spec or a script
  swaps the whole registry for a block (`Journeys.with_havens`); nothing swaps it per
  subtree.
- **Registering is the claim that storage exists.** A durable class nobody registered
  raises `NoHaven` when it is built, found, or excursed to — a configuration error,
  never retried, never a snag, and never quietly run in memory. There is no fallback.
- **A child resolves on its own.** A durable child excursion is persisted only if its
  own class is registered, possibly in a different haven from its parent's.
- **Keyed by class name**, resolved through the declaring journey, so a code reload
  keeps its entry and a subclass — a segment — lands where its journey does.
- **The in-memory haven** keeps runs in the process for specs and scripts, with the
  version checks and copies that make restores and lost races behave as storage
  would. It is the `:ephemeral` capability, which no deployment's haven offers.

### One journey, one haven

A journey replaces a set of service objects that together told one story, often across
several data stores. It keeps that story coherent by having **one** haven hold its own
account — registers, ledger, fields, members. Every other store it touches is reached
as a **need** (a read) or an **enactment** (a write, recorded and handed over once). A
value that lives in another store is not a field; the journey reads it, or records that
it wrote it. Only the haven's write is part of the boundary: writes to other stores are
never atomic with it, and the enactment ledger is what makes them safe to resume. A
haven may offer more when another store happens to share its transaction, as a
refinement of its own; the contract does not rely on it.

Erasure reaches the journey's own account through its haven. Every other store the
journey writes needs its own erasure path.

## Consequences

- A journey's answers are its declarations; a haven checks its storage against them
  before first touching it, and a migration changes neither.
- A deployment that keeps an entity somewhere the host application does not registers its own
  haven for that class and changes nothing else.
- Durable state is testable without a database: a scoped registry of in-memory havens
  drives restores, resumes and charge-once ledgers. What only real storage can prove —
  SQL, unique indexes, transactions — is proved against it.
- Row mode, where the journey is its own row, is gone: every durable journey is
  persisted through a haven.
