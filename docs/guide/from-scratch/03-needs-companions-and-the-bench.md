# 3. Needs, companions and the bench

This chapter names what `Fulfillment` reads from the world and whom it talks
to. The order becomes a `need`. The gateway, the mailer and the `Order` class
become `companion`s. With those names in place, the journey's spec moves to
the gem's test bench, which answers a need and supplies a companion by name.
The behaviour of the app does not change.

## Two declarations

| Declaration | States | The stage calls |
|---|---|---|
| `need(:name) { default }` | a fact the journey reads from the world | `name` |
| `companion(:name) { default }` | a collaborator the journey talks to | `name` |

Each declaration puts a name between the stage and the world. In production
the name resolves to the block written beside it. In a spec the bench resolves
it.

<!-- snippet: examples/smallpress-greenfield/app/journeys/fulfillment.rb @ scratch-03 -->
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
    charge_id = gateway.charge(amount_cents: order.total_cents, card_token: order.card_token)
    order.record_payment(charge_id)
  end

  stage def confirm
    order = self.order
    order.record_printing
    mailer.confirmation(order).deliver_later
  end

  need(:order) { orders.find(@order_id) }

  companion(:orders) { Order }
  companion(:gateway) { PaymentGateway }
  companion(:mailer) { OrderMailer }
end
```

The class reads top to bottom in a fixed order: facts about the whole journey
(`fail_on`), then the stages, then needs, then companions. The stages come
first because they are the table of contents. A stage body calls `order` and
`gateway` by name, and Ruby looks the names up when the stage runs, so the
declarations may follow their use.

```mermaid
classDiagram
    class Fulfillment {
        order_id
        charge()
        confirm()
    }
    class order {
        <<need>>
        orders.find(order_id)
    }
    class orders {
        <<companion>>
        Order
    }
    class gateway {
        <<companion>>
        PaymentGateway
    }
    class mailer {
        <<companion>>
        OrderMailer
    }
    Fulfillment ..> order : charge and confirm read
    Fulfillment ..> gateway : charge calls
    Fulfillment ..> mailer : confirm calls
    order ..> orders : the default asks
```

## Needs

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

The bench holds a stage to this. A need asked twice in one run of a stage
fails the example that walks it.

### The other forms

`need(:order) { ... }` at the class level is the macro form. It keeps a
journey's reads together below its stages, and this track uses it throughout.
The same name can be asked in other ways.

| Form | Use |
|---|---|
| `need(:quote) { ... }` inside a stage | declares and asks in one line, for a fact one stage reads |
| `need(:print_status, job_id)` | asks for one instance of a need; the default block receives the instance. Chapter 4 has the first |
| `need(:time_shipped, default_of: :now)` | a need that shares another need's default. Chapter 6 uses it to name each reading of the time |
| `need def quote!(...)` | the default is a method; the stage calls `quote` |
| `need(:@quote) { ... }` | the answer is assigned to `@quote` when asked; not available with an instance |
| `need_fresh(:roll)` with `need(:roll, fresh: true) { ... }` | every ask is a new question, for a value asked more than once in one stage, such as a random draw |

A journey reads the time and draws random numbers through needs too.
`Time.current` and `rand` in a stage are reads of the world that a spec cannot
answer. Chapter 6 shows the time.

## Companions

`companion(:gateway) { PaymentGateway }` gives the journey a private method,
`gateway`, that returns the payment gateway. The block is the default. A spec
puts another object in its place by name.

`Order` is a companion too, named `orders`, because the journey calls `find`
on it.

At this tag the stages call two companions directly: `gateway.charge` and
`mailer.confirmation`. Those two lines change the world, and chapter 4 gives
each change a declaration of its own. From then on a stage mentions no
companion; companions appear only inside need defaults and effects.

## The driver

The controller passes an id.

<!-- snippet: examples/smallpress-greenfield/app/controllers/orders_controller.rb @ scratch-03 -->
```ruby
      fulfillment = drive(Fulfillment.new(order_id: @order.id))
      redirect_to @order, alert: trouble_with(fulfillment)
