# 13. Decomposition

A journey may be long. `Fulfillment` has four stages, and the first of them,
with its helpers, is most of the file. Length alone is no reason to divide a
journey ([ADR-0036](../../adr/0036-a-long-journey-may-be-long.md)). A reason
is a run of stages that takes something in, hands at most one thing back, and
could be described without the rest. This chapter calls such a run of stages
a chapter of the journey, finds one in `Fulfillment` with the seam finder,
and moves it into a child. The last section is about the code that should
not become a journey at all.

Chapter 2 moved one effect and its retries out of `ship`, into
`LabelPurchase`. The stage has grown since: chapter 12 put a stage before it
to weigh the parcel, a member to carry the weight between the two, and a
guard for the runs that came to `ship` unweighed.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ advanced-12 -->
```ruby
  stage def check_quality
    @parcel_weight_grams = weight_on_the_scale
    call_off(:parcel_short) if @parcel_weight_grams < order.weight_grams
  end

  stage def ship
    return stage(:check_quality) unless @parcel_weight_grams

    label = excurse(LabelPurchase, order_id:, weight_grams: @parcel_weight_grams, retry_on: LABEL_RETRIES).label
    record_shipment(order_id:, label_id: label.id, tracking_number: label.tracking_number, shipped_at: time_shipped)
  rescue ChildFailed => failure
    error!(failure.reason)
  end
```

```mermaid
classDiagram
    class Fulfillment {
        print
        check_quality
        ship
        send_shipping_notice
    }
    Fulfillment *-- PrintRun : print detaches, held as members
    Fulfillment *-- PrintTally : print detaches, held as a member
    Fulfillment ..> LabelPurchase : ship excurses
    Fulfillment ..> PackingScale : scale
```

## The seam finder

The seam finder reads the source of a journey class and reports on a window
of consecutive stages: what the window would need handed to it, what it
would hand back, and what stands in the way of moving it. It does not run
the journey. It is not a cop and no task runs it; it is loaded and asked.

```ruby
require "journeys/seam_finder"

puts Journeys::Journey::SeamFinder.seam(Fulfillment, :check_quality, :ship)
```

From a file given to `bin/rails runner`, or typed at `bin/rails console`, in
the app as chapter 12 left it:

```
Fulfillment check_quality..ship
  inputs      order_id
  product     —
  local       @parcel_weight_grams
  reaches     excurse order record_shipment start_cancellation time_shipped weight_on_the_scale
  blockers
    ending          fail!
```

A stage name the class does not have is refused:

```
ArgumentError: Fulfillment has no stage :check; its stages are print, check_quality, ship, send_shipping_notice
```

### Reading the report

- **inputs** are what the window reads and does not make: instance variables
  written before it, and fields. A child would be built with these. This
  window needs the order's id.
- **product** is an instance variable the window writes and a later stage
  reads. A child would hand it back. This window has none: the label and the
  tracking number go to the order's row, and `send_shipping_notice` reads
  them from there.
- **local** is what the window writes and nothing after it reads. It would
  move into the child. `@parcel_weight_grams` is written by one stage of the
  window and read by the other.
- **reaches** lists the needs, companions, effects and excursions the window
  calls. These are the declarations that move with it, or that the child
  must be able to reach.
- **blockers** are what the move cannot carry as it stands.

One input, no product, and the one member chapter 12 added is local to the
window. That is a chapter.

A window drawn in the wrong place reads differently. The same class, one
stage to the right:

```
Fulfillment ship..send_shipping_notice
  inputs      @parcel_weight_grams order_id
  product     —
  local       —
  reaches     excurse mailer orders record_shipment time_shipped
  blockers
    diversion out   check_quality
```

The weight has become an input, and the guard in `ship` sends the run to a
stage outside the window. And one stage to the left:

```
Fulfillment print..check_quality
  inputs      order_id
  product     @parcel_weight_grams
  local       @print_outages @print_runs @print_tally
  reaches     order start_cancellation weight_on_the_scale
  blockers
    ending          fail!
```

Here the weight is a product, and printing and weighing have nothing else in
common. The finder does not say so. The reader of the report does.

### The blockers

| Blocker | What the finder saw | What is done about it |
|---|---|---|
| diversion out | `stage :name`, to a stage outside the window | before the move: a child cannot send its parent to a stage. Widen the window, or make the diversion the parent's decision |
| shared write | an instance variable assigned inside the window and outside it | before the move: each side gets its own |
| ending | `fail!` inside the window | at the move: the child fails itself, and the stage that drives it decides what that means for the parent |
| field write | a field assigned inside the window | at the move: the driving stage assigns it after the drive |
| self escape | `self` handed to a call the finder cannot read | at the move: the child is handed the parent |
| dynamic access | `send`, `instance_variable_get` and the like | read the code |

