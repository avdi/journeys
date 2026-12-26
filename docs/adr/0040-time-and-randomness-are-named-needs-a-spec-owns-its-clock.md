# ADR-0040 — Time and randomness are named needs; a spec owns its clock

**Status:** accepted

## Context

[ADR-0038](0038-instance-identity-and-freshness.md) made time and randomness seams:
a journey asks a need instead of calling `Time.current`. That left three questions
open.

1. **What goes in the default?** ADR-0038's example reads `Journeys.clock.call`, and
   `AccountPurge` stamps with `need(:subscription_anonymized_at) { journey_concierge.now }`.
   Both put framework machinery inside a block whose job is to hold the code a
   non-journey implementation would have written. The concierge schedules waits
   ([ADR-0020](0020-waits.md)); it is not the domain's clock.
2. **Where does a spec's time come from?** `TestConcierge` and `VirtualClock` start
   at `Journeys.clock.call`, the process's time. A time need answered from the
   concierge in an isolated spec therefore reads a clock the spec never set.
3. **How do a spec's instants and a journey's wakes agree?** A spec that parks a
   journey until `t + 5.minutes`, moves time, and checks what the journey stamped
   on waking needs both to read the same clock. Rails' `travel_to` moves the
   process clock, the concierge's virtual clock moves with `elapse`, and nothing
   tied them together or kept them apart on purpose.

## Decision

**Time and randomness are facts like any other. A journey names each one, its
default holds plain code, and a spec states every answer from a clock the spec
owns.**

Sections 1–7 are the decided design, and all of it exists: `elapse`,
`provide(:x, n) { … }`, `default_of:`/`same_as:`, the cop changes, `clock`, the fixed
epoch, the group-level refusal of `:clock`, `provide_fresh`, `ticks` and their
refusals, the bench's binding of `Journeys.clock`, `Journey/TravelInJourneyExample`,
and the bench's refusal of travel helpers.

> **Amended 2026-10-22:** `clock: :process` is withdrawn. A journey example never
> moves process time (§5, §6).

### 1. A need's default holds what non-journey code would write

```ruby
module Journeys::Journeying
  need(:now, fresh: true) { Time.current }
end

class NoteArchiveSweep
  need(:time_swept_at, fresh: true) { Time.current }
end

class ShowNoteShuffle
  need(:shuffle_seed) { Random.new_seed }
end
```

- **A default never mentions the concierge**, the outfit, or any other part of
  the framework's internals, except a journey's own lodging (`journey_lodging`),
  the framework's protocol for reading its own row, such as its birth
  (`lodged_at`); `Journey/ConciergeInDefault` does not flag it. `Time.current` and
  `Random.new_seed` are the fetch
  [ADR-0037](0037-needs-are-facts-companions-are-how-they-are-answered.md) asks a
  default to be.
- **The concierge schedules waits and nothing else.** Its `now` answers "is this
  wake due?". A journey that wants the time asks a need.
- **A time need's name says it is a time.** `:time_swept_at` tells the reader the
  ask returns an instant; `:swept_at` reads like a flag.
- **A value that must survive a resume is a snapshot member.** A need is asked
  again when a run resumes (ADR-0037), so a `:shuffle_seed` held in an ivar would
  draw a new seed after a crash.
- **A companion's default never reads the time to fix a value into its
  collaborator.** What the collaborator reads inside its own code is its own
  business, and handing it a clock (`clock: Time`) fixes nothing. A time-derived
  value the journey decides, such as a cutoff, is a need passed on each call.
- **A stage never reads its row's timestamps.** `created_at`, `updated_at` and
  `lodged_at` are facts, and a fact is a need, asked by the stage that uses it:
  `need(:time_run_started, as: Time) { journey_lodging.lodged_at }`.
  `Journey/ImplicitWorld` flags those reads outside a need's default, on any
  receiver: `.lodged_at` is built in, and an application configures its
  persistence layer's under `RowStamps`. The cop's doc says how to hold a
  collaborator's row read in `Held`.