```

## The test bench

The bench is the gem's RSpec support for journeys. `rails_helper.rb` loads it.

<!-- snippet: examples/smallpress-greenfield/spec/rails_helper.rb @ scratch-03 -->
```ruby
require "journeys/rspec"

JourneyTestBenchSupport.configure { }
```

`configure` is where an app registers answers that every journey spec starts
with. Smallpress has none, but the bench requires the call.

A group tagged `type: :journey` runs on the bench. Inside such a group:

- a need answers only what the spec provides;
- a companion is only what the spec accompanies.

Nothing in the group reaches a collaborator unless the spec names it.

```mermaid
flowchart LR
    subgraph production
        S1[stage] --> N1["need :order"] --> D1["orders.find"] --> DB1[(orders)]
        S1 --> C1["companion :gateway"] --> G1[PaymentGateway]
        S1 --> C2["companion :mailer"] --> M1[OrderMailer]
    end
    subgraph bench["type: :journey"]
        S2[stage] --> N2["need :order"] --> P2["provide(:order)"]
        S2 --> C3["companion :gateway"] --> A1["accompany(:gateway)"]
        S2 --> C4["companion :mailer"] --> A2["accompany(:mailer)"]
    end
```

### The spec

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-03 -->
```ruby
RSpec.describe Fulfillment, type: :journey do
  provide(:order) { create_order(total_cents: 1600) }
  given { { order_id: order.id } }

  accompany(:gateway) { PaymentGateway }
  accompany(:mailer) { OrderMailer }

  travelog :default do
    traverse
  end

  it "charges the order total to the card, and files the charge on the order" do
    walk(:charge, expect: :confirm)

    charge = PaymentGateway::Charge.succeeded.sole
    expect(charge).to have_attributes(amount_cents: 1600, card_token: "tok_visa")
    expect(order.reload.payment_charge_id).to eq(charge.reference)
  end

  it "confirms a charged order to the customer" do
    expect { walk(:confirm, expect: :arrive) }.to have_enqueued_mail(OrderMailer, :confirmation).with(order)

    expect(order.reload.print_vendor).to eq("staple-and-fold")
  end

  it "has confirmed nothing when the charge is done" do
    run = nil

    expect { run = retrace(to: :confirm) }.not_to have_enqueued_mail

    expect(run).to be_past_charge
    expect(run).to be_at_confirm
  end

  it "walks the whole itinerary" do
    expect(retrace).to be_succeeded
  end
```

The words the bench adds:

- **`given { { order_id: order.id } }`** names the arguments the journey under
  test is built with. No example calls `Fulfillment.new`.
- **`provide(:order) { ... }`** at the group level answers the need named
  `order` for the walks in this group. It also defines a `let` of that name,
  which is why `given` can write `order.id`.
- **`accompany(:gateway) { PaymentGateway }`** supplies a companion. Here each
  one is the real class: the simulated gateway and the test mail queue are
  safe to use, and the examples look at what they did.
- **`travelog :default`** is the story of one whole walk, written with the
  driving verbs of chapter 1. This journey needs no more than `traverse`.
  Chapter 4 adds answers to the story.
- **`retrace`** replays the travelog and returns the run. `retrace(to: :stage)`
  stops with the run standing on that stage.
- **`walk(:stage, expect:)`** replays the travelog up to a stage, then runs
  that one stage. `expect:` states how the stage must end: the name of the
  stage the run moves to, or `be_snagged`, or `be_failed`.
- **`continue(expect:)`** runs the stage the run stands on.

The order is created in one place, the `provide`. The row the need answers
with is the row the examples read.

### Outcomes on the bench

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-03 -->
```ruby
  it "fails when the card is declined" do
    provide(:order) { create_order(card_token: "tok_declined") }

    run = walk(:charge, expect: be_failed)

    expect(run.error).to eq(:card_declined)
  end

  it "snags when the order cannot be read, and charges when driven again" do
    retrace(to: :charge)
    fail_at(:order, with: ActiveRecord::ConnectionTimeoutError, once: true)

    run = continue(expect: be_snagged)
    expect(run).to be_at_charge
    expect(PaymentGateway::Charge.count).to eq(0)

    continue(expect: :confirm)
  end

  it "snags while the gateway times out" do
    provide(:order) { create_order(card_token: "tok_flaky") }
    retrace(to: :charge)

    2.times { continue(expect: be_snagged) }
    continue(expect: :confirm)

    expect(PaymentGateway::Charge.succeeded.count).to eq(1)
  end
