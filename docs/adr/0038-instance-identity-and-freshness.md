# ADR-0038 — Instance identity and freshness

**Status:** accepted

## Context

A need is keyed by its name alone, so a journey that asks the same kind of question
more than once has no way to say *which* ask is which. `ArtworkReading` asks
`need(:summary)` once per cover image, inside a loop. A spec that wants one
cover image's read to fail can't name that read. It counts calls on the adapter instead
(`attempts = [0]`, `failed_once`, `calls += 1`), and "the second call fails" means a
different cover image whenever the loop's order or its skips change. The same blindness
lets a retried stage re-ask a paid question without anything recognizing it as the
same question: a snag after a paid summarizer call charges twice.

Inline needs re-resolve on every read
([ADR-0005](0005-needs-substitute-collaborators-never-authority.md)). That is
deliberate where a read must be live, such as the image allowance a retried stage
re-reads, but it means nothing stops a stage from asking one question twice by
accident.

Enactments already have what needs lack. A `unique_by:` discriminator gives each
handover an identity, and only identified handovers elide on replay
([ADR-0006](0006-enactments.md)). `UsageAccount`'s replay key does the same for
charges. In both, an instance is named by domain data, never by counting.

[ADR-0012](0012-excursions.md) and
[ADR-0018](0018-the-tree-walk-belongs-to-the-outfit.md) refuse minted ordinals for
excursions: "addresses come from declarations, never minted ordinals". The reason
generalizes. A counter of asks shifts when a resumed loop skips what it already
settled, so "instance 3" names a different thing after a resume.

Time and randomness are the asks where every answer *should* differ. They are read
about 22 ways in journey code (`Time.current`, `Journeys.clock`, an injected `clock:`)
and none of them is a seam.

## Decision

**Every crossing has an address: the name of what kind of thing it is, and, where
there is more than one, which one.** A need that is asked more than once names each
ask. The journey supplies that identity. The framework mints one only for a need
declared fresh, where each ask is a new question by definition.

### Addresses

```ruby
Address = Data.define(:name, :instance)      # base: "this one, of that kind"
class Need       < Address; end              # an ask:            need(:summary, retrieval_id)
                                             # (a fresh ask's is minted; see the amendment below)
class Effect     < Address; end              # one handover:      store_canonical_note[4711]
class Checkpoint < Address; end              # a point in a walk: a_merge[two_contested]
```

- **One conversion, `Address.coerce`**, inherited by each subclass. It accepts a
  bare name (`:now`), a name and an instance (`:now, 3`), or a single fully
  qualified **string** (`"now[3]"`). A single Symbol is always a bare name. This is
  a conversion function in [ADR-0027](0027-a-many-shaped-input-resolves-once.md)'s
  sense: several spellings, one canonical value. The subclasses are a family
  because each answers its own questions; for example, `Checkpoint` refuses an
  Integer instance.
- **The written form is `name[instance]`.** It's how the journal, failure messages
  and fully qualified strings spell an address.
- **What an instance can be:**
  - a positive Integer, or a String;
  - a String may not be all digits, so digits always read back as an Integer;
  - a String may not contain `[`, `]` or whitespace;
  - a Symbol given as an instance normalizes to a String;
  - a composite, such as an inner loop inside an outer one, is written with `.` (`now[3.2]`).

  Every address round-trips through its string form, and nothing else is accepted.
  `unique_by:` discriminators are not held to this grammar: ADR-0006's
  discriminator rule (any String, Integer or Symbol) admits all-digit Strings,
  zero, negative Integers and whitespace.
- **An instance names; it never carries content.** A domain id (`episode_retrieval_id`)
  is an instance. A subject line or a body excerpt never is.

> **Amended 2026-10-21:** the address a fresh ask resolves under knows it was minted.
> `Need#minted?` is true only on the address `FreshAsk` builds through `Need.minted`,
> and false on every address written, parsed or built from a name. It is provenance,
> not identity: a minted `now[3]` equals, hashes with and prints as the `now[3]` a
> spec writes, so `provide(:now, 3)` still pins it. `with(changes)`, the written form
> and `to_h` drop it. The written form is an address's serialization, so every address
> still round-trips through its string form; an unminted `Need` survives `Marshal` as
> before, and a minted one, which is never marshaled, raises `FrozenError`. A
> provisioner handed the address tells a fresh ask from an instanced one by asking it,
> never the minter or the journey, and the bench's memos keep nothing for a minted
> ask.

### Declarations

`NeedDeclaration` and `EnactmentDeclaration` reify the declaration hashes, beside the
existing `ExcursionDeclaration`. A declaration is the *kind* of question and an
address is *which one*, so:

- **Keyed by name:** declarations, `no_shadowed_needs`, `as:`
  archetypes, `charter :needs`, `fresh:`, and the sweep's charting.
- **Keyed by address:** resolution, provisions, faults, the journal, `have_needed`
  and `have_enacted`.