### Candidates

Without a window, `candidates` slides windows of two to six stages along the
class and answers those with no blocker and at most one product.

```ruby
puts Journeys::Journey::SeamFinder.candidates(Fulfillment)
```

For `Fulfillment` it prints nothing: every window of two stages or more
holds a `fail!`. For `Cancellation` it answers ten, of which this is one:

```
Cancellation refund..void
  inputs      order_id
  product     —
  local       —
  reaches     order refund_charge void_label
  blockers    none
```

Nothing blocks moving `refund` and `void` into a child, and nothing would be
gained by it. The two stages share no state and are already one line of
work each. A candidate is a window that can move. Whether it should is not
in the report.

### What it cannot see

The finder reads one class body. A method that a module supplies is not
followed, so what `Smallpress::OrderJourney` reads on the class's behalf is
not counted. An excursion written with a class, as `excurse(LabelPurchase,
...)` is, shows under **reaches** as `excurse` and not by name. The order of
reads and writes inside the window is ignored.

## Moving the chapter

The move is one change: the child, the stage that drives it, a column, and
the specs ([ADR-0045](../../adr/0045-a-chapter-leaves-as-a-held-excursion.md)).

### The child

<!-- snippet: examples/smallpress/app/journeys/shipment.rb @ advanced-13 -->
```ruby
class Shipment
  include Smallpress::Journeying

  LABEL_RETRIES = { reason: :rate_limited, times: 3 }.freeze

  snapshot :order_id, :weight_grams

  def initialize(order_id:)
    @order_id = order_id
  end

  private

  stage def weigh
    @weight_grams = weight_on_the_scale
    fail!(:parcel_short) if @weight_grams < order.weight_grams
  end

  stage def buy_label
    label = excurse(LabelPurchase, order_id: @order_id, weight_grams: @weight_grams, retry_on: LABEL_RETRIES).label
    record_shipment(order_id: @order_id, label_id: label.id, tracking_number: label.tracking_number, shipped_at: time_shipped)
  rescue ChildFailed => failure
    error!(failure.reason)
  end
```

The report says what the class holds. The input is its constructor's
argument and a member. The local is a member. What the window reached is
declared here: the scale, the two needs, and `record_shipment`.

<!-- snippet: examples/smallpress/app/journeys/shipment.rb @ advanced-13 -->
```ruby
  need(:order) { orders.find(@order_id) }
  need(:weight_on_the_scale) { scale.weigh(@order_id) }
  need(:time_shipped, default_of: :now)

  companion(:scale, queries: %i[weigh]) { PackingScale }

  docket given: { label_id: String, tracking_number: String, shipped_at: Time }
  enact def record_shipment!(order_id:, label_id:, tracking_number:, shipped_at:)
    orders.find(order_id).record_shipment(label_id:, tracking_number:, shipped_at:)
  end
```

The guard of chapter 12 did not move. `buy_label` follows `weigh` in a class
that has no other way in, and a `Shipment` at `buy_label` has been weighed.

`start_cancellation` did not move either. It was reached from the window
through `call_off`, which cancels the order and ends the fulfillment. A
child can end only itself. `weigh` fails the shipment, and what a failed
shipment means for the order is left to the parent.

### The stage that drives it

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ advanced-13 -->
```ruby
  snapshot :print_outages, print_runs: [ PrintRun ], print_tally: PrintTally, shipment: Shipment
```

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ advanced-13 -->
```ruby
  diversion def check_quality = stage(:ship)

  stage def ship
    case excurse(@shipment ||= Shipment.new(order_id:), on_error: :return)
    in Trouble(failed: true, reason:) then call_off(reason)
    in Trouble(child:) then error!(child.error)
    in Shipment then nil
    end
  end
```

The child is held, in the way the print runs are
([from-scratch chapter 8](../from-scratch/08-excursions.md)): it is assigned
to a snapshot member before it is driven, and the member has a column.

<!-- snippet: examples/smallpress/db/migrate/20261215000001_hold_shipment_in_fulfillments.rb @ advanced-13 -->
```ruby
class HoldShipmentInFulfillments < ActiveRecord::Migration[8.1]
  def change
    add_column :fulfillments, :shipment, :text
  end
end
```

