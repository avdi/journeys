# ADR-0037 — Needs are facts; companions are how they are answered

**Status:** accepted

## Context

[ADR-0005](0005-needs-substitute-collaborators-never-authority.md) defines a need as
"a value the journey reads from the world", and then gives the class macro to
"whole-journey collaborators":

```ruby
need(:note_repository) { Podhost.note_repository(account_id:) }
need(:transcriber)     { Podhost.reconciliation_transcriber(account_id:) }
```

So one word carries two meanings. Some needs are **facts**: a completion, a set of
candidates, a cutoff, whether quota remains. Others are **handles**: an adapter, a
store, a repository, a maker. About 25 macro needs are handles and about 35 inline
needs are facts. The sweep charts a need as a read of the stage that resolves it, and a
companion as inventory only.

Treating a handle as a need costs four things.

- **Specs address the collaborator, not the boundary.** That inverts
  [ADR-0026](0026-every-input-and-output-is-named.md)'s own consequence ("a spec
  addresses the boundary, not the collaborator"). `provide(:note_repository) {
  Fakes::NoteRepository.new }` is followed by assertions on the fake, and faults
  are injected by wrapping it: `SimpleDelegator` stores, `define_singleton_method`,
  `and_wrap_original` counters. A review of the journey specs counted about 30
  such sightings.
- **The question behind the handle crosses unnamed.** A journey needs a handle and
  then asks it something, and the ask is the world read nobody declared:
  `@gateway.complete` is called raw inside a stage (`ruby_transcriber.rb`), and a
  chain of "need the adapter, then need something off it" is the shape every such
  read takes.
- **Handles that aren't needs move into constructors.** Eight journeys take
  collaborators as keyword arguments:
  - `ArtworkReading` takes `summarizer:`, `quota_policy:` and an
    `episode_references:` lambda;
  - `RubyTranscriber::Completion` takes `gateway:` and `retry_policy:`;
  - six report journeys take adapters, policies, `corpus:` and `out:`;
  - the retention sweeps take `clock:`.

  There they are neither seam nor input. Isolation cannot intercept them, so their
  specs fall back to `retrace(integrated: true)`, 131 times across the suite.
- **What isn't a need or a constructor argument becomes a global.** Specs override
  `Podhost.overrides[:subscription_manager]` with an `instance_double` and restore
  it in an `around`.

> **Amended 2026-10-21:** the retention sweeps take no `clock:`. Each names the instant it measures from, `need(:time_measured_from, as: Time, default_of: :now)`. See [ADR-0040](0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md).

## Decision

**A need names a fact the journey asks the world for. A companion is a collaborator
the journey travels with, and a need's default is usually a request made of one.**

```ruby
companion(:summarizer, optional: true) { Podhost.summarizer(account_id:) }
companion(:quota_policy) { Podhost.quota_policy(account_id:) }

def extract_from(episode)
  completion = need(:summary) {
    summarizer.complete(messages: build_messages(episode), images:, response_schema: IMPORT_SCHEMA)
  }
