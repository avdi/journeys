# 1. Name the process

This chapter adds the `journeys` gem and one class, `Fulfillment`. The class
lists the first two steps of the order process as stages. The stages call the
existing service and job, so the app behaves as it did. `PlaceOrder` stops
sequencing the steps itself and drives a `Fulfillment` instead.

## Add the gem

<!-- snippet: examples/smallpress/Gemfile @ refactor-01 -->
```ruby
gem "journeys", path: "../.."
```

An app outside this repository names the gem without a path. Rails loads the
gem through `Bundler.require`, and autoloads classes under `app/journeys/`
like any other directory under `app/`. No initializer is needed yet.

## A journey and its stages

A journey is a class that describes one process. An instance of the class is
one run of that process: this order's fulfilment, not fulfilment in general.

`PlaceOrder#call` holds the head of the process: charge the card, then hand
the order to the print job.

<!-- snippet: examples/smallpress/app/services/place_order.rb @ refactor-00 -->
```ruby
  def call
    order = build_order
    return order unless order.save

    ChargeCard.new(order).call
    SubmitPrintJobJob.perform_later(order.id) if order.status == "paid"
    order
  end
```

Those two lines become two stages.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ refactor-01 -->
```ruby
class Fulfillment
  include Journeys::Journey

  def initialize(order)
    @order = order
  end

  private

  stage def charge
    ChargeCard.new(@order).call
  end

  stage def send_to_printer
    SubmitPrintJobJob.perform_later(@order.id) if @order.status == "paid"
  end
end
```

`include Journeys::Journey` makes the class a journey. `stage def name`
defines an ordinary method and adds its name to the class's list of stages.
The stages run in the order they are declared.

The class is named for the process, as a noun: `Fulfillment`. It is not named
`FulfillmentJourney` or `FulfillOrder`.

The stage methods are private. Nothing outside the journey calls a stage;
`Fulfillment.new(order).charge` raises `NoMethodError`. A caller moves a run
with the driving methods below, and they run the stages in order.

The list of stages, with a system stage at each end, is the run's itinerary:

```ruby
Fulfillment.new(order).itinerary
# => [:embark, :charge, :send_to_printer, :arrive]
```

`embark` and `arrive` are empty methods that a journey may override. This one
does not.

```mermaid
flowchart LR
    embark([embark]) --> charge --> send_to_printer --> arrive([arrive]) --> finished(((finished)))
```

<!-- diagram: route-map : A horizontal route line with five stops, left to right: embark (small hollow dot), charge (solid dot), send_to_printer (solid dot), arrive (small hollow dot), finished (terminus bar). Under the charge stop, a spur labelled "ChargeCard" leading to a box "PaymentGateway". Under the send_to_printer stop, a spur labelled "SubmitPrintJobJob" leading off the map edge with a dashed line, captioned "print, wait, ship, notify: still service objects and jobs". The stretch of line from embark to arrive is drawn solid and labelled "Fulfillment"; nothing is drawn beyond finished. -->

## Driving a run

`PlaceOrder` builds the order, then builds a run and drives it.

<!-- snippet: examples/smallpress/app/services/place_order.rb @ refactor-01 -->
```ruby
  def call
    order = build_order
    return order unless order.save

    Fulfillment.new(order).traverse!
    order
  end
```

Three methods move a run.

- `traverse` runs stages until the run finishes or a stage stops it. It
  returns the run. It does not raise when a stage raises.
- `traverse!` does the same, then raises the error that stopped the run, if
  one did.
- `continue` runs exactly one stage.

`PlaceOrder` uses `traverse!` so that an unexpected error still reaches the
controller as an exception, as it did when `PlaceOrder` called `ChargeCard`
itself.

`traverse` takes a stopping point. `to:` stops with the run standing on the
named stage, before it runs. `through:` stops after the named stage has run.

```ruby
run = Fulfillment.new(order)
# => #<Fulfillment stage: :embark>
run.traverse(to: :send_to_printer)
# => #<Fulfillment stage: :send_to_printer>
order.status
# => "paid"
run.continue
# => #<Fulfillment stage: :arrive>
run.traverse
# => #<Fulfillment stage: :finished>
```

Each of the three methods returns the run itself. There is no result object;
the caller asks the run what happened.

A finished run cannot be driven again. A second run of the process is a new
instance.

```ruby
run.traverse
# Journeys::Journey::StageError: journey already finished (Fulfillment)
```

```mermaid
sequenceDiagram
    participant C as OrdersController
    participant PO as PlaceOrder
    participant F as Fulfillment
    participant CC as ChargeCard
    participant Q as job queue

    C->>PO: call
    PO->>PO: build and save the order
    PO->>F: new(order)
    PO->>F: traverse!
    F->>F: embark
    F->>CC: charge: call
    F->>Q: send_to_printer: SubmitPrintJobJob
    F->>F: arrive
    F-->>PO: the run
    PO-->>C: the order
```

## Asking where a run is

A run answers questions about its position by stage name.

```ruby
run = Fulfillment.new(order).traverse(to: :send_to_printer)

run.past?(:charge)              # => true   charge has completed
run.at?(:send_to_printer)       # => true   send_to_printer runs next
run.ahead_of?(:send_to_printer) # => true   send_to_printer has not completed
run.past_charge?                # => true   generated for every declared stage
run.at_send_to_printer?         # => true
```