A declaration's default serves every instance, and receives the instance only if its
block's arity asks for it.

### Same-question needs: the journey names each ask

```ruby
candidates_still_owed.each do |episode|
  completion = need(:summary, episode.episode_retrieval_id) {
    summarizer.complete(messages: build_messages(episode), images:, response_schema: IMPORT_SCHEMA)
  }
```

A question that is the same question every time it is asked takes an instance the
journey supplies, in this order of preference:

1. **A domain id**, which survives even a collection gathered again in a different order.
2. **A position in a snapshotted collection**, `@records.each.with_index(1)`. It is
   stable because the collection was fixed when an earlier stage committed.
3. **The journey's own round counter**, for open-ended loops such as polling, or
   pagination of unknown length. A local counter is enough within one stage
   attempt; it becomes a snapshot member only if the loop's progress spans
   boundaries.

The framework never mints these. Only the journey knows what its position is a
position *in*, which keeps ADR-0012 and ADR-0018's reasoning intact.

### Fresh needs: every ask is a new question

```ruby
need(:now, fresh: true) { Journeys.clock.call }

stamp_record(record:, at: need_fresh(:now))      # now[<minted>]
need(:now)                                       # raises: :now is declared fresh
need_fresh(:item_count)                          # raises: :item_count is not declared fresh
need_fresh(:roll) { rand(1..6) }                 # inline form, for an undeclared need
```

> **Amended 2026-10-20:** replaces the `:now` default above. A default holds plain code, `need(:now, fresh: true) { Time.current }`, never `Journeys.clock`. See [ADR-0040](0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md).

> **Amended 2026-10-21:** a stamp is a named need, not fresh, asked by the stage that writes it: `need(:time_submitted_at, as: Time, default_of: :now)`. A fresh ask is for a question one attempt asks more than once, such as a poll. See [ADR-0040](0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md) §1.

> **Amended 2026-10-22:** the inline `:roll` keeps its plain default (`rand(1..6)`), and a draw asked once is not fresh. See the amendment to [ADR-0040](0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md)'s Consequences.

- **Freshness is declared at the source, and asked for at every call site.** A
  reader sees from the call site that a new answer comes each time. Flipping a
  declaration turns every stale call site into an error that names the fix, not a
  silent change.
- **A fresh need gets no cached reader**, because a reader would hide freshness.
- **The outfit carries a pluggable minter.** The ambient outfit mints a random v4
  UUID, carrying no timestamp and no content, so a fresh instance needs no
  persisted state and is not reused, across retries, resumes and processes. A
  time-ordered id is not permitted: it would record when the ask was made. The
  bench outfit mints sequential integers per scout and per name, so a spec stays
  in lockstep: `fail_at(:now, 3)`, `provide(:roll, 2) { 6 }`. The bench counter
  lives on the scout, so it survives `crash_in(...).resume` within an example. A
  retry re-asks fresh, so the retry's read is `now[3]`, not `now[1]` again.
- **The framework names no fresh need.** `:now` and `:random` are an application's
  own declarations, in its own module
  ([ADR-0037](0037-needs-are-facts-companions-are-how-they-are-answered.md)).
  An application that wants them declares both there, and the bench answers
  `:now` from the virtual clock, so `elapse` moves it.

> **Amended 2026-10-20:** replaces the last sentence above. The bench answers no need name unasked: a spec states each time need. `provide_fresh(:x) { … }` answers a fresh need's every ask, from the spec's `clock` when the spec says so. See [ADR-0040](0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md).

> **Amended 2026-10-22:** an application declares `:now`, and no `:random`: a draw is named for what it chooses and asked by the stage that uses it, as [ADR-0040](0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md)'s amendment to its Consequences says. The bench example above provides `:roll`, the inline draw this section declares.

### Once per stage attempt

**Within one stage attempt, a given need address is asked once.** A second ask of
the same address in the same attempt is the `need_reasked` diagnostic. It is
registered beside `no_shadowed_needs`, raises under `:strict` (every `type: :journey`
example), and warns under `:development`, since a misnamed loop may still have
worked and production should not fail a run for it.

> **Amended 2026-10-19:** it raises under `:strict` and warns under `:development`; `:production` wears no diagnostics, so a production run is never stopped or reported for it.

- **A retry or resume is a new attempt** and may ask the same address again. That
  is what makes `fail_at(:summary, id, once: true)` mean "the first
  attempt fails, the retry succeeds", and it keeps ADR-0005's live reads live.

  > **Amended 2026-10-21:** a macro need's reader holds no answer, so every read is an ask. A fact several stages read is kept by the first stage that asks it, in an ivar, a snapshot member, or behind a method that owns the memo; `need(:@name)` names the ivar that is the memo.
- **A stable address is what a companion can use as an idempotency key**, which is
  how a double charge after a snag gets fixed: the retry asks the same address,
  and the companion recognizes the repeat.
