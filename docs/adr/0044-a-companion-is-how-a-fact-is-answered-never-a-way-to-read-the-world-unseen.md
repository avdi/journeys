# ADR-0044 — A companion is how a fact is answered, never a way to read the world unseen

**Status:** accepted

## Context

[ADR-0037](0037-needs-are-facts-companions-are-how-they-are-answered.md) split the two
names: a `need` is a fact the journey reads, a companion is the collaborator that
answers it. Nothing in the split said that a method body may not skip the first name and
call the second directly. A body that does is a read of the world no spec states and no
resumed run asks again.

The 2026-10-23 audit of every journey found 7 leaks and 3 borderline cases among about 55 reads. The shape of the leak, from
`NoteArchiveSweep`:

```ruby
def sweep_expired(swept_at:)
  expired = note_repository_maker.call(account_id: @account_id)
    .pertinent_until_before(time_measured_from - @grace)
  sweep(expired) unless expired.empty?
end
```

The journey branches on `expired` and acts on it, yet the only way for a spec to choose
what the store holds is to stub the store behind the companion. The read is real; it is
just not named.

The pull toward "a companion is already substitutable, so its reads are already seamed"
rests on a worry that a provisionable need is a hole in a security perimeter. It is not.
[ADR-0005](0005-needs-substitute-collaborators-never-authority.md)'s amendment already
says a seam is a substitution point, not a trust boundary: Ruby is dynamic and every
party that can provision a need is on the same side as the code it provisions.

## Decision

**A journey reads the world only through its declared seams, its needs and constructor
inputs; a companion is a collaborator, not a free pass to read the world.**

- **A read is a need.** A call on a companion (or on a repository, store, adapter, or
  ActiveRecord relation) that returns outside data the journey branches on or acts on,
  made from an ordinary method or stage body, is an undeclared seam. Name it as a `need`
  whose default is made of the companion. It is asked once per stage attempt
  ([ADR-0038](0038-instance-identity-and-freshness.md)), a spec states the answer, and a
  resumed run asks again.
- **A write is an `enact`.** ([ADR-0006](0006-enactments.md),
  [ADR-0041](0041-enactments-are-one-way.md).)
- **Fan-out is an excursion.** ([ADR-0012](0012-excursions.md).)
- **A rule that must hold for every access to a resource sits in a decorator in front of
  the resource**, not in each caller
  ([ADR-0039](0039-a-gate-applied-to-every-access-sits-in-front-of-the-resource.md)).
- **A need being provisionable by a spec or a host is not a security concern.** A seam is
  a substitution point, not a trust boundary. No read has to be made unprovisionable to
  be safe.

```ruby
# Before: an undeclared read; a spec can only stub the store.
def sweep_expired(swept_at:)
  expired = note_repository_maker.call(account_id: @account_id)
    .pertinent_until_before(time_measured_from - @grace)
  sweep(expired) unless expired.empty?
end

# After: the read is a named fact; a spec provides :expired_items.
def sweep_expired(swept_at:)
  expired = need(:expired_items) do
    note_repository_maker.call(account_id: @account_id)
      .pertinent_until_before(time_measured_from - @grace)
  end
  sweep(expired) unless expired.empty?
end
```

What survives of ADR-0005's "never authority": an obligation is still enforced where every
access passes, never in a caller that a different caller can omit. Subscription is gated in a
decorator of the companion ([ADR-0039](0039-a-gate-applied-to-every-access-sits-in-front-of-the-resource.md)),
so when a spec or host provisions a need's answer, the data was never the gate's to
protect, and the gate still stands in front of the real resource. The title's warning
against placing an obligation on a substitution surface stands; the inference that a
journey read must therefore be unprovisionable does not.

The `Journey/UndeclaredWorldRead` cop
([`undeclared_world_read.rb`](../../lib/rubocop/cop/journey/undeclared_world_read.rb))
reports a journey's undeclared reads through companions and records, enforced by a
ratchet: existing offences are listed and the list only shrinks. The
[needs chapter](../guide/from-scratch/03-needs-companions-and-the-bench.md) states the rule to authors.

### A companion declares its surface

A companion lists the methods the journey touches on it: `queries:`, `commands:`,
`transactions:`. The lists create no needs and no enactments; each of those traces to
a declaration of its own kind. In the test bench a companion that names any method
is held to its lists at the first hop: a method in none of them raises, a `queries:`
method raises outside a need default, and a `commands:`/`transactions:` method
raises outside an `enact`/`transact` action. The bodies of those blocks are holes
where chaining is free, marked by a fiber-local `Journeys::Hole` (`:query` inside a
need default, `:command` inside an action). Production never wraps a companion, and
nothing here is a trust boundary. `charter :companions` makes the declaration
mandatory per journey, and a bare `charter` covers it along with enactments and needs. The [needs chapter](../guide/from-scratch/03-needs-companions-and-the-bench.md) states it to authors.

The surface is a two-sided contract. It is all that the journey will use: the guard
enforces it, and an undeclared use raises. It is also all that the companion must
offer: any real adapter, fake, decorator or provisioner standing in for the companion
answers every declared query, command and transaction (a conformance spec
resolves each companion's default against the standing fakes and checks it).

Two vocabularies meet at the surface. A journey's `need` (default block), `enact`
(action block) and `transact` (action block) are in the journey's own vocabulary; a
companion's `queries:`, `commands:` and `transactions:` are the collaborator's
interface. The block between them is the impedance-matching layer: it renames,
reshapes, validates, and may combine several companion calls. The relationship is
therefore many-to-many in all three pairings (a need's default may call two queries;
one query may feed several needs), and the surface never names which declaration uses
which. Queries belong in a need's default block (the guard also admits them inside an
action block); commands and transactions run only inside an enact or transact
action block. A transaction is a command that
returns a receipt.

### Telemetry and error reporting are description

A journey's telemetry and its reports to the error reporter say what happened;
nothing they return is branched on. They are not companions: a companion is how a
fact is answered, and a report is not a fact. `Podhost::Telemetry#safe_emit`
and `Journeying#report_trouble` reach the process-wide adapter fresh from inside
the journey, and a spec observes them by overriding the adapter
(`Podhost.overrides.with(:error_reporter, reporter)`). What a report carries
is the trouble's class and backtrace, never its quoted message.

## Consequences

- A journey's reads of the world are enumerable: its needs and constructor inputs are
  the complete list, so a spec can state every premise and the strict sweep can report a
  need no example passed through.
- A resumed run re-asks every read it makes after the resume point, so it never acts on
  an answer from before the park.
- A read that is a need costs one name. A body that needs several related reads declares
  several needs, or one need returning a value object.
- A fact made from a companion in a need's default is production's answer; a spec that
  provides it never reaches the companion.
- The cop reports calls it can recognize as reads; a read it cannot see is still a
  violation of this ADR, caught in review.
- No ADR other than 0005 changes meaning. ADR-0005 carries a dated pointer here.
