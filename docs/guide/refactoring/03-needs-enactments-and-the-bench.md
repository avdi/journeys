# 3. Needs, enactments and the bench

This chapter declares every dealing `Fulfillment` has with the world outside
it. The order it reads becomes a `need`. The classes it calls become
`companion`s. The charge becomes a `transact`, and the hand-off to the print
job becomes an `enact`. The stages keep the decisions and lose the calls.
With the dealings declared, the journey's spec moves to the test bench, which
answers needs and records effects without stubs. The behaviour of the app does
not change.

## Four declarations

| Declaration | States | The stage calls |
|---|---|---|
| `need(:name) { default }` | a fact the journey reads from the world | `name` |
| `companion(:name) { default }` | a collaborator the journey talks to | `name` |
| `enact def name!(...)` | an effect the journey hands to the world, with nothing read back | `name(...)` |
| `transact def name!(...)` | an effect whose answer the journey reads, and which must not be repeated | `name(...)` |

Each declaration puts a name between the stage and the world. In production
the name resolves to the block or method written beside it. In a spec the bench
resolves it.

## The journey, declared

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ refactor-02 -->
```ruby
  def initialize(order)
    @order = order
  end

  private

  stage def charge
    charge_id = PaymentGateway.charge(amount_cents: @order.total_cents, card_token: @order.card_token)
    @order.update!(status: "paid", payment_charge_id: charge_id, paid_at: Time.current)
  end

  stage def send_to_printer
    SubmitPrintJobJob.perform_later(@order.id)
  end
```

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ refactor-03 -->
```ruby
class Fulfillment
  include Journeys::Journey

  fail_on PaymentGateway::CardDeclined, reason: :card_declined

  def initialize(order_id:)
    @order_id = order_id
  end

  private

  stage def charge
    order = self.order
    charge_card(order_id: @order_id, amount_cents: order.total_cents, card_token: order.card_token)
  end

  stage def send_to_printer
    request_printing(order_id: @order_id)
  end

  need(:order) { orders.find(@order_id) }

  companion(:orders) { Order }
  companion(:gateway) { PaymentGateway }
  companion(:print_queue) { SubmitPrintJobJob }

  docket to: Symbol
  transact def charge_card!(order_id:, amount_cents:, card_token:)
    charge_id = gateway.charge(amount_cents:, card_token:)
    orders.find(order_id).record_payment(charge_id)
    :charged
  end

  enact def request_printing!(order_id:) = print_queue.perform_later(order_id)
end
```

The class reads top to bottom in a fixed order: facts about the whole journey
(`fail_on`), then the stages, then needs, companions, and effects. The stages
come first because they are the table of contents.

```mermaid
classDiagram
    class Fulfillment {
        order_id
        charge()
        send_to_printer()
    }
    class order {
        <<need>>
        orders.find(order_id)
    }
    class charge_card {
        <<transact>>
        answers :charged
    }
    class request_printing {
        <<enact>>
    }
    class orders {
        <<companion>>
        Order
    }
    class gateway {
        <<companion>>
        PaymentGateway
    }
    class print_queue {
        <<companion>>
        SubmitPrintJobJob
    }
    Fulfillment ..> order : charge reads
    Fulfillment ..> charge_card : charge hands over
    Fulfillment ..> request_printing : send_to_printer hands over
    order ..> orders
    charge_card ..> gateway
    charge_card ..> orders
    request_printing ..> print_queue
```

### The order is a need

The journey is built from an order id, not an order. The order is a row in a
database, and reading it is a read of the world.

`need(:order) { orders.find(@order_id) }` declares the fact and how to get it.
It also defines a private method, `order`, which the stage calls.

The reader asks the need each time it is called, and keeps nothing. Two calls
are two `find`s. A stage that uses the value twice takes it once:

```ruby
order = self.order
```

### Collaborators are companions

`companion(:gateway) { PaymentGateway }` gives the journey a private method,
`gateway`, that returns the payment gateway. The block is the default. A spec
can put another object in its place by name.

`Order` is a companion too, named `orders`, because the journey calls `find` on
it.

Companions are used inside need defaults and inside effects. The stages do not
mention them.

### The hand-off is an `enact`

`enact def request_printing!(order_id:)` declares an effect. The method with
the bang is the action: the code that does it. The declaration generates a
second method without the bang, `request_printing`, and that is the one the
stage calls. The generated method runs the action through the journey's
enactor, which records that the effect was handed over.

An `enact` returns `nil`. If the journey needs something back from an effect,
the effect is not an `enact`.

### The charge is a `transact`

