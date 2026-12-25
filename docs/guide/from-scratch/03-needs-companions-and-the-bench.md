# 3. Needs, companions and the bench

This chapter names what `Fulfillment` reads from the world and whom it talks
to. A stage first reads the order itself. The read then gets a name where it
is used, and the name moves up to the class when a second stage wants it. The
gateway, the mailer and the `Order` class get names in the same way. Each
name is followed by an example from the journey's spec, rewritten to use it
on the gem's test bench, which answers a need and supplies a companion by
name. The behaviour of the app does not change.

## Needs

### The stage reads the order

The journey of chapter 2 is built from an order. An order is a row in a
database, and reading it is a read of the world. A run that is handed the
order holds the row as it was when the run was built. The journey is built
from the order's id, and each stage reads the row.

```ruby
class Fulfillment
  include Journeys::Journey

  fail_on PaymentGateway::CardDeclined, reason: :card_declined

  def initialize(order_id:)
    @order_id = order_id
  end

  private

  stage def charge
    order = Order.find(@order_id)
    charge_id = PaymentGateway.charge(amount_cents: order.total_cents, card_token: order.card_token)
    order.record_payment(charge_id)
  end

  stage def confirm
    order = Order.find(@order_id)
    order.record_printing
    OrderMailer.confirmation(order).deliver_later
  end
end
```

The controller passes an id.

<!-- snippet: examples/smallpress-greenfield/app/controllers/orders_controller.rb @ scratch-03 -->
```ruby
      fulfillment = drive(Fulfillment.new(order_id: @order.id))
      redirect_to @order, alert: trouble_with(fulfillment)
```

### The read gets a name

`Order.find(@order_id)` is a line like any other in the stage. Nothing outside
the stage can tell that the stage reads an order, and nothing can answer in
the database's place. `need` gives the read a name.

```ruby
stage def charge
  order = need(:order) { Order.find(@order_id) }
  charge_id = PaymentGateway.charge(amount_cents: order.total_cents, card_token: order.card_token)
  order.record_payment(charge_id)
end

stage def confirm
  order = need(:order) { Order.find(@order_id) }
  order.record_printing
  OrderMailer.confirmation(order).deliver_later
end
```

`need(:order) { ... }` asks for the fact named `order`. The block says how to
get it. In production the block runs, and the stage does what it did.

### A spec answers the name

Chapter 2 has an example for a declined card. Against the stage that calls
`Order.find`, it reads:

```ruby
RSpec.describe Fulfillment do
  context "when the card is declined" do
    let(:order) { create_order(card_token: "tok_declined") }

    it "fails, for the reason the journey declares" do
      run = Fulfillment.new(order_id: order.id).traverse

      expect(run).to be_failed
      expect(run.error).to eq(:card_declined)
    end
  end
end
```

`create_order` writes a customer, a zine, a line item and an order. The
example reads a total and a card token from them. The rows are there so that
`Order.find` has something to return. The other way to write it is a stub,
`allow(Order).to receive(:find)`, which ties the example to the constant and
the method the stage happens to call.

With the read named, a spec can answer the name instead. The gem's RSpec
support for journeys is called the test bench. `rails_helper.rb` loads it.

<!-- snippet: examples/smallpress-greenfield/spec/rails_helper.rb @ scratch-03 -->
```ruby
require "journeys/rspec"

JourneyTestBenchSupport.configure { }
```

`configure` is where an app registers answers that every journey spec starts
with. Smallpress has none, but the bench requires the call.

A group tagged `type: :journey` runs on the bench. The same example, on the
bench:

```ruby
RSpec.describe Fulfillment, type: :journey do
  it "fails when the card is declined" do
    provide(:order) { Order.new(total_cents: 1600, card_token: "tok_declined") }

    run = walk(:charge, given: { order_id: 7 }, expect: be_failed)

    expect(run.error).to eq(:card_declined)
  end
end
```

- **`provide(:order) { ... }`** answers the need named `order`. The stage gets
  the block's value, and the need's own block, with its `Order.find`, does not
  run.
- **`given:`** names the arguments the journey under test is built with. No
  example calls `Fulfillment.new`.