A name the journey does not declare raises, so a misspelled stage is not a
quiet `false`:

```ruby
run.past?(:ship)
# Journeys::Journey::StageError: unknown stage :ship for Fulfillment
```

A run also answers questions about its outcome.

| Predicate | True when |
|---|---|
| `started?` | a stage has completed, `embark` included |
| `finished?` | every stage has completed |
| `succeeded?` | finished, with no error |
| `error?` | a stage stopped the run with an error |
| `over?` | the run will not move again |

Chapter 2 adds the predicates that tell one kind of error from another.

<!-- diagram: traveler : A side view of a road running left to right with four signposts: embark, charge, send_to_printer, arrive. A traveler figure stands at the send_to_printer signpost, facing right. The stretch of road behind the traveler (embark, charge) is drawn solid and ticked; the stretch ahead is dashed. Above the traveler, three speech-bubble labels show what the run answers at this moment: "past?(:charge) true", "at?(:send_to_printer) true", "finished? false". Caption: "A run after traverse(to: :send_to_printer)". -->

## The specs

`place_order_spec.rb` stubbed `ChargeCard` and checked that the print job was
enqueued.

<!-- snippet: examples/smallpress/spec/services/place_order_spec.rb @ refactor-00 -->
```ruby
  let(:charger) { instance_double(ChargeCard, call: nil) }
  # ...
  def stub_charge(resulting_status:)
    allow(ChargeCard).to receive(:new) do |order|
      order.update!(status: resulting_status)
      charger
    end
  end

  before { stub_charge(resulting_status: "paid") }
  # ...
  it "charges the card" do
    place_order

    expect(charger).to have_received(:call)
  end

  it "sends a paid order to the printer" do
    order = place_order

    expect(SubmitPrintJobJob).to have_been_enqueued.with(order.id)
  end

  it "does not print an order whose payment failed" do
    stub_charge(resulting_status: "failed")

    expect { place_order }.not_to have_enqueued_job(SubmitPrintJobJob)
  end
```

`PlaceOrder` has one collaborator now, so its spec has one double, and one
example where it had three.

<!-- snippet: examples/smallpress/spec/services/place_order_spec.rb @ refactor-01 -->
```ruby
  let(:fulfillment) { instance_double(Fulfillment, traverse!: nil) }
  # ...
  before { allow(Fulfillment).to receive(:new).and_return(fulfillment) }
  # ...
  it "drives a fulfillment for the order" do
    order = place_order

    expect(Fulfillment).to have_received(:new).with(order)
    expect(fulfillment).to have_received(:traverse!)
  end
```

The examples about charging and printing move to a spec for the journey. It
stubs the gateway, drives a run, and reads the run and the order.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ refactor-01 -->
```ruby
RSpec.describe Fulfillment do
  let(:order) { create_order(total_cents: 1600) }

  before { allow(PaymentGateway).to receive(:charge).and_return("ch_123") }

  it "charges the card, then hands the order to the printer" do
    run = Fulfillment.new(order).traverse

    expect(run).to be_succeeded
    expect(order.reload).to have_attributes(status: "paid", payment_charge_id: "ch_123")
    expect(SubmitPrintJobJob).to have_been_enqueued.with(order.id)
  end

  it "stops before a named stage" do
    run = Fulfillment.new(order).traverse(to: :send_to_printer)

    expect(run).to be_past_charge
    expect(run).to be_at_send_to_printer
    expect(SubmitPrintJobJob).not_to have_been_enqueued
  end
```

The second example is one the service specs could not state: the card is
charged and the print job is not yet enqueued. `traverse(to:)` puts a run in
that position without a stub.

The spec still stubs `PaymentGateway`. Chapter 3 replaces the stub.

## What is not yet right

Two things in `Fulfillment` are carried over from the code it replaced.

The `send_to_printer` stage reads `@order.status` to learn whether `charge`
worked. The run itself does not know. This example passes:

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ refactor-01 -->
```ruby
  it "does not send an order to the printer when its payment failed" do
    allow(PaymentGateway).to receive(:charge).and_raise(PaymentGateway::CardDeclined, "The card was declined")

    run = Fulfillment.new(order).traverse

    expect(run).to be_finished
    expect(order.reload.status).to eq("failed")
    expect(SubmitPrintJobJob).not_to have_been_enqueued
  end
```

The card was declined, and the run finished with no error, because
`ChargeCard` rescued the error and wrote it to the order. `run.succeeded?` is
true for an order that failed.

The process also ends at `send_to_printer`. Printing, waiting, shipping and
notifying are still a chain of jobs. Chapters 5 and 6 bring them in.

## State of the app

- Journeys: `Fulfillment`, in memory, with stages `charge` and
  `send_to_printer`. Both stages call existing code.
- Service objects: `PlaceOrder` (builds the order, drives the run),
  `ChargeCard`, `SubmitPrintJob`, `CheckPrintJob`, `BuyShippingLabel`,
  `CancelOrder`.
- Jobs: `SubmitPrintJobJob`, `PollPrintJobJob`, `ShipOrderJob`.
- Specs: 75 examples.