The charge is an effect that must not happen twice, and the journey needs to
know that it happened. That is a `transact`.

The first call to `charge_card` in a run executes the action and records what
it answered, its receipt, in the run's ledger of effects. A later call in the
same run returns the recorded receipt and does not execute the action. A snag
in `charge` after the card was charged, followed by another drive, does not
charge again.

`docket to: Symbol` sets options for the declaration that follows it. `to:`
names the type of the receipt and is required. A receipt records that
something was done, and is kept small on purpose: it is an `Integer`, a
`Symbol`, or a `Data` whose members are integers, booleans or `nil`.

The gateway's charge id is a `String`, so it cannot be the receipt. The action
files the charge id where it belongs, on the order, and answers `:charged`.
`Order#record_payment` is the `update!` that the stage used to do:

<!-- snippet: examples/smallpress/app/models/order.rb @ refactor-03 -->
```ruby
  def record_payment(charge_id)
    update!(status: "paid", payment_charge_id: charge_id, paid_at: Time.current)
  end
```

The run of this chapter is still in memory, so its ledger lasts only as long
as the object does. Chapter 4 stores it, and says exactly when.

### The driver

`PlaceOrder` passes an id, and reloads its order after the run, because the
journey updates its own copy of the row.

<!-- snippet: examples/smallpress/app/services/place_order.rb @ refactor-03 -->
```ruby
    run = drive(Fulfillment.new(order_id: order.id))
    order.reload
    order.update!(status: "failed", failure_reason: failure_reason(run)) if run.at_charge?
    order
```

## The test bench

The bench is the gem's RSpec support for journeys. `rails_helper.rb` loads it.

<!-- snippet: examples/smallpress/spec/rails_helper.rb @ refactor-03 -->
```ruby
require "journeys/rspec"

JourneyTestBenchSupport.configure { }
```

`configure` is where an app registers answers that every journey spec starts
with. Smallpress has none, but the bench requires the call.

A group tagged `type: :journey` runs on the bench. Inside such a group:

- a need answers only what the spec provides;
- a companion is only what the spec accompanies;
- an `enact` is recorded and its action is not run;
- a `transact` answers what the spec provides, and is recorded.

Nothing in the group reaches the database, the gateway or the job queue unless
the spec opens that seam by name.

```mermaid
flowchart LR
    subgraph production
        S1[stage] --> N1[need :order] --> D1["orders.find"] --> DB1[(database)]
        S1 --> T1[transact :charge_card] --> A1["charge_card!"] --> G1[PaymentGateway]
        S1 --> E1[enact :request_printing] --> A2["request_printing!"] --> Q1[job queue]
    end
    subgraph bench["type: :journey"]
        S2[stage] --> N2[need :order] --> P2["provide(:order)"]
        S2 --> T2[transact :charge_card] --> P3["provide charge_card: :charged"]
        T2 --> M2[manifest]
        S2 --> E2[enact :request_printing] --> M2
    end
```

### The spec before

At `refactor-02` the journey's spec stubbed the gateway, created rows, and
read the rows and the job queue back.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ refactor-02 -->
```ruby
RSpec.describe Fulfillment do
  let(:order) { create_order(total_cents: 1600) }

  before { allow(PaymentGateway).to receive(:charge).and_return("ch_123") }

  it "charges the order total to the card" do
    Fulfillment.new(order).traverse

    expect(PaymentGateway).to have_received(:charge).with(amount_cents: 1600, card_token: "tok_visa")
  end

  it "marks the order paid, then hands it to the printer" do
    freeze_time do
      run = Fulfillment.new(order).traverse

      expect(run).to be_succeeded
      expect(order.reload).to have_attributes(status: "paid", payment_charge_id: "ch_123", paid_at: Time.current)
      expect(SubmitPrintJobJob).to have_been_enqueued.with(order.id)
    end
  end
  # ...
  context "when the gateway times out" do
    before { allow(PaymentGateway).to receive(:charge).and_raise(PaymentGateway::Timeout) }
    # ...
    it "runs the charge again when driven again" do
      run = Fulfillment.new(order).traverse
      allow(PaymentGateway).to receive(:charge).and_return("ch_123")

      run.traverse

      expect(run).to be_succeeded
      expect(run.error).to be_nil
      expect(order.reload.status).to eq("paid")
    end
```