- **Fresh needs cannot trip it**, since no fresh address repeats.
- **The diagnostic is what makes loops name their asks.** A loop over `need(:x)`
  fails strict on its second iteration.

### Enactments share the concept

An `Effect`'s instance is its `unique_by:` discriminator. Elision is unchanged:
identified handovers elide on replay and name-only ones stay at-least-once. The
journal prints `store_canonical_note[4711]`. `have_enacted(:store_canonical_note,
winner.id)` and `fail_at(:charge_import_quota, :summary, after_effect: true)`
address an effect the same way `have_needed` and `fail_at` address a need. A test
speaks one addressing language for every crossing.

> **Amended 2026-10-16:** an `Effect`'s instance is the handover's key in the
> enacted ledger, normalized: a canonical positive-integer String reads as an
> Integer, anything else as a String (so `:summary` is `"summary"`, and `0` is `"0"`).
> Two handovers are the same Effect exactly when the ledger would elide the second.
> Because `unique_by:` discriminators are not held to the instance grammar, an
> Effect's instance is not either; one containing `[` or `]` is addressed with the
> two-argument form, never the written one. An Effect's name keeps the grammar.

### Where instances appear

Instances appear in the bench journal and in exception messages. Telemetry and the
sweep carry names only. A domain that cares about which record a run touched
already logs its own domain objects, and need instances would add noise to that,
not signal.

### Provisions and precedence

`provide(:summary) { … }` answers every instance, and
`provide(:summary, anns_id) { … }` answers one. Scope decides first, as
today: example over travelog over group over standing answers. Within a scope, an
address beats a bare name. The bench's per-name `Provisions` memo becomes per
address, so a per-instance provision can shadow a name-level one.

## Consequences

- **Specs name the read they mean.** "Ann's cover image read fails" is
  `fail_at(:summary, anns_episode.episode_retrieval_id, with: Timeout::Error)`,
  not a closure counter, and "Bob's cover image was not asked about again after the snag"
  is `have_needed(:summary, bobs_id).once`.
- **Time and randomness become seams.** A cop forbids `Time.current`, `Time.now` and
  `Journeys.clock` inside journey classes, and constructor-injected clocks become
  `need_fresh(:now)`.

  > **Amended 2026-10-20:** the cop is to exempt `Time` and randomness inside the block where a need's default is written, and forbid them elsewhere in a journey class. See [ADR-0040](0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md).

  > **Amended 2026-10-21:** a journey takes no clock in its constructor. The instant a run measures from is a `:time_measured_from` held by a method, and each stamp is a need asked by the stage that writes it; both share `:now`'s default. See [ADR-0040](0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md).

  > **Amended 2026-10-21:** a row's own timestamps are seams too: a stage reads `time_run_started`, a declared need, never `journey_lodging.lodged_at`. See [ADR-0040](0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md) §1.
- **ADR-0005 is amended.** A need read once per stage attempt replaces "re-resolves
  on every read" as the rule, and the live-read case is served by retries being new
  attempts.
- **ADR-0006's `unique_by:` becomes the enactment side of one concept**, unchanged in
  behaviour.
- **ADR-0012 and ADR-0018 are extended, not overturned.** Repeated questions get
  real names from the journey. The one place the framework mints, fresh needs, is a
  place where no stable identity is wanted: the minted instance addresses nothing
  durable, and it is still asked through the provisioner.
- **About 15–20 framework and bench files move from Symbol keys to `Address`**: the
  provisioner rungs, `Provisions` and `Registry` memos, the journal's `by_key`,
  chart reads, and travelog provisions. A
  coercion in one place keeps the accepted spellings from multiplying.
- **Recorded in `questions.md`, not decided:**
  - *Once per lifetime*, via a durable ledger of answered addresses mirroring the
    enacted ledger. It would fix the double charge structurally, but most interesting answers
    (completion text) cannot persist ([ADR-0008](0008-snapshots.md)), so the rule
    would need an exemption for nearly every need it was meant for.

    > **Amended 2026-10-21:** settled split. A need stays once per attempt, and
    > `transact` is the once-per-lifetime ask, for an effect whose answer is small
    > enough to record and never episode-derived. See
    > [ADR-0041](0041-enactments-are-one-way.md).
  - *An optional framework `Journeys::StandardNeeds` module*, for applications that
    would rather include `:now` and `:random` than declare them.

    > **Amended 2026-10-21:** settled against. The framework ships no names ([ADR-0040](0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md) §2).

  - *Whether per-call excursions take instances*. ADR-0012's "`artwork_check(a)` and
    `artwork_check(b)` are two children and one `provide` cannot stand for both" is
    the same problem, and an address is the obvious answer.
- `:now` and `:random` are declared in the application module.

    > **Amended 2026-10-21:** `:now` is declared in the application module; randomness follows [ADR-0040](0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md)'s named-need rule.