```

`provide` inside an example answers for that example and takes the place of
the group's answer. The first example hands the journey a different order.

`fail_at(:order, with: Error, once: true)` makes the named need raise the next
time it is asked, once. It is called after `retrace`, when the run it arms
exists. The second example is one a spec without the bench could not state
without stubbing `Order.find`: the database fails as the stage begins, the run
snags with nothing charged, and the next drive goes through.

### The bench is strict

An example fails if it provides an answer that nothing reads, if a stage asks
a need twice, or if a stage reaches for something the example did not supply.
With the `accompany(:mailer)` line removed, every example that walks
`confirm` fails:

```
Journeys::Journey::UnmetCompanion:
  companion :mailer for Fulfillment: nothing on this isolated scout answers it; register bench.companion(:mailer) { … } in JourneyTestBenchSupport.configure, or accompany(:mailer) { … }

  Stand-ins asked:
    (none)
  Seams crossed:
    [:embark] leg:embark (committed)
    [:charge] need:order (registry)
    [:charge] companion:gateway (registry)
    [:charge] leg:charge (committed)
    [:confirm] need:order (registry)
```

The message lists every named thing the run touched on its way, in order:
needs asked, companions fetched, stages completed. The bench calls these
seams, and the run that walks them a scout.

The bench also adds one example to every group, "retraces :default to its
end", which replays the default travelog with the journey's own companion
defaults in place.

### What the bench does not prove

The examples above never run `orders.find(@order_id)`. The need was answered
by `provide`, so a journey whose default was `orders.first` would pass them
all.

A `passthrough` group opens one seam and runs its real code, with every other
seam still closed.

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-03 -->
```ruby
  passthrough :order do
    accompany(:orders) { Order }

    it "reads the order by its id" do
      walk(:charge)

      expect(PaymentGateway::Charge.succeeded.sole.amount_cents).to eq(1600)
    end

    it "reads the order again, to confirm it" do
      expect { walk(:confirm) }.to have_enqueued_mail(OrderMailer, :confirmation).with(order)
    end
  end
```

In this group the group-level `provide(:order)` is not used as the answer. The
default block runs, against the `orders` companion the group accompanies, and
finds the row by the id in `given`.

At the end of a suite run the bench prints its sweep: each stage that no
example walked, and each need whose real code no example ran. With only the
first `passthrough` example the sweep reads:

```
== Journey sweep ==
Fulfillment
  :confirm                     read :order never passed through
```

With both:

```
== Journey sweep ==
Every stage, edge, and walk accounted for.
```

The sweep reports. It does not fail the suite.

## What is not yet right

The examples still prove the charge by reading the simulated gateway's table,
and the confirmation by reading the mail queue. The journey's changes to the
world are calls on companions in the middle of a stage, and the bench can only
let them through or leave the companion out. It cannot say "the journey
charged the card" without a gateway to look at.

The stage also charges again each time it is driven again. A snag after
`gateway.charge` returns, in `order.record_payment`, takes the customer's
money a second time on the retry. Chapter 4 deals with both.

## State of the app

- Journeys: `Fulfillment`, in memory, built from an order id. One need
  (`order`), three companions (`orders`, `gateway`, `mailer`).
- The journey's spec is a `type: :journey` group on the test bench, with one
  `passthrough` group.
- Specs: 49 examples, one of them generated by the bench.