### The spec after

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ refactor-03 -->
```ruby
RSpec.describe Fulfillment, type: :journey do
  given { { order_id: 7 } }

  provide(:order) { Order.new(total_cents: 1600, card_token: "tok_visa") }

  travelog :default do
    traverse to: :charge
    provide charge_card: :charged
    traverse
  end

  it "charges the order total to the card" do
    provide charge_card: :charged

    run = walk(:charge, expect: :send_to_printer)

    expect(run).to have_enacted(:charge_card).with(order_id: 7, amount_cents: 1600, card_token: "tok_visa")
  end

  it "hands a charged order to the printer" do
    run = retrace

    expect(run).to be_succeeded
    expect(run).to have_enacted(:request_printing).with(order_id: 7)
  end

  it "has not reached the printer when the charge is done" do
    run = retrace(to: :send_to_printer)

    expect(run).to be_past_charge
    expect(run).not_to have_enacted(:request_printing)
  end

  it "fails when the card is declined" do
    provide(:charge_card) { raise PaymentGateway::CardDeclined }

    run = walk(:charge, expect: be_failed)

    expect(run.error).to eq(:card_declined)
    expect(run).not_to have_enacted(:request_printing)
  end

  it "snags when the gateway times out, and charges when driven again" do
    retrace(to: :charge)
    fail_at(:charge_card, with: PaymentGateway::Timeout, once: true)
    provide charge_card: :charged

    run = continue(expect: be_snagged)
    expect(run).to be_at_charge

    continue(expect: :send_to_printer)
  end
```

No row is created. Order 7 does not exist; the need for it is answered with an
unsaved `Order`. The gateway is not stubbed, because the spec never reaches it.

The words the bench adds:

- **`given { { order_id: 7 } }`** names the arguments the journey under test is
  built with.
- **`provide(:order) { ... }`** at the group level answers the need named
  `order` for the walks in this group. Inside an example,
  `provide charge_card: :charged` answers for that example. A block that
  raises makes the need or transact raise.
- **`travelog :default`** is the story of one whole walk: which answers are
  laid down, and when. The answer for `charge_card` is provided once the walk
  stands on `charge`, the stage that asks for it.
- **`retrace`** replays the travelog and returns the run. `retrace(to: :stage)`
  stops with the run standing on that stage.
- **`walk(:stage, expect:)`** replays the travelog up to a stage, then runs
  that one stage. `expect:` states how the stage must end: the name of the
  stage the run moves to, or `be_snagged`, or `be_failed`. The example
  provides the answers that stage reads.
- **`continue(expect:)`** runs the stage the run stands on.
- **`fail_at(:name, with: Error, once: true)`** makes the named need or effect
  raise the next time it is asked, once. It is called after `retrace`.
- **`have_enacted(:name).with(...)`** reads the record of effects handed over.
  A `transact` is recorded there too.

The bench is strict. An example fails if it provides an answer that nothing
reads, or if a stage asks for something that was not provided:

```
Journeys::Journey::UnmetNeed:
  unprovided transact :charge_card for Fulfillment — provide its answer, or pass it through
```

The bench also adds one example to every group, "retraces :default to its
end", which replays the default travelog with the real actions of its `enact`s
running. In this group it enqueues a real `SubmitPrintJobJob` on the test
queue.

### What the bench does not prove

The isolated examples prove the journey's own logic: what it asks for, what it
hands over, in what order, and how it ends. They do not run
`orders.find`, `charge_card!` or `request_printing!`. A journey whose action
was `def charge_card!(...) = :charged`, with no gateway call, would pass every
example above.

A `passthrough` group opens one seam and runs its real code, with every other
seam still closed.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ refactor-03 -->
```ruby
  passthrough :charge_card do
    provide(:order) { create_order(total_cents: 1600) }
    given { { order_id: order.id } }
    accompany(:orders) { Order }
    accompany(:gateway) { PaymentGateway }

    it "charges the gateway and records the payment on the order" do
      walk(:charge)

      charge = PaymentGateway::Charge.succeeded.sole
      expect(charge).to have_attributes(amount_cents: 1600, card_token: "tok_visa")
      expect(order.reload).to have_attributes(status: "paid", payment_charge_id: charge.reference)
    end
  end

  passthrough :request_printing do
    accompany(:print_queue) { SubmitPrintJobJob }

    it "enqueues the print job" do
      walk(:send_to_printer)

      expect(SubmitPrintJobJob).to have_been_enqueued.with(7)
    end
  end
```

`accompany(:name) { object }` supplies a companion. Here each one is the real
class, since the point of the group is to run the real action against the
simulated gateway and a real row. A group-level `provide(:order)` or
`accompany(:orders)` also defines a `let` of that name, which is why the first
group can write `order.id`.

A third group, `passthrough :order`, runs the need's default against a saved
order.