`on_error: :return` hands the child's trouble back as a value
([chapter 1](01-condition-handling.md)), and the `case` is the parent's
reading of it. A shipment that failed calls the order off. A shipment that
snagged snags the fulfillment under the child's own error, and the job's
retry enters `ship` again and drives the same child.

The second arm asks the child for its error. The stage was first written to
pass on the reason the `Trouble` carries:

```ruby
    in Trouble(reason:) then error!(reason)
```

```
  1) Fulfillment when the carrier limits its rate snags on ship when four attempts meet the limit, and buys one label in the job's retry
     Failure/Error: expect(row.error_message).to eq("rate_limited")

       expected: "rate_limited"
            got: "Journeys::Journey::JourneyError"
```

A child that snags with `error!(:rate_limited)` reaches its parent as a
`JourneyError` that wraps the symbol, with the message `Shipment error:
:rate_limited`. The symbol itself is `child.error`.

```mermaid
sequenceDiagram
    participant Job as JourneyJob
    participant F as Fulfillment
    participant S as Shipment
    participant Row as fulfillments row
    Job->>F: enter ship
    F->>S: excurse(@shipment)
    S->>S: weigh
    S->>S: buy_label: the carrier limits its rate, four times
    S-->>F: Trouble, snagged
    F->>Row: write: stage ship, snagged, shipment at buy_label
    Job->>F: retry: enter ship
    F->>S: excurse(@shipment), from buy_label
    S->>S: buy_label
    S-->>F: finished
    F->>Row: write: stage send_shipping_notice, shipment finished
```

The `shipment` column of the row after the first job of that diagram:

```json
{
  "cursor": "buy_label",
  "log": ["embark", "weigh"],
  "error": "rate_limited",
  "reason": true,
  "failed": false,
  "members": { "order_id": 1, "weight_grams": 96 },
  "version": 1,
  "enacted": {},
  "wait": null
}
```

The retry does not weigh the parcel again.

### The parent's specs

The suite, run after the move and before any spec was edited: 293 examples,
13 failures. Every failure is a line that names a stage that moved, or
compares a list of stage names.

```
     Failure/Error: continue(expect: :check_quality)

     Journeys::Journey::TestBench::ExpectationFailed:
       continue(expect: :check_quality) was not met; at :ship
```

```
     Failure/Error: walk(:check_quality, expect: :ship)

     Journeys::Journey::TestBench::RetraceFailed:
       travelog :default never reached :check_quality; finished
```

```
       expected: ["embark", "print", "check_quality", "ship", "send_shipping_notice", "arrive"]
            got: ["embark", "print", "ship", "send_shipping_notice", "arrive"]
```

| The parent's spec had | It has now |
|---|---|
| `continue(expect: :check_quality)` | `continue(expect: :ship)`, the stage that drives the child |
| `walk(:check_quality, expect: be_failed)`, for a light parcel | `walk(:ship, expect: be_failed)` |
| `walk(:check_quality, expect: :ship)`, for a good one | nothing: the example is the child's |
| a log with `check_quality` in it | the log without it |

What did not fail is the longer list. The parent's spec provides
`weight_on_the_scale`, `buy_label`, `bought_label` and `time_shipped`, and
asserts on `buy_label` and `record_shipment`, none of which `Fulfillment`
declares any longer. The bench answers a child's needs and effects under
their bare names, in the parent's example, as it did for `PrintRun`.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ advanced-13 -->
```ruby
  it "fails, and starts a cancellation, when the parcel is light" do
    provide weight_on_the_scale: 48

    run = walk(:ship, expect: be_failed)

    expect(run.error).to eq(:parcel_short)
    expect(run).to have_enacted(:start_cancellation).with(order_id: order.id)
    expect(run).not_to have_enacted(:buy_label)
  end
```

The faults and crashes of chapter 11 are among the lines that did not
change. `fail_at(:record_shipment, ...)`, `fail_at(:buy_label, ...,
after_effect: true)` and the four crash points of `ship` name effects that
now belong to `Shipment` and `LabelPurchase`, and each still counts one
label.

### The child's own spec

With the parent's spec repaired and the child's begun, the sweep had this
to say:

```
Shipment
  :arrive                      no trial walked this stage
  :buy_label                   enactment :record_shipment never passed through
  :buy_label                   reads :time_shipped through :now's default, proven where :now is declared

1 stage, 1 edge, 0 walks unaccounted for.
```

The sweep accounts by class. The parent's examples drive `Shipment`, and
the sweep still wants the child's stages walked and its edges opened by
examples of `Shipment`. The examples about weighing moved to the child's
spec, where they need no print run to get to the scale.