> **Amended 2026-10-21:** prefer a named need that is not fresh. A stamp is asked
> by the stage that writes it; the instant a run measures from is asked by the
> first stage that needs it and held by a method that wraps it, and a resumed run
> asks it again.
> `need_fresh` is for a question one attempt asks more than
> once, such as a poll in a loop. The examples in this ADR read, in the code:
>
> ```ruby
> module Journeys::Journeying
>   need(:now, fresh: true, as: Time) { Time.current }
> end
>
> class NoteArchiveSweep
>   need(:time_measured_from, as: Time, default_of: :now)
>   need(:time_swept_at, as: Time, default_of: :now)
> end
>
> class AccountPurge
>   need(:time_subscription_anonymized_at, as: Time, default_of: :now)
> end
> ```
>
> §3's `:time_swept_at` is that declaration, and §4's `:time_subscription_anonymized` is
> `:time_subscription_anonymized_at`.

> **Amended 2026-10-21:** two bullets above. The first now lets a default read its
> own row's lodging, `journey_lodging.lodged_at`. The last is new: a stage never
> reads a row's timestamps, and asks each as a need, by the stage that uses it.

### 2. No need name is special

- **The framework ships no names, and the bench answers no name unasked.** `:now`
  is an application's word, like `:user`. An application declares it in its own
  module (ADR-0037), and nothing in the bench or its configuration answers it.
- **An unprovided time need fails loudly in an isolated spec.** It reaches a
  stand-in, and the failure says which `provide` to write:

  ```ruby
  provide(:now) { t }      # answers :now only; :time_swept_at is another name
  retrace
  # => need :time_swept_at was answered by a stand-in. A Time need in an isolated
  #    spec is stated by the spec: provide(:time_swept_at) { … }
  ```

- **An integrated scout runs the default**, as
  [ADR-0028](0028-a-starting-state-is-earned-by-walking.md) lays out, and a time
  need's default reads process time. A journey example provides its time needs;
  a default's own reading is proven in a non-journey group, with `need_default`
  (§5).

### 3. A need may share another need's default code, never its answer

```ruby
class NoteArchiveSweep
  need(:time_swept_at, fresh: true, default_of: :now)   # or the alias: same_as: :now
end
```

- **`default_of:` copies the named need's declared default block.** The asking
  journey runs that block as `:time_swept_at`'s own default. It never asks `:now`,
  so ADR-0037's "a default never asks another need" holds.
- **Each name is answered on its own.** `provide(:now) { t }` does not answer
  `:time_swept_at`.
- **Freshness is declared per name.** `default_of:` shares the block, not `fresh:`
  or `as:`.
- **It is checked at the class's first drive**, beside the charter checks, so the
  order of `include` and `need` lines does not matter. A missing name, a named need
  with no block, and a cycle each raise. A chain resolves to the last block in it.
- **A shared default must fit the asking need's address.** Arity is read from the
  source block: one taking `|id|` is shared only onto an instanced or fresh need,
  since a bare ask has no instance to hand it.
- **`same_as:` is an alias for `default_of:`.**
- **A reader traces by symbol:** `:time_swept_at` → `default_of: :now` → the
  application module's `need(:now)` → `Time.current`.

> **Amended 2026-10-21:** the real `:time_swept_at` is not fresh and is asked by
> its stage; see the amendment to §1. A need declared `default_of:` has no block of
> its own to prove. The sweep credits its read through its root source, when that
> source is a need the class declares, and lists it as `shared_default` inventory
> rather than an `unopened_read`. `:now`'s block is proven outside the bench by
> `journeying_spec`'s "the time" examples, beside pins that each sharer
> `shares: :now`. The first-drive check resolves every chain a class declares, so a
> sharer needs no trial of its own. Only a source with a block of its own credits its
> sharers: a root answered by `name!` or a provision has no block to prove, so a
> sharer's read stays an `unopened_read`.

### 4. A generator answers fresh needs only

