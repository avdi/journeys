# ADR-0033 — A durable journey is persisted by a mapping to its row or record

**Status:** accepted

## Context

[ADR-0010](0010-persistence-is-an-observation.md) made persistence an observation:
the machinery holds no persistence knowledge, a listener watches a journey's outcome
events, and a store projects the journey's snapshot onto storage. The object model
never followed. A durable journey *was* the data-access layer's object for its
database row or record — in this codebase, an ActiveRecord model including
`ActiveRecordJourney` — so `self` inside every stage was that layer's object, and its
transactions, change tracking, associations, global identity and equality were the
journey's. So were its finders: the journey class was where a caller went to query
runs, because it was the model.

That conflation stayed invisible until a design needed a journey to be more than one
object. Segments (a journey that *becomes* a subclass of itself as its itinerary
walks into one) need a second object to run a stage on, and no data-access
layer tolerates two objects claiming one row or record: each keeps its own view of
the stored state, its own place in a transaction, its own identity. The problem was
never segments. It was that storage owned the process.

The fix cannot be written in terms of one data-access layer, nor assume the layer has
an object per row or record at all. An Active Record hands out one; so does a Row Data
Gateway, holding data and no behaviour. A Table Data Gateway answers plain data for a
key. A Data Mapper moves fields between objects and storage with nothing standing for
the row. A dataset library — Sequel's core, say — issues statements and hands back
hashes. A document store has documents. The decision has to hold for every one.

## Decision

**A durable journey is persisted by a mapping, written once for each data-access
layer, that moves the journey's snapshot to and from its database row or record (or
the equivalent). The journey assumes nothing about how the layer represents that row
or record.** The mapping is ADR-0010's store: observation drives every write, and the
mapping is the one place that knows the layer.

Storage is a row or record the journey maps to, located by the journey's identity. It
is not an object the journey has. Whatever the layer offers for reaching it — an object
per row or record, a gateway, a dataset, a statement — is the mapping's. A mapping may
keep state of its own alongside the journey (the layer's object for the row or record,
a lock version); the journey's own code, and the framework, never depend on it.

What any such mapping provides, whatever the layer:

- **Write.** At each outcome the listener hands the mapping the journey's state; the
  mapping writes it to the journey's row or record, and on an ending writes it without
  what lived only for resumability (ADR-0008). Nothing mid-stage is written.
- **Restore by identity, as the only road back.** Loading a journey from storage
  restores its registers, ledger and state before anyone holds it. A journey built over
  stored state without that would resume with an empty ledger and hand every effect
  over again.
- **Refusal, classified.** A write or read the storage refuses escapes as ADR-0010's
  store errors: a lost race, one row or record's own fault, or the store refusing every
  one.

**Queries belong to the storage, not the journey.** A journey class answers
construction and restore by identity, and no queries. A question about many runs — which
are in flight, which ended short, whose they are — is asked of the storage and answers
stored data. A caller that needs a live journey out of such a question takes the id and
restores it, which is the one moment a row turns back into a process. A journey that
needs to query its own storage does so through a `need`, like any other read of the
world.

What stays the journey's, whatever the layer:

- **The meaning of each stored field.** Which fields are registers, and which are
  mid-flight state the ending clears, is declared by the journey; what any other
  metadata on a field means is for the haven that reads it (ADR-0034). The mapping and
  the ending ask the journey rather than keeping a copy, so neither can disagree with
  it about a field.
- **The surface callers use.** The journey mediates: named readers for the state that
  is actually read. Nothing outside the journey and its own collaborators reaches past
  it to the layer's objects. The data-access layer is a persistence strategy, and
  swapping it changes the mapping, never a caller.
- **Identity.** A journey's global identity and equality belong to the **declaring
  journey** — the class that declared how it is persisted — and follow from the key of
  its row or record, never from an object the layer hands out. A subclass of it (a
  segment) answers the same identity and maps to the same row or record, so an
  effect made while a subclass runs a stage names the journey, not the subclass. A
  journey family declares its persistence once.
- **What it holds in memory.** A journey's in-flight members — the `persist: false`
  content that exists nowhere else — stay out of any rendering of the journey; it shows
  its class, its identity and where it stands.

How the mapping looks per layer — each written separately, on the host side of
[ADR-0023](0023-the-framework-host-boundary.md):

| Layer | How the mapping reaches the row or record | Write and restore |
|---|---|---|
| Active Record | an object per row or record, which the mapping keeps with the journey | assigns the object's attributes and saves it; restores from it |
| Row Data Gateway | a gateway object per row or record, kept likewise | as above, through the gateway |
| Table Data Gateway | the journey's key, through the table's gateway | writes and reads fields by key; restores from the data answered |
| Data Mapper | the journey's key | maps the journey's state to storage and back |
| Dataset (Sequel core) | the journey's key, in a dataset (`DB[:runs].where(id:)`) | an `update` or `insert` of the fields; restores from the hash a query answers |
| Document store | the journey's key | writes the state as a document or its fields; restores from it |

A journey that is itself the layer's object is not supported; this framework has no such
concretization.

**Terminology.** [ADR-0001](0001-a-process-is-a-journey.md)'s "a journey is its own
record" means the run is its own account of itself — callers query the instance, not a
result object. The stored row or record persists that account, and answers nothing
about the process. A journey is its own record; it is not
its own persistence mapper.

This amends [ADR-0010](0010-persistence-is-an-observation.md): its store is this
mapping, and the load path is the restore above. **Refreshing a journey's stored state
never refreshes its registers.**

## Consequences

- A durable journey's `self` is never the data-access layer's object, so a journey can
  be more than one object without two objects claiming a row or record.
- Each data-access layer the host application supports costs one mapping, written against this
  ADR; [ADR-0034](0034-a-journey-is-durable-where-its-class-has-a-haven.md) is how a
  deployment says which mapping persists which journey.
- The journey's surface is the contract a caller codes against; the layer's is not.
  A question about many runs is asked of the storage.
- Restoring by identity is the only road from storage back to a run. A query answers
  stored data; a caller that needs the run itself restores it by id
  ([ADR-0035](0035-the-activerecord-haven.md) gives hosts a query object whose `find`
  does so within its scope).
- The layer's own behaviour — validations, callbacks, associations — is the layer's. A
  rule that is really about the process belongs on the journey.