<!-- snippet: examples/smallpress/spec/journeys/shipment_spec.rb @ advanced-13 -->
```ruby
RSpec.describe Shipment, type: :journey do
  provide(:order) { create_order }
  provide(:weight_on_the_scale) { order.weight_grams }
  given { { order_id: order.id } }

  let(:purchased_label) { ShippingCarrier::PurchasedLabel.new(id: "lbl_123", tracking_number: "1ZTRACK") }
  let(:shipped_at) { Time.utc(2026, 3, 1, 9, 30) }

  travelog :default do
    traverse to: :buy_label
    provide buy_label: :bought, bought_label: purchased_label, time_shipped: shipped_at
    traverse
  end

  it "passes a parcel that weighs what its copies weigh" do
    walk(:weigh, expect: :buy_label)
  end

  it "fails when the parcel is light, and buys nothing" do
    provide weight_on_the_scale: 48

    run = walk(:weigh, expect: be_failed)

    expect(run.error).to eq(:parcel_short)
    expect(run).not_to have_enacted(:buy_label)
  end
```

<!-- snippet: examples/smallpress/spec/journeys/shipment_spec.rb @ advanced-13 -->
```ruby
  it "snags, holding the weight it read, while the carrier goes on limiting its rate" do
    provide(:buy_label) { raise ShippingCarrier::RateLimited }

    run = walk(:buy_label, expect: be_snagged)

    expect(run.error).to eq(:rate_limited)
    expect(run).to be_past_weigh
  end
```

What stays in the parent's spec is what the parent decides: that a failed
shipment cancels the order, that a snagged one snags the fulfillment, and
that the notice follows.

### Code that names a stage

A spec fails on a moved name. Other code does not.

```
$ rg -n check_quality app/controllers
app/controllers/orders_controller.rb:78:    elsif fulfillment.at?(:check_quality) then "Your zines are printed and are being checked."
```

`at?` answers `false` for a stage the run is not on, and the line would
have stayed in the controller, never true. It is taken out. The page shows
"Your zines are printed and waiting for a shipping label." for as long as
the row says `ship`.

### Runs stored before the move

Chapter 12's questions apply.

A stage name left the class. A row stored on `check_quality` would be
refused as an unknown stage, so the name stays as a diversion to `ship`.
ADR-0045's own rule is to drain: the move deploys when no run is stored on a
stage of the window, and no name is kept. The diversion stands in for the
drain here. It can because this window has no product, and a run that enters
`ship` is weighed by its shipment whatever it held before.

A member left the class. `parcel_weight_grams` is not declared, its column
is still in the table, and a run that had been weighed is weighed again by
its shipment. Nothing is lost by that. The column goes in a later deploy.

<!-- snippet: examples/smallpress/spec/journeys/stored_runs_spec.rb @ advanced-13 -->
```ruby
  context "with a fulfillment stored on check_quality, a stage its shipment has taken" do
    let!(:run) { fulfillment_printed(order).tap { row.update_columns(stage: "check_quality") } }

    it "enters ship by the earlier name, is weighed, and ships" do
      wake(run)

      expect(row.reload.log).to eq(%w[embark print check_quality ship send_shipping_notice arrive])
      expect(ShippingCarrier::Label.sole.weight_grams).to eq(96)
    end
  end
```

This window had no product. A window with one is harder: a run stored after
the window, on a stage that reads the product, would load without it,
because the product is now inside a child the row does not have. ADR-0045
does not translate such rows. It counts them and waits:

```ruby
Fulfillment::Record.journey_in_flight.where(stage: %w[check_quality ship]).count
```

with the names of every stage from the first of the window to the last that
reads its product. The move deploys when the count is zero.

### What the move costs

A held child is written when its parent is written. `Fulfillment`'s row is
written when `ship` is left, or snags, and not between `weigh` and
`buy_label`.

```mermaid
flowchart LR
    subgraph before [four stages, a write after each]
        P1[print] --> W1((write)) --> Q1[check_quality] --> W2((write)) --> S1[ship] --> W3((write)) --> N1[send_shipping_notice]
    end
    subgraph after [three stages, the shipment inside one]
        P2[print] --> W4((write)) --> S2["ship: weigh, buy_label"] --> W5((write)) --> N2[send_shipping_notice]
    end
```

Three things follow.