A need that is not fresh is asked once per address in a journey (ADR-0038), so a
generator for it answers a question that is never asked twice.

```ruby
provide_fresh(:time_checked) { clock.now }                          # reads clock.now at each ask
provide_fresh(:time_checked, &ticks(from: t, every: 5.minutes))     # t, t + 5m, t + 10m, …
provide_fresh(:time_checked) {|n| t + (n * 60) }                    # the minted instance, when the block asks for it

provide_fresh(:time_subscription_anonymized) { clock.now }
# => ArgumentError: :time_subscription_anonymized on AccountPurge is asked once per
#    address; provide one value: provide(:time_subscription_anonymized) { t }
```

- **`provide_fresh` takes a block** and runs it once per fresh ask. Like a
  declared default (ADR-0038), it receives the minted instance only if its arity
  asks for it.
- **`ticks(from:, every:)`** returns such a block, for a monotonic series.
- **It is refused on a need not declared fresh**, whether the need is declared on
  the class or asked inline.
- **The series counts per scout and per name**, like ADR-0038's minted instances:
  across the tree wearing the scout's outfit, and on through
  `crash_in(...).resume`. A retry asks anew, so it takes the next tick and shifts
  every later `n`.
- **`provide(:x, n) { … }`** still pins the nth fresh ask.

> **Amended 2026-10-21:** at the ask, the refusal reads the address. `provide_fresh`
> answers an ask whose address is minted (`Need#minted?`, ADR-0038) and refuses every
> other with `TestBench::ProvisionRefused`, naming `provide(:x, n) { … }`. The bench
> consults no minter and no journey, so an inline `need(:x, n)` that names an instance
> the minter also handed out is refused, not answered as fresh, and the generator runs
> under any minter the outfit wears.

> **Amended 2026-10-21:** no stamp in the code is fresh now, so none takes a generator; the rule stands for a need asked more than once. See the amendment to §1.

### 5. A spec has one clock

Every journey example has a clock, `clock`. The scout's concierge holds it, so
every journey wearing that concierge judges its wakes by the instant the spec's
`clock.now` reads.

```ruby
it "asks the time again when it wakes" do
  elapse(to: t)
  provide_fresh(:time_checked) { clock.now }
  run = retrace(to: :poll)
  expect(run).to be_waiting_until(t + 5.minutes)

  elapse(5.minutes)
  run.continue
  expect(run).to have_needed(:time_checked, 2).with_value(t + 5.minutes)
end
```

- **Virtual by default, starting at `Time.utc(2000, 1, 1)`.** A logic spec that
  starts from an entropic instant tests two things by accident, and a plainly fake
  start shows at once when a spec forgot to set it. A spec that cares says
  `elapse(to: t)`. The epoch is a plain `Time`, since `lib/journey` is Rails-free;
  zone-sensitive logic gets its instant from the spec.
- **`elapse` is the one verb for "time passes".** `elapse(5.minutes)` and
  `elapse(to: t)` move the spec's clock, whichever clock that is.
- **Keeping the two clocks in step is the easy path.** A spec gets a time from the
  clock only by naming `clock`. Stepping out of line is still possible on purpose,
  such as `provide(:time_checked, 2) { t }` to test a wake that sees a stale
  instant.
- **A child wearing its own concierge has its own clock.** `elapse` does not move
  it, and a detached run on a job or fiber outfit waits on that outfit's clock.
- **Process time belongs to a non-journey spec.** A claim that needs a row's real
  timestamp, a collaborator's own clock, or a sweep driven for real is a
  `type: :model` claim. There the real concierge, every `:now` default and
  ActiveRecord all read `Time.current`, so `travel_to`, `freeze_time` and the
  application's wrappers over them move one clock. `need_default` proves a need's
  default by itself there. An integrated scout in a journey example runs real
  defaults, and it never moves process time. A journey example that needs a row
  the real default will find states the instant it measures from, relative to
  that row.

