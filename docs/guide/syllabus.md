# Syllabus

What the guide demonstrates, and the order it teaches it in. Each row names the
feature, the place in the demo app (Smallpress, a print-on-demand zine shop)
that shows it, and the chapter that teaches it.

The guide has three parts:

- **From-scratch track** (`from-scratch/`): build the app with journeys from
  the first commit. This is the recommended start.
- **Refactoring track** (`refactoring/`): the alternative, for a reader who
  has an existing app of ActiveRecord models and service objects to convert.
  Start from the same app built that way, and move each process to a journey.
- **Advanced track** (`advanced/`): both tracks arrive at the same code, and
  the guide continues from there in one stream.

A reader starts with the from-scratch track, or reads the refactoring track
in its place, and then reads the advanced track.

## Part 1: core features (both tracks)

| # | Feature | What to show | Smallpress example |
|---|---|---|---|
| 1 | A journey and its stages | `include Journeys::Journey`; the app's own module; `stage def`; the itinerary; `embark` and `arrive`; private stages; readers over finished work; naming a journey as a noun | `Fulfillment`: charge, print, ship, notify |
| 2 | Driving | `traverse`, `traverse!`, `continue`; `to:` and `through:`; a journey returns itself | a controller and a console session drive `Fulfillment` |
| 3 | Asking where a run is | `at?`, `past?`, `ahead_of?`, generated `past_print?`; `started?`, `finished?`, `succeeded?`, `over?` | the order status page |
| 4 | Outcomes | a raised error is a snag; `error!`; `fail!`; `fail_on Class, reason:`; `snagged?`, `failed?`; `abandon!`; `StageError` is misuse | a gateway timeout snags; a declined card fails; a customer cancels |
| 5 | Needs | inline `need(:x) { }`; class macro; `need def x!`; the `@` form; per-item `need(:x, id)`; `need_fresh`; `default_of:`; naming time and randomness | the print quote; the vendor picked at random; `:now` |
| 6 | Companions | `companion(:x) { }`; `optional:`; declared surface (`queries:`, `commands:`, `transactions:`) | payment gateway, print vendor, carrier |
| 7 | Enactments | `enact def x!`; the generated bangless method; `unique_by:`; `given:`; `guaranteed:`; `docket`; `stage enact def`; the `enacted` ledger and `enacted?`; the one-way action rules | send the confirmation email; release stock |
| 8 | Transacts | `transact def x!`, `to:`; receipts; when a need is enough | charge the card; buy the shipping label |
| 9 | The test bench | `type: :journey`; `given`, `provide`, `accompany`; `have_enacted`; `be_snagged`, `be_at_x`; travelogs, checkpoints, `retrace`; `type: :model` for what must really happen | `Fulfillment` specs with no mocks |
| 10 | Snapshots | `snapshot :member`; codecs; `persist: false` and the divert-back guard | `@charge_id`, `@print_job_id` |
| 11 | Durable journeys | `Journeys::Durable`; `field`; havens; the ActiveRecord haven and its record class; `launch`; `find`; `JourneyJob` | `Fulfillment` survives a deploy |
| 12 | Waiting | `wait for:`, `wait until:`; `waiting?`; the anchor rule; the concierge; a job booked for the wake; `elapse` in specs | poll the print vendor every 30 seconds |
| 13 | Redirects and diversions | `stage :name` inside a stage; `diversion def` | the poll loop |
| 14 | Excursions | `excurse(Klass, ...)`; the `excursion` macro and its ladder; providing a whole child in a spec | `PrintRun` as a child of `Fulfillment` |

The two tracks cover the same rows. The from-scratch track follows the table;
the refactoring track orders them by what the legacy code forces first.

## Part 2: advanced features (one stream)

| # | Feature | What to show | Smallpress example |
|---|---|---|---|
| 15 | Condition handling | `ChildFailed`; `on_error: :return`; `Trouble`; the default ladder | a print vendor refuses the job; fall back to a second vendor |
| 16 | Guides | `retries:`; what is retried and what is not; writing a guide | retry the label purchase with backoff |
| 17 | Detachments | `detach`, `rejoin`; `Muster`; `snapshot` across the interval | one `PrintRun` per zine in a multi-title order |
| 18 | Outfits and concurrency | deriving an outfit; per-drive kit; the fiber outfit; the same stage bodies under either | five print runs wait abreast |
| 19 | Mail | handles; `post`; `receive`; `matching:`; who claims what | print runs report progress to the packing desk |
| 20 | Relays | `relay`; legs; fresh log, linked ledger; the stored next leg | `Checkout` hands on to `Fulfillment` |
| 21 | Listeners and telemetry | the events; a listener; `Journeys::Telemetry` | a progress log and a live status feed |
| 22 | Guardrails: the cops | the seven `Journey/*` cops, on the app's own code and specs; turning them on in `.rubocop.yml` | a stage that reads `Time.now`; an enactment that reads the world; `travel_to` in a journey example |
| 22a | Guardrails: diagnostics at run time | the postures `production`, `guarded`, `development`, `strict`; each diagnostic (`no_shadowed_needs`, `undeclared_edges`, `need_reasked`, `effect_wrote_state`, `unheld_waiting_child`, `unheld_state`, `step_cap`); warn against raise; setting a posture at boot and per outfit | a parent that rebuilds a waiting `PrintRun` on each wake; an effect that sets an instance variable |
| 22b | Guardrails: the charter and the sweep | `charter` and its axes; the refusals a chartered journey makes; the sweep's findings in the spec run | a misspelt enactment name; a declared need no example answers |
| 23 | Faults and crashes in specs | `fail_at`; `crash_in` and `resume`; refused writes | prove the card is charged once across a crash |
| 24 | Changing a journey with runs in flight | renaming and reordering stages; `snapshot_version` and `snapshot_upcast` | add a quality-check stage |
| 25 | Decomposition | the seam finder; extracting an excursion; what stays a plain object | move shipping out of `Fulfillment` |
| 26 | Ending runs from outside | `abandon!` in bulk; an archive sweep | cancel every run of a closed account |