- A process that dies inside the child starts the child again from the
  parent's last write. The parcel is weighed again and the label is asked
  for again. Each effect the child makes must be safe where it lands,
  without the child's ledger to remember it. `buy_label` is: the carrier
  answers a second purchase under the same idempotency key with the first
  label, and the crash examples of chapter 11 show it. `record_shipment`
  writes the same three values to the order's row.
- The stages inside the child are not seen from outside. The status feed
  of chapter 7 lists `print`, `ship` and `send_shipping_notice`, and the
  order page lost a line.
- The store's refusals of chapter 11 are met at `ship`, and not between the
  child's stages.

`send_shipping_notice` was left out of the window for the first of these.
Mail sent twice is not safe where it lands. The notice is an effect with a
`unique_by:`, and it stays where its ledger is written at a boundary of its
own.

An effect that cannot be made safe to repeat, in a chapter that still
should move, needs a child with a row of its own: a durable journey,
started by its parent, as `Fulfillment` starts a `Cancellation`.

## What stays a plain object

The move above made a journey because the code was a process: effects in
steps, one of which can stop and be taken up again. Most code is not. These
are the questions, in order, with the first yes deciding.

```mermaid
flowchart TD
    Q1{Can what it produces be named?} -- yes --> A1[a value: a class whose instance is that thing]
    Q1 -- no --> Q2{Does it touch the world?}
    Q2 -- "once" --> A2[an effect or a need of the journey that wants it]
    Q2 -- "in steps" --> A3[a journey, or an excursion of one]
    Q2 -- no --> Q3{Is it a policy that other code is handed and calls?}
    Q3 -- yes --> A4[an object that answers call, built elsewhere]
    Q3 -- no --> A5[a method, where it is used]
```

Smallpress has one of each.

- **A value.** `PrintRun::Printed` is what a print run posts when a title is
  done. It is a `Data` with two members. `ShippingCarrier::PurchasedLabel`
  is another. Neither does anything.
- **One touch of the world.** Reading the scale is one call with no steps.
  `PackingScale` is a plain class, `Shipment` names it as a companion, and
  the read is a need. A `Weighing` journey with one stage would add a class
  and a ledger to a method call.
- **Steps.** Buying a label is an effect, a read of what the effect made,
  and a retry. That was a journey in chapter 2.
- **A method.** Whether the parcel is short is a comparison of two numbers,
  and it is written where it is used:

  ```ruby
      fail!(:parcel_short) if @weight_grams < order.weight_grams
  ```

  A `ParcelCheck.new(order, weight).short?` would be the same comparison
  with a constructor.
- **A plain object that starts a journey.** `PlaceOrder` builds an order,
  saves it and launches a `Checkout`. It is one transaction and one launch,
  it has nothing to resume, and it is not a journey.

Two shapes are worth a second look when they turn up in review.

A class named for a verb, whose one public method touches the world
several times in a row, is a procedure, and a procedure with steps is a
journey. `CancelOrder`, in the app the refactoring track began with, was
one: a refund, a void, a write and a mail, in one `call`.

A small class taken out of a journey to make the journey shorter is the
reverse mistake. If what it holds cannot be named, it is a verb moved to
another file, and it goes back. The seam finder's report is the test: a
chapter has inputs and at most one product, and a verb has `self`.

## State of the app

- `Shipment` weighs the parcel and buys the label. It is held by
  `Fulfillment` in a snapshot member and driven from `ship`.
- `Fulfillment` has the stages `print`, `ship` and `send_shipping_notice`,
  and a diversion `check_quality` for rows stored under that name. It
  decides what a failed or a snagged shipment means.
- `fulfillments` has a column `shipment`. The column `parcel_weight_grams`
  has no member.
- The order page has no line for the check of the parcel.
- `spec/journeys/shipment_spec.rb` drives the child alone.
- Specs: 300 examples.

```mermaid
classDiagram
    class Fulfillment {
        print
        ship
        send_shipping_notice
    }
    class Shipment {
        weigh
        buy_label
    }
    Fulfillment *-- PrintRun : print detaches, held as members
    Fulfillment *-- PrintTally : print detaches, held as a member
    Fulfillment *-- Shipment : ship excurses, held as a member
    Shipment ..> LabelPurchase : buy_label excurses
    Shipment ..> PackingScale : scale
```

![Route map of Fulfillment: print, ship, send_shipping_notice; ship excurses a Shipment through weigh and buy_label, which excurses a LabelPurchase; parcel_short at weigh leads to the call_off dead end of ship; a signpost sends check_quality on to ship](../diagrams/route-advanced-13-shipment.svg)