```

**Companions**

- **Declared with a default, on the class.** `companion(:name) { … }` defines a
  private reader. The block is the production default, so every companion traces to
  a definition in client code, exactly as a need's default does.
- **Resolved through the outfit.** The ladder runs: the outfit's companion
  registry, then the declaration's block, then `Journeys::UnmetCompanion`. A
  companion resolves lazily on first use, is memoized for the life of the
  in-memory journey, and is never snapshotted, so a resumed journey in a fresh
  process re-resolves its companions on first read, as the first stage that reads a need
  asks it again.
- **Optional companions say so.** `optional: true` allows `nil` and generates a
  predicate (`summarizer?`). A required companion that resolves to `nil`
  raises.
- **A companion is not a need.** It is never journaled as an ask, never answered
  by `provide`, never charted as a read, and never the value of a need. A need's
  default may use companions. A companion's default may read the journey's
  identity and input, but never a need, so a chain of needs cannot form.

**A need's default only fetches.** It does what it takes to get the answer from the
world, and nothing more. It never asks another need, and it holds no logic that
derives one value from another. A derived value is computed in the stage, from
the facts it was derived from:

```ruby
@cutoff = need_fresh(:now) - @window        # in the stage: :now is the fact, the cutoff is derived
need(:cutoff) { need_fresh(:now) - @window } # not this: logic, and a need asking a need
```

(`need_fresh` is [ADR-0038](0038-instance-identity-and-freshness.md)'s form for
a fact that is new on every ask.) A spec then answers the fact (`:now`), and the
derivation is exercised rather than
provided over. The framework enforces the self-ask, raising `StageError`, in two
forms: an ask for the same address (name and instance) that a running default,
directly or through other defaults, is already answering; and an ask by name of a
declared fresh need whose own default is still running, since a fresh ask is never
the same question twice. Two recursions are not caught and still run until the
stack overflows: an undeclared inline `need_fresh` ask, and a default that asks
ever-new instances of its own name (`need(:pick) {|i| need(:pick, i + 1) }`).
Every other default that asks a need is not enforced, remains off the golden path
the guide teaches, and a review should flag it, as it should any default that does
more than fetch.

> **Amended 2026-10-20:** a default holds the code a non-journey implementation would write (`Time.current`, `Random.new_seed`), never the concierge or other framework machinery. `need(:x, default_of: :y)` is to reuse `:y`'s default code without asking `:y`. See [ADR-0040](0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md).

> **Amended 2026-10-21:** a run measures every window from one named instant, `need(:@time_measured_from, as: Time, default_of: :now)`, asked by the first stage that needs it and held by a method that wraps it, and derives each cutoff in the stage: `ArchiveSweep` and `NoteArchiveCycle` each wrap it, and `NoteArchiveSweep` reads it once and passes it down for `measured_from - @grace`. A spec answers `:time_measured_from`. See [ADR-0040](0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md).

> **Amended 2026-10-21:** "only fetches" excludes derivation and asking another need,
> not acting on the world. A default may act to get its answer, as a paid completion
> does, so long as repeating it does no harm, since every attempt asks again; an effect
> that must not repeat is a `transact`. See [ADR-0041](0041-enactments-are-one-way.md).

**The constructor carries identity and input only.** Who the journey is about, and
what it was given to work on (`account_id:`, `episodes:`, `window:`), are
constructor arguments. Collaborators are companions, and anything read from the
world is a need. An `episode_references:` lambda is a fact, so it becomes
`need(:episode_references)`.

**Seams substitute collaborators, never authority**, as ADR-0005 decided. A companion
is outfit-addressable and a need is provisioner-addressable, so nothing that must
hold no matter who drives (subscription, entitlement, identity) is ever a companion, or
rests on a need or any other provisioner-addressable path. Only the fact of subscription
crosses one: a journey reads `need(:subscription_live)` for an early exit and honest
telemetry, and the duty of refusing never rests on it. `AccountServicesFactory`
wraps every transcriber and the note repository in a subscription check
([ADR-0039](0039-a-gate-applied-to-every-access-sits-in-front-of-the-resource.md)),
and a `type: :model` spec keeps proving it. A budget (`quota_policy`) is a ledger the
journey asks and charges, so it is a companion.

> **Amended 2026-10-21:** a seam is not a trust boundary, and a duty's scope may be a
> need. See [ADR-0005](0005-needs-substitute-collaborators-never-authority.md)'s
> amendment and [ADR-0041](0041-enactments-are-one-way.md).

**An application owns its shared declarations in a module.** The framework ships no
standard needs and no standard companions. An application writes one module of its
own that includes the framework and declares whatever every journey of that
application shares:

```ruby
module MyApp::Journeying
  def self.included(journey_class)
    journey_class.include Journeys::Journey
    journey_class.companion(:features_adapter) { MyApp.features_adapter }
  end
end
```

An application's journeys include its module, never the framework directly. This is
the golden path the guide teaches any application: a module, never a required base
class. An application may define a base class that includes its module, but the
framework never asks for one.

**The bench answers companions once, and a spec may replace one.**

- **The standing registry answers companions.** It is the one
  `JourneyTestBenchSupport.configure` already populates, so an application
  registers its fakes there once:
  `bench.companion(:summarizer) { Fakes::Transcriber.new }`.
- **A spec replaces one at the scope it needs.** `accompany(:name) { … }` works at
  group, travelog and example scope, and nearest wins, mirroring `provide`.
- **Most journey specs never touch a companion.** They `provide` facts. A
  companion is reached only when a need's default runs for real, under
  `passthrough` or `integrated: true`.

## Consequences

- **ADR-0005 is amended.** The macro `need` is for whole-journey facts, and
  collaborators move to `companion`. Its resolution ladder, its nil rule and its
  authority rule are unchanged.
- **ADR-0026 is kept by construction.** A spec addresses facts and effects, and a
  collaborator appears in a spec only where the spec's point is the collaborator's
  real behaviour.
- **The sweep follows.** `unopened_collaborator` is retired: a companion has no
  default of its own to prove, only the needs whose defaults use it, and
  `unopened_read` already covers those. Companions stay on the chart as inventory,
  so "what external systems can this journey touch?" remains a class-side query.
- **Scripted failure moves to the companion fake.** A spec that wants a
  collaborator to fail uses a fake that scripts it, not a wrapper invented in the
  spec. A spec that wants an answer to fail uses `fail_at` on the need. The bench
  owns both.
- **Every converted journey's spec gets shorter.** For example,
  `ArtworkReading`'s 40 `retrace(integrated: true)` become isolated walks that
  `provide(:summary)`.
- **Naming is the cost again.** A collaborator used by only one need still gets a
  declaration. It's the same trade ADR-0026 made: a world reach nobody names
  usually shouldn't be there.