## Inline before declared

A chapter shows the inline form of a thing first, and then shows the
declaration as a second way to write the same code. A reader who meets the
declaration first cannot see what it stands for.

Each step is a small change to code the reader has in front of them:

```ruby
# 1. the stage reads the world directly
stage def charge
  order = Order.find(@order_id)

# 2. the read gets a name, where it is used
stage def charge
  order = need(:order) { Order.find(@order_id) }

# 3. a second stage wants it too, so the name moves up
need(:order) { orders.find(@order_id) }
```

The rules:

- No chapter opens with a table of declarations. A table may close a chapter,
  as a summary of forms the chapter has built.
- Each declaration is introduced by the code it replaces, and by the reason
  to move: a second reader, a repeat that must not happen, a spec that wants
  a handle.
- A name is followed at once by the spec that uses it. The step that adds
  `need(:order) { }` to a stage is followed by a whole example that answers
  `:order`, set beside the stub it replaces. The same holds for a companion
  and `accompany`, and for an enactment and `have_enacted`. The bench is met
  one handle at a time, and its own section gathers what is left.
- A form with no inline version is built from the nearest form the reader
  has. `field` is one: a durable class refuses a hand-written `initialize`,
  and the chapter starts from that refusal.
- The code at the end of a chapter is the code at the chapter's tag. The
  steps before it are shown in the text and are run before they are printed.

| Declared form | The chapter starts from | Reason to move |
|---|---|---|
| `need(:order) { }` on the class | `Order.find(@order_id)` in a stage, then `need(:order) { }` in the stage | a second stage reads it |
| `need def quote!` | a class-level `need` whose block has grown | the default deserves a method |
| `companion(:gateway) { }` | the constant `PaymentGateway` written in a stage | a spec supplies another gateway by name |
| `enact def send_confirmation!` | the mailer call in a stage, then `enact(:send_confirmation, ...) { }` in the stage | the call site gets a method Ruby can check |
| `docket unique_by:` | an enactment that runs again when a snagged stage is driven again | the effect must happen once |
| `transact def charge_card!` | an `enact` whose answer the stage needs, then `transact(:charge_card, as: Symbol, ...) { }` in the stage | the class declares its other effects, so the bench refuses an undeclared one; a docket can give `unique_by:` and has its type checked when the class loads |
| `stage enact def` | a stage whose body is one enactment call | the stage and the effect are one thing |
| `fail_on Error, reason:` | `rescue Error` and `fail!(:reason)` in the stage | every stage treats the error alike |
| `field :order_id` | `initialize` and an instance variable | a stored run is found and rebuilt by it |
| `snapshot :job_id` | an instance variable that a reloaded run has lost | the value must cross a reload |
| `snapshot requested_at: Time` | a member with `capture:` and `restore:` written out | the class names a stock pair |
| `excursion` | `excurse(Child, ...)` in a stage | the call site gets a name |
| `on_error:` | `rescue ChildFailed` around `excurse` | the handling belongs to the call |
| `retries:` | a snagged stage driven again by hand, then a retry loop | the loop is the same every time |
| `travelog` | `given` and `provide` in each example | several examples start from the same place |
| the app's own module | the same declarations in two journeys | a third journey would repeat them |
| `charter` | declarations that nothing enforces | an undeclared name should be refused |

## Teaching a guardrail

Each guardrail is taught in four steps, in this order:

1. **The antipattern.** Code a reasonable person writes in Smallpress, and
   the harm it does or will do.
2. **The guardrail fires.** The offence, warning or error as the tool prints
   it, copied from a real run.
3. **Why.** What the gem cannot promise while the code stands.
4. **The rewrite.** The same stage with the guardrail quiet.

The antipattern is real code at an intermediate step, run before it is
printed, as an inline step is.

## Diagrams

| Kind | Used for |
|---|---|
| Object soup with a traced path | the service-object app: one bubble per class, arrows tracing the hidden process |
| Route map | a journey's itinerary as a line with stops; diversions as side tracks; excursions as branch lines |
| Side view of a traveler | where a run stands: stages behind it, the cursor, a snag or a wait on the road |
| UML state diagram | the outcome model: in flight, snagged, waiting, failed, finished |
| UML sequence diagram | a drive across process boundaries: controller, haven, job, vendor |
| UML class diagram | a journey with its companions, needs and enactments; parent and child journeys |
| Ledger and register tables | the four registers before and after a stage |
| Timeline | waits under the inline outfit and under the fiber outfit |