> **Amended 2026-10-21:** the bench binds `Journeys.clock` to the example's clock. The
> framework's stamps (`ended_at`, `enacted_at`, a reconciliation summary's `ended_at`) read
> `Journeys.now`, and so follow `elapse`. So do the memory haven's stamps and
> `wake_at`, which read the concierge's clock. A child wearing its own concierge
> waits on its own clock, while its row stamps still follow the example's. Only
> ActiveRecord's own `created_at`/`updated_at` read process time.

### 6. A journey example never touches the process clock

A journey example never calls `travel_to`, `travel` or `freeze_time`, or an
application's wrapper over them, whatever its scouts' mode. Nor does it rebind the
framework's clock with `Journeys.clocked`, which would stop `elapse` moving the
framework's stamps. It states a time need with `provide` or `provide_fresh`, and
moves its clock with `elapse`. There is no exemption.

- **`Journey/TravelInJourneyExample`** flags those calls lexically, anywhere under
  an example group or example whose metadata carries `type: :journey`. It cannot
  see a group whose metadata a helper supplies, or examples shared from another
  file.
- **The bench refuses the travel helpers at runtime** in every example of a group
  carrying `type: :journey`, so a wrapper the cop cannot follow is refused at the
  `travel_to` it makes. The refusal reaches a group's examples, not an example that
  alone carries the type; the cop covers that one.

> **Amended 2026-10-23:** no example of any type leaves `Journeys.clock=` unrestored.
> The assignment sets the process-wide seed, so it reaches every later example in
> the process, and in a journey example it is outranked by the bench's binding.
> **`Journey/ProcessClockAssignmentInSpec`** flags it in any spec file unless an
> enclosing group's `around` hook, or an `ensure` around it, restores it from a
> capture of `Journeys.process_clock`. `Journey/TravelInJourneyExample` stays
> confined to journey examples, whose harm is theirs alone.

### 7. Domain specs never name the bench

The bench is test machinery. A spec about a journey says `provide`, `provide_fresh`,
`clock` and `elapse`, and never the word `bench`. Registering
adapters and standing fakes is spec-support code. The rule is for domain specs;
the bench's own specs and support files name it freely.

## Consequences

- **A need's block reads like plain Ruby.** `Journey/ImplicitWorld` exempts
  `Time` and randomness inside the block where a need's default is written, as it
  exempts Globals there. They stay forbidden everywhere else in a journey
  class, including a companion default that reads the time; a companion default
  that only hands its collaborator a clock is allowed.
- **The test clock starts at the epoch**, not at `Journeys.clock.call`, for
  `VirtualClock`, `TestConcierge` and `TestFiberConcierge`.
- **The concierge's `now` is a scheduling clock.** Only a concierge that persists
  nothing may answer monotonic readings, such as an in-process backoff. A wake that
  resolves to a persisted `wake_at` reads wall time.
- **Isolation and integration stay apart by group type.** A journey example moves
  one clock, the spec's, which the framework's stamps and its wakes read. Its real
  defaults and ActiveRecord's own stamps may still read process time, but nothing
  in it moves that clock. A model example moves the process's clock and no other.
- **Randomness follows the same rules.** A seed or a roll is a named need with a
  plain default (`Random.new_seed`), answered by the spec.

> **Amended 2026-10-22:** a draw is named for what it chooses and asked by the
> stage that uses it, with the plain call as its default:
> `need(:picked_candidate) { candidates.sample }`. A spec provides the
> draw, and an integrated walk draws from the process, as it reads process time.
> `Journey/ImplicitWorld` reports a draw anywhere in a journey class except a
> need's or a companion's default; a `random:` argument does not excuse one.
> Declaring a generator companion is not reported, and is not the pattern. A seed is
> a draw too, named for what it seeds, as §1's `:shuffle_seed` is.

> **Amended 2026-10-21:** the framework stamps through one seam. `Journeys.now` is
> `Journeys.clock.call`, and every stamp the framework writes reads it.
> `Journeys.clocked` layers a clock over the process-wide one for a block,
> fiber-locally, which is how a spec binds its own.
