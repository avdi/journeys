# Syllabus

What the guide demonstrates, and the order it teaches it in. Each row names the
feature, the place in the demo app (Smallpress, a print-on-demand zine shop)
that shows it, and the chapter that teaches it.

The guide has three parts:

- **Refactoring track** (`refactoring/`): start from a Rails app built with
  ActiveRecord models and service objects, and move each process to a journey.
- **From-scratch track** (`from-scratch/`): build the same app with journeys
  from the first commit.
- **Advanced track** (`advanced/`): both tracks arrive at the same code, and
  the guide continues from there in one stream.

A reader picks one of the first two tracks, then reads the third.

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
| 11 | Durable journeys | `Journeys::Journey::Durable`; `field`; havens; the ActiveRecord haven and its record class; `launch`; `find`; `JourneyJob` | `Fulfillment` survives a deploy |
| 12 | Waiting | `wait for:`, `wait until:`; `waiting?`; the anchor rule; the concierge; a job booked for the wake; `elapse` in specs | poll the print vendor every 30 seconds |
| 13 | Redirects and diversions | `stage :name` inside a stage; `diversion def` | the poll loop |
| 14 | Excursions | `excurse(Klass, ...)`; the `excursion` macro and its ladder; providing a whole child in a spec | `PrintRun` as a child of `Fulfillment` |

The two tracks cover the same rows. The refactoring track orders them by what
the legacy code forces first; the from-scratch track follows the table.

## Part 2: advanced features (one stream)

| # | Feature | What to show | Smallpress example |
|---|---|---|---|
| 15 | Condition handling | `ChildFailed`; `on_error: :return`; `Trouble`; the default ladder | a print vendor refuses the job; fall back to a second vendor |
| 16 | Guides | `retries:`; what is retried and what is not; writing a guide | retry the label purchase with backoff |
| 17 | Detachments | `detach`, `rejoin`; `Muster`; `snapshot` across the interval | one `PrintRun` per zine in a multi-title order |
| 18 | Outfits and concurrency | deriving an outfit; per-drive kit; the fiber outfit; the same stage bodies under either | five print runs wait abreast |
| 19 | Mail | handles; `post`; `receive`; `matching:`; who claims what | print runs report progress to the packing desk |
| 20 | Succession | `relay`; fresh log, linked ledger | `Checkout` hands on to `Fulfillment` |
| 21 | Listeners and telemetry | the events; a listener; `Journeys::Telemetry` | a progress log and a live status feed |
| 22 | Guardrails | `charter`; strict diagnostics; the sweep; the `Journey/*` cops | holding `Fulfillment` to its declarations |
| 23 | Faults and crashes in specs | `fail_at`; `crash_in` and `resume`; refused writes | prove the card is charged once across a crash |
| 24 | Changing a journey with runs in flight | renaming and reordering stages; `snapshot_version` and `snapshot_upcast` | add a quality-check stage |
| 25 | Decomposition | the seam finder; extracting an excursion; what stays a plain object | move shipping out of `Fulfillment` |
| 26 | Ending runs from outside | `abandon!` in bulk; an archive sweep | cancel every run of a closed account |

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
