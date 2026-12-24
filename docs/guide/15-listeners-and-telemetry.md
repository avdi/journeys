# 15. Listeners and telemetry: observation

A listener is any callable — `listener.call(event, journey, **payload)` — notified
after the fact at boundaries and resolution/enactment moments. **Listeners
describe; they never decide**
([ADR-0011](../adr/0011-listeners-describe-never-decide.md)): the registers are the
journey's own account, a listener's return value is discarded, and nothing a
listener does can change what the journey says happened.

## Events

| Event | Payload | Fires |
|---|---|---|
| `:stage_started` | `stage:` | before a stage body runs |
| `:stage_committed` | `stage:` | a stage completed (also for `:finished`) |
| `:stage_snagged` | `stage:`, `error:` | a stage snagged |
| `:stage_waiting` | `stage:`, `wait:` | a stage parked waiting; the `TelemetryListener` renders the `Wait` as `waiting_for:`/`wake_at:` at `:info`, since a wait is not a warning. `waiting_for:` is redacted by default — a description reads the matcher, so a wait for mail from one correspondent names them, and a subscriber's store is one no purge reaches |
| `:journey_failed` / `:journey_abandoned` / `:journey_finished` | `stage:, error:` / `reason:, stage:` / — | terminal moments |
| `:need_resolved` | `need:` (the name), `address:` (the `Need` asked; for a fresh need, the minted instance, which no listener logs; see [chapter 4](04-needs.md#fresh-needs-every-ask-is-a-new-question); not the excursion events' `address:`), `provided:`, `via:`, `inline:`, and `attempt_ask_count:` (how many times the running stage attempt has now asked that address; present only inside an attempt) | provisioner vs default, distinguished, and which rung answered |
| `:effect_enacted` / `:effect_elided` | `effect:`, `args:`, `kwargs:` (live, and emitted by no mapped telemetry — see below), and `touched:` (with `unpictured:` when it could not look) when a listener watches actions / `effect:`, `discriminator:` | a handover ran / a `unique_by:` repeat was skipped, on purpose |
| `:transact_replayed` | `effect:`, `discriminator:` — never the answer | a `transact` returned the answer its ledger recorded, without handing the effect over again ([chapter 5](05-enactments.md#declaring-and-asking-a-transact)) |
| `:excursion_started` / `:excursion_ended` | `child:`, `address:`, `args:`, `kwargs:` — the class form's construction arguments, live, and nil for the other forms / `child:`, `address:` | around a sub-journey drive |
| `:excursion_rejoined` | `child:`, `address:` | redriving a slot's own child (snagged or still on wait) instead of `:excursion_started` — the child continued, it did not begin again; `:excursion_ended` still follows if this redrive is the one that concludes it |
| `:mail_posted` / `:mail_received` / `:mail_awaited` / `:mail_unclaimed` | names and classes, never content | the courier's moments |

A walk is the `stage_committed`/`stage_snagged` pair: subscribe to both and you
see every stage attempted, in order, whatever the outcome.

`journey_abandoned`'s `stage:` is dual: for a mid-stage `abandon!` on itself it
names the stage that was running, same as `journey_failed`'s; for one declared
from outside flight it names the stage that would have run next, since
nothing was in progress to name. A listener joining the two events' `stage:`
under one field for "cost per ending, by stage" should mind the difference —
an outside-flight abandonment's stage never ran.

## A payload is live

An `effect_enacted` payload's `args:`/`kwargs:` are the very objects the enactor
received, and an `excursion_started` payload carries a class-form child's construction
arguments the same way. The manifest a spec reads files a copy of the same handover
([chapter 16](16-testing.md)); a notification hands over the journey's own.

`touched:` is the exception, and only names. A listener that answers `watches_actions?`
truthily asks every handover to watch the action it runs, and `effect_enacted` then
carries the sorted names of the members, fields and ivars that action wrote, an empty
list for an action that wrote nothing or never ran, and `unpictured:`, the class name of what
stopped it, when the journey could not be pictured. Watching costs two pictures of the
journey per action, each running every member's capture hooks, so nothing in production
asks for it; the `effect_wrote_state` diagnostic does
([ADR-0041](../adr/0041-enactments-are-one-way.md)).

So a listener reads a payload **during** the event, and reads names out of it. It never
mutates one — the journey is still holding what it handed over — and never keeps one
past the event, where a stage that goes on writing to what it enacted rewrites what the
listener holds. It never logs, persists, or forwards one either: a handover in
Podhost carries a transcript, an audio file, or a note derived from one, which is why the
quarantine report below names rather than hands over. What a listener keeps is the
effect name, or the identifier the payload was keyed on — never the payload. The bench's
journal is the one listener that holds a payload longer, and it holds it for the length
of one example ([chapter 16](16-testing.md)).

The filed copy is the manifest's, and the harness pays for it: filing the stream too
would mean a copy at every production handover, and a telemetry mapping added for one
of these events names the keys it emits — an effect name, never a payload value.

`need_resolved`'s `address:` is the same kind of value. Its instance is whatever
the journey asked by, which is a domain id such as an episode's download id
([chapter 4](04-needs.md#asking-the-same-question-more-than-once)), so a listener
reads it during the event and never logs, serializes, or forwards it; `need:`
is the name to keep. An Integer instance must be a domain id, never content: a
diagnostic's message prints it as written. The `TelemetryListener` maps no need event and the
journey sweep records names only, so no framework sink emits an instance.

## Wiring

Three scopes, **all additive**, read live on every notification — attaching one
never silences another:

```ruby
Journey.ambient_outfit.listeners << auditor       # the outfit scope (shared by reference)
run.journey_listeners << my_listener              # this journey
run.traverse(listeners: [debug_listener])         # this drive
```

**A broken listener costs a counted incident and nothing else.** Every observer is
notified through a quarantine, so its defect reaches neither the run nor the observers
behind it — it is reported and counted, and the walk goes on:

```ruby
run.journey_listeners << ->(*) { raise "listener bug" }
run.traverse!          # succeeds; the failure is reported once per notification
```

One listener is not an observer. The **scribe** writes the run down — the persistence
listener a durable journey hands to its audience — and it is notified ahead of
every observer, so a boundary is durable before anyone is told about it. Its failure
is the run's: a `StoreError` passes through unwrapped, and any other exception becomes
a `ListenerError` (a `StageError`), so a stage rescue can never mistake a broken
reader for a snag. A refused write ends the notification too, so no observer is told a
stage committed that the row denies; the store failure is counted where it is answered,
on `JourneyJob`'s retry path ([chapter 14](14-snapshots-and-persistence.md)).

Before 2026-09 the scribe rode the journey's own listener scope, so
`journey_listeners` included it and every ambient listener was notified ahead of it;
it is `journey_audience.scribe` now, and the list holds only what a host appended.

A host wraps listeners itself only for the half isolation cannot answer — a listener
that hangs rather than raises:

```ruby
Podhost.quarantine(listeners, within: 0.5)   # cap the hang
```

What a quarantine may swallow is one list, `Journey::Quarantinable`, and the question
it settles is *was this process asked to stop*. Everything a listener can break on by
itself is inside: a `StandardError`, a `ScriptError`, and the `SystemStackError` of a
listener that re-enters itself. Outside are a signal, a `SystemExit`, a worker's
shutdown, and anything a host raises out of `Exception` directly to keep it
unswallowable — plus the `StageError` family, since a strict posture's `Complaint` and
the test step cap are raises that are the point. One of those raised by an observer
stops the notification where it was raised, and the observers behind it in that scope
are not told.

What rides *around* the failure is names, not objects: `journey:` is
`journey_reference` — the join key (`journey:`, and for a `PersistedRun`
`journey_id:`) plus the cursor — and `listener:` is the listener's class and source
location. The event's own `stage:` rides alongside, because after a commit the cursor
already names the successor. The payload never goes, since an `effect_enacted`
payload carries what a stage handed over.

The exception itself does go, so a tracker has a backtrace to group on — and it is
the one object that does, arriving per event rather than once per run. Three things
ride with it that the payload rule does not cover, all of them the host's to settle
at the tracker: the message, which is prose the framework did not write from code that
was just handed a payload; the raising frame's locals, where the tracker captures
them, which at `effect_enacted` *is* the payload; and the exception's own ivars — a
`ListenerError` holds the listener, and for the scribe that is a store holding the
run.

Every class in that report is spelled by `Journey.class_label`, which promises a
non-empty String that is the same in every process and never a memory address —
an anonymous class answers with its family and the site its body was written at
(`anonymous Journeys::Journey@item_interpretation.rb:14`). It is a grouping
key, not a constant: do not `constantize` it. A subscriber wanting the type that
resolves on the way back reads the stored class name the launch strategy and the
sweep use.

The run carries on, so the failure is also counted: the first failure of a given
listener and error class is a `journey.listener_quarantined` warning naming the
`error_class:`, `event:`, `stage:`, `listener:`, and the run's join key — the
class, never the message, which could quote what the listener was handed. So the
incident and the run's event trail carry the same identity, and an operator
holding either can pull the other. The count is emitted before the report and
survives a host swapping its `error_reporter`.

A listener still failing the same way does not warn again on every event: the
throttle behind `QuarantinedListener` tallies repeats silently and releases one
summary every 100th repeat, or whatever is left when the process exits, carrying
`suppressed:` — the count skipped since the last warning. The total a listener has
actually failed is `1 + suppressed`, not the number of `journey.listener_quarantined`
events a run emits.

A durable run that ends on a Symbol nobody registered (`Podhost.abandonment_reasons`)
is counted the same way: once its ending is saved, a
`journey.unregistered_abandonment_reason` warning names the run by its join key,
never the Symbol, which could have been built from anything.

Override `journey_identity` on your own concretization to add what only it knows,
the way `PersistedRun` adds `journey_id:` — registers, never members. It
is the override with the widest reach: the value rides every event and span the
run emits, the report above, and the exception messages `Journey.run_label`
builds, which reach an error tracker no purge can clear.

So `Journey.identity_of` reads it rather than trusting it. It takes the class
from the class, bounds the id to something that looks like an identifier, and
rebuilds the pair — a raise, a stray key or a sentence where an id belongs costs
the id, never the event. The quarantine guards the same hook the same way.

(Before 2026-09 a concretization overrode `journey_reference`, and the row id
was spelled `id:`. `journey_reference` is now derived, so an override left on it
still reads correctly but reaches no event.)

## Telemetry

`Journey::TelemetryListener` is installed ambiently at boot and produces the
`journey.*` machinery telemetry — **journeys never emit those inline**; a stage body
emits only its own domain events (`emit("episode_import.started", …)`).

| Event | Level | Payload |
|---|---|---|
| `journey.stage_completed` | `:debug` | `stage:` |
| `journey.finished` | `:info` | — |
| `journey.errored` | `:warn` | `stage:`, and `exception:`/`handled:` for an Exception or `error:` for a plain value |
| `journey.waiting` | `:info` | `stage:`, `waiting_for:` (redacted by default), `wake_at:` |
| `journey.failed` | by `family:` | `stage:`, `family:`, and `reason:` for a registered reason |
| `journey.abandoned` | by `family:` | `family:`, and `reason:` for a registered reason — no `stage:`, since `abandon!` (e.g. a purge, a cancellation, the archive sweep) is callable on a journey nobody is stepping |

`journey.failed` and `journey.abandoned` share the family lookup
(`Journey.family_of`): `:info` for `client`/`cancelled`, `:warn` for
`transient`, `:error` for `defect`. Together they answer "cost per ending, by
reason" from one pair of event names — a `fail!`/`fail_on` ending on one, an
`abandon!` ending on the other. Count endings from that pair alone:
`journey.retries_exhausted` and `journey.launch_refused` are diagnostics
emitted beside an abandonment, not counts of it, so summing them with the
pair double-counts. A run a purge or cancellation
ends by column write because its row cannot be loaded (`ColumnEnding`) is
durably ended but emits neither event.

Two attributes, two questions, on every event either road produces:

| Attribute | Answers |
|---|---|
| `source:` | the class that emitted the event, spelled by `Journey.class_label` |
| `journey:` / `journey_id:` | the run the event is about — the join key |
| `root_journey:` / `root_journey_id:` | the run whose drive caused the event — the root's join key |

They are different questions, so they often differ: a `journey.*` event's
`source:` is this listener, and `retention_sweep.run_ended_by_column` is emitted
by the sweep about the row it could not load. A count names the counter —
`retention_sweep.runs_ended_by_column` carries the sweep's own key — so an alert is
joined to the rows it counted through their ids, not through the key.

The root is the first journey whose stage is running on the fiber
([ADR-0032](../adr/0032-the-root-of-a-drive-is-named-on-every-event-it-causes.md)),
so a child's events, a bare-traversed journey's events and the run's own all
name the same one: `root_journey_id = <run id>` selects everything a run
caused. `root_journey_id` appears once the root has a row. A caller naming a
root names it whole, as it does a run.

An emitter reporting about another run passes
`**Journey.identity_of(other_run)`, which wins over the key its own `emit`
would have stamped. The whole shape, never half of it: a bare `journey:` would
be paired with this run's `journey_id:` and name a run that does not exist.

Configure the listener by what *not* to say: `muted_stages:`, `redacted_keys:` (default
`[:error]` — a plain error value may carry transcript content; `exception:` is never
elided, backtraces need it), `level_threshold:`. The adapter is injected at
construction; the class never reaches for the facade.

**Diagnostics are listeners too** — a warning is an observation with an opinion.
The rule of the family: warn, never raise; a strict bundle may raise in test, where
a raise is the point (the step-cap listener is the shipped example — default 100
stage attempts per spec, `StepCapExceeded` carrying the log's tail).

A diagnostic reports a `Diagnostics::Finding`, not a string. It carries four names and
the `message` a person reads: `diagnostic`, the `journey` class label, `stage`, and
`subject`. `subject` is the need or effect name when the class declares it, and
`:undeclared` otherwise. Its `to_s` is the message. A host's
`Diagnostics.report = ->(finding) { … }` gets the whole value. The four names are the
finding's fingerprint, `finding.key`, and none of them is ever an instance. That is
what lets production wear diagnostics without being flooded
([ADR-0043](../adr/0043-production-diagnostics-are-tallied-not-silent.md)):

```ruby
Journey.default_diagnostics = :guarded   # at boot
```

`:guarded` wears the diagnostics whose whole cost is an event handler, in `:tally`
mode. The first occurrence of a fingerprint reports in full. After that, the 10th,
100th, 1,000th and so on report with how many went unreported in between
(`… (8 more since last report)`), and whatever is still pending at exit is warned by
fingerprint. A re-ask inside a 100-item loop, run 10,000 times, reports five times,
because each run's instance never enters the fingerprint. `effect_wrote_state` (two
pictures per action) and `step_cap` (a count that would span the process) are not
worn.

Flow-changing behavior is never a listener — that's a guide
([chapter 8](08-guides.md)).

## How it's tested

A listener is a lambda and a list; nothing needs framework help:

```ruby
it "announces the walk in order" do
  events = []
  run.traverse(listeners: [->(event, _journey, **payload) { events << [event, payload[:stage]] }])

  expect(events).to include([:stage_committed, :fetch_audio], [:stage_committed, :transcribe])
end

it "elision is observable, not silent" do
  events = []
  run.traverse(listeners: [->(event, *, **) { events << event }])
  expect(events).to include(:effect_elided)
end
```

## Pitfalls

| You wrote | Instead |
|---|---|
| `emit("journey.…")` from a stage body | The ambient `TelemetryListener` already covers machinery lifecycle; emit only domain events |
| A listener mutating the journey or deciding flow | Listeners read; guides decide |
| Stashing an `effect_enacted` payload to read after the walk | The payload is live — keep the effect name, never the payload |
| Logging or reporting an `effect_enacted` payload | It is what a stage handed the world: a transcript, an audio file, a note. Name the effect |
| A listener rescuing itself so it cannot break the run | Isolation is already the machinery's; a rescue that reports nothing loses the incident the quarantine would have counted |
| Ordering listeners so the important one runs first | Order decides nothing about what survives; the write the run depends on is the scribe's, ahead of every observer |
| Replacing the listener list to add one | Scopes are additive — append |
| A diagnostic that raises in production | Diagnostics warn; strict raises belong in test; production tallies (`:guarded`) |
| A diagnostic keying its finding on an address instance or a run-time name | Pass `need:` or `effect:` to `Finding.of`; only a declared name becomes `subject`, and the rest appears in the message only |