At the end of a suite run the bench prints its sweep: each stage that no
example walked, and each need or effect whose real code no example ran. With
the three `passthrough` groups the sweep reads:

```
== Journey sweep ==
Every stage, edge, and walk accounted for.
```

The sweep reports. It does not fail the suite.

## The other specs

`place_order_spec.rb` stubbed `PaymentGateway.charge` with lambdas to script a
timeout. The simulated gateway already has cards that decline and cards that
time out, so the spec now uses them, and has no stub.

<!-- snippet: examples/smallpress/spec/services/place_order_spec.rb @ refactor-02 -->
```ruby
  it "tries the charge again when the gateway times out" do
    allow(PaymentGateway).to receive(:charge).and_invoke(timed_out, timed_out, charged)

    order = place_order

    expect(order).to have_attributes(status: "paid", payment_charge_id: "ch_123")
    expect(SubmitPrintJobJob).to have_been_enqueued.with(order.id)
  end
```

<!-- snippet: examples/smallpress/spec/services/place_order_spec.rb @ refactor-03 -->
```ruby
  it "tries the charge again when the gateway times out" do
    order = place_order(card_token: "tok_flaky")

    expect(PaymentGateway::Charge.timed_out.count).to eq(2)
    expect(order.status).to eq("paid")
    expect(SubmitPrintJobJob).to have_been_enqueued.with(order.id)
  end
```

`Order#record_payment` writes a time, and a `type: :journey` group does not
let an example freeze the process clock. The claim about `paid_at` is a model
spec.

<!-- snippet: examples/smallpress/spec/models/order_spec.rb @ refactor-03 -->
```ruby
  it "records a payment" do
    order = create_order

    freeze_time do
      order.record_payment("ch_123")

      expect(order.reload).to have_attributes(status: "paid", payment_charge_id: "ch_123", paid_at: Time.current)
    end
  end
```

## The mutation from chapter 0

Problem 6 was a deleted line in `SubmitPrintJob#call`, `print_job_id: job_id,`,
that left the suite green. `SubmitPrintJob` is not part of the journey yet, so
the journey's spec cannot catch it. What was missing was any spec that runs
one step after another for real. This chapter adds one, as a request spec.

<!-- snippet: examples/smallpress/spec/requests/fulfilling_an_order_spec.rb @ refactor-03 -->
```ruby
  def work_off_due_jobs
    nil while perform_enqueued_jobs(at: Time.current).positive?
  end

  it "takes a placed order to the customer's door" do
    post orders_path, params: { order: { customer_id: customer.id, card_token: "tok_visa", quantities: { zine.id => 2 } } }
    order = Order.last

    work_off_due_jobs
    expect(order.reload.status).to eq("printing")

    travel PrintVendor.turnaround + 1.second
    work_off_due_jobs
    get order_path(order)

    label = ShippingCarrier::Label.sole
    expect(response.body).to include("Your order is on its way. Tracking number: #{label.tracking_number}")
  end
```

It stubs nothing. It posts the form, runs every job that is due, moves the
clock past the vendor's turnaround, and runs every job that is due again. A
poll scheduled for 30 seconds from now is not due, so `work_off_due_jobs`
stops there. With the line deleted, the suite reports:

```
83 examples, 1 failure
rspec ./spec/requests/fulfilling_an_order_spec.rb:9 # Fulfilling an order takes a placed order to the customer's door
```

This spec catches the mutation from the outside, and it will keep passing
unchanged while the steps behind it are rewritten. When chapter 5 moves
printing into the journey, the print job id becomes a value one stage produces
and the next stage asks with, and the journey's own spec states it.

The three kinds of spec divide the work:

| Kind | Proves | Touches |
|---|---|---|
| `type: :journey`, isolated | the journey's logic: asks, handovers, order, outcomes | nothing |
| `type: :journey`, `passthrough` | one need default or one action does what it says | that seam's real collaborators |
| model and request specs | what must really happen: rows, time, the whole path | everything |

## State of the app

- Journeys: `Fulfillment`, in memory, built from an order id. One need
  (`order`), three companions (`orders`, `gateway`, `print_queue`), one
  `transact` (`charge_card`), one `enact` (`request_printing`).
- Service objects: `PlaceOrder`, `SubmitPrintJob`, `CheckPrintJob`,
  `BuyShippingLabel`, `CancelOrder`.
- Jobs: `SubmitPrintJobJob`, `PollPrintJobJob`, `ShipOrderJob`.
- Specs: 83 examples. `fulfillment_spec.rb` and `place_order_spec.rb` contain
  no `allow` or `instance_double`. The specs for the remaining services and
  jobs are unchanged.