- **`walk(:charge, expect: be_failed)`** drives a new run up to the `charge`
  stage, then runs that one stage. `expect:` states how the stage must end:
  the name of the stage the run moves to, or `be_snagged`, or `be_failed`.

No row is written. Order 7 does not exist, and the order the stage charges
was never saved.

The seam is the name, and not the constant `Order`. Put the bare
`Order.find(@order_id)` back in the stage, give it a row to find, and the
bench refuses the example, because nothing read what it provided:

```
Journeys::Journey::Diagnostics::Complaint:
  provision_unread :order — nothing ever read it
```

A run of a journey group ends with a report headed `== Journey sweep ==`. It
lists what the examples have not walked yet, and it does not fail the suite.
The section on the bench reads it.

### The name moves to the class

Two stages now write the same block. A third stage that read the order would
write it again, and a change to how an order is read would be made in each.
The need moves up to the class, where the block is written once.

```ruby
stage def charge
  order = self.order
  charge_id = PaymentGateway.charge(amount_cents: order.total_cents, card_token: order.card_token)
  order.record_payment(charge_id)
end

stage def confirm
  order = self.order
  order.record_printing
  OrderMailer.confirmation(order).deliver_later
end

need(:order) { Order.find(@order_id) }
```

`need(:order) { ... }` in the class body declares the same need: the same
name, with the block as its default. It also defines a private method,
`order`, that asks the need. A call to `order` is the inline
`need(:order) { Order.find(@order_id) }`, with the block taken from the
class. The stage writes `self.order` because it assigns the answer to a local
variable of the same name. The name has not changed, so the example above
passes as it stands.

The reader asks the need each time it is called, and keeps nothing. Two calls
are two `find`s. A stage that uses the value twice takes it once, in a local
variable. The bench holds a stage to this. A need asked twice in one run of a
stage fails the example that walks it.

### A default that has grown

The block of a class-level need is one line here. An order read with its
associations would take more:

```ruby
need(:order) do
  Order.includes(:customer, line_items: :zine).find(@order_id)
end
```

`need def` writes the default as a method.

```ruby
need def order!
  Order.includes(:customer, line_items: :zine).find(@order_id)
end
```

`need def order!` declares the need `order`, with the method `order!` as its
default. The stage still calls `order`. The default is now a method, with
room for more than one statement. `Fulfillment` reads the order in one line
and keeps the block.

### Other ways to ask

A need can be asked in a few more ways. Each is the inline or the class-level
form with one thing added.

- `need(:@order) { ... }` in a stage is `@order = need(:order) { ... }`: the
  answer is assigned to the instance variable.
- `need(:print_status, job_id)` asks for one instance of a need, and the
  default block receives the instance. Chapter 4 has the first.
- `need(:time_shipped, default_of: :now)` is a class-level need whose default
  is another need's block. Chapter 6 builds it from two needs that repeat a
  block.
- `need_fresh(:roll)`, with `need(:roll, fresh: true) { ... }` on the class,
  makes every ask a new question. It is for a value asked more than once in
  one stage, such as a random draw.

A journey reads the time and draws random numbers through needs too.
`Time.current` and `rand` in a stage are reads of the world that a spec cannot
answer. Chapter 6 shows the time.

## Companions

The stages still name three classes: `Order`, `PaymentGateway` and
`OrderMailer`. A constant in a stage is the same object in every run. A spec
that wants one run to talk to another gateway has no name to supply it under.
`companion` gives the collaborator a name.

```ruby
stage def charge
  order = self.order
  charge_id = gateway.charge(amount_cents: order.total_cents, card_token: order.card_token)
  order.record_payment(charge_id)
end
# ...
need(:order) { Order.find(@order_id) }

companion(:gateway) { PaymentGateway }
```

`companion(:gateway) { PaymentGateway }` gives the journey a private method,
`gateway`. In production the method returns what the block returns, so
`gateway.charge(...)` is `PaymentGateway.charge(...)`.

### A spec supplies the companion

The example of the declined card says which card it is, `tok_declined`, and
relies on the simulated gateway to decline it. With the constant in the
stage, an example that says what the gateway does has to stub the constant:

```ruby
RSpec.describe Fulfillment, type: :journey do
  it "fails when the card is declined" do
    allow(PaymentGateway).to receive(:charge).and_raise(PaymentGateway::CardDeclined)
    provide(:order) { Order.new(total_cents: 1600, card_token: "tok_visa") }

    run = walk(:charge, given: { order_id: 7 }, expect: be_failed)

    expect(run.error).to eq(:card_declined)
  end
end
```

On the bench a companion is only what the spec supplies. With
`companion(:gateway)` declared, that example stops at `gateway.charge`:

```
Journeys::Journey::UnmetCompanion:
  companion :gateway for Fulfillment: nothing on this isolated scout answers it; register bench.companion(:gateway) { … } in JourneyTestBenchSupport.configure, or accompany(:gateway) { … }
```

Its stub is still on `PaymentGateway`, and the stage no longer goes there.
The bench calls the run it drives a scout. `accompany` puts an object in a
companion's place by name:

```ruby
RSpec.describe Fulfillment, type: :journey do
  it "fails when the card is declined" do
    declining = Class.new { def self.charge(**) = raise(PaymentGateway::CardDeclined) }
    accompany(:gateway) { declining }
    provide(:order) { Order.new(total_cents: 1600, card_token: "tok_visa") }

    run = walk(:charge, given: { order_id: 7 }, expect: be_failed)

    expect(run.error).to eq(:card_declined)
  end
end
```

The gateway of this example is a class with one method. No constant is
stubbed, and the real gateway is not called. The object a spec supplies may
also be the real class, where the real class is safe to use; the examples
below accompany the simulated `PaymentGateway`.

The mailer becomes a companion for the same reason. So does `Order`, named
`orders`, because the need's default calls `find` on it.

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

At this tag the stages call two companions directly: `gateway.charge` and
`mailer.confirmation`. Those two lines change the world, and chapter 4 gives
each change a name of its own. From then on a stage mentions no companion;
companions appear only inside need defaults and effects.

## The test bench

The sections above met the bench one handle at a time: `provide` for a need,
`accompany` for a companion. This section gathers the rules and adds what a
whole spec file wants.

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

### An example states what it supplies

An example on the bench says what the journey is built with, answers each
need the walk asks, and supplies each companion the walk calls. These two
walk stages that file on the order, so the order is a row.

```ruby
RSpec.describe Fulfillment, type: :journey do
  let(:order) { create_order(total_cents: 1600) }

  it "charges the order total to the card, and files the charge on the order" do
    provide(:order) { order }
    accompany(:gateway) { PaymentGateway }

    walk(:charge, given: { order_id: order.id }, expect: :confirm)

    charge = PaymentGateway::Charge.succeeded.sole
    expect(charge).to have_attributes(amount_cents: 1600, card_token: "tok_visa")
    expect(order.reload.payment_charge_id).to eq(charge.reference)
  end

  it "confirms a charged order to the customer" do
    provide(:order) { order }
    accompany(:gateway) { PaymentGateway }
    accompany(:mailer) { OrderMailer }

    expect { walk(:confirm, given: { order_id: order.id }, expect: :arrive) }
      .to have_enqueued_mail(OrderMailer, :confirmation).with(order)
  end
end
```

Each companion here is the real class: the simulated gateway and the test
mail queue are safe to use, and the examples look at what they did.

The second example walks `charge` on its way to `confirm`, so it supplies the
gateway as well as the mailer.

### The group states it once

Every example in the file starts from the same order, the same arguments and
the same companions. Those lines move up to the group.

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

The group-level forms take the place of the lines in each example:

- **`provide(:order) { ... }`** at the group level answers the need for every
  walk in the group. It also defines a `let` of that name, which is why
  `given` can write `order.id`.
- **`given { { order_id: order.id } }`** is the `given:` of every walk.
- **`accompany`** at the group level supplies the companion to every walk.
- **`travelog :default`** is the story of one whole walk, written with the
  driving verbs of chapter 1. `walk(:confirm)` replays it as far as `confirm`.
  This journey needs no more than `traverse`, and a group that declares no
  travelog is walked that way. Chapter 4 adds answers to the story.
- **`retrace`** replays the travelog and returns the run. `retrace(to: :stage)`
  stops with the run standing on that stage.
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

The bench also adds one example to a group that has a `given` or a travelog,
"retraces :default to its end", which replays the default travelog with the journey's own companion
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
