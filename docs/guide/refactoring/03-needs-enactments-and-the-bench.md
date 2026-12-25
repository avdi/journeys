# 3. Needs, enactments and the bench

This chapter gives a name to every dealing `Fulfillment` has with the world
outside it. Each dealing starts as a line in a stage: a `find`, a constant, a
call to the gateway, a call to the job queue. Each is then named where it
stands, and a name moves to the class as a declaration when there is a reason
to move it. The order the journey reads becomes a `need`. The classes it
calls become `companion`s. The hand-off to the print job becomes an `enact`,
and the charge becomes a `transact`. Each name is followed by an example from
the journey's spec, rewritten to use it: a stub or a row gives way to an
answer by name. The examples run on the gem's test bench, which is met one
handle at a time. The behaviour of the app does not change.

## The stage reads the world

At `refactor-02` the journey is built with an order and keeps it.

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

The order is a row in a database. The object in `@order` is a copy of the row,
read by whoever built the run. A journey is built from what identifies its
subject, and reads the subject when a stage wants it.

```ruby
def initialize(order_id:)
  @order_id = order_id
end

private

stage def charge
  order = Order.find(@order_id)
  charge_id = PaymentGateway.charge(amount_cents: order.total_cents, card_token: order.card_token)
  order.record_payment(charge_id)
end

stage def send_to_printer
  SubmitPrintJobJob.perform_later(@order_id)
end
```

The `update!` moves to the model, where the columns are.

<!-- snippet: examples/smallpress/app/models/order.rb @ refactor-03 -->
```ruby
  def record_payment(charge_id)
    update!(status: "paid", payment_charge_id: charge_id, paid_at: Time.current)
  end
```

The two stages now deal with the world in four places: `Order.find`,
`PaymentGateway.charge`, `record_payment`, and `perform_later`. Two are reads
and two are effects. The rest of this part of the chapter takes them one at a
time.

## The read gets a name

`need(:name) { default }`, called in a stage, asks for a fact by name. The
block says how to get the fact when nobody else answers.

```ruby
stage def charge
  order = need(:order) { Order.find(@order_id) }
  charge_id = PaymentGateway.charge(amount_cents: order.total_cents, card_token: order.card_token)
  order.record_payment(charge_id)
end
```

In the app nothing else answers, so the block runs and the stage behaves as it
did.

A need is asked each time the line runs, and keeps nothing. Two asks are two
`find`s.

### A spec answers the name

Chapter 2 has an example for a declined card. Against the stage that calls
`Order.find`, it reads:

```ruby
RSpec.describe Fulfillment do
  let(:order) { create_order(total_cents: 1600) }

  context "when the card is declined" do
    before { allow(PaymentGateway).to receive(:charge).and_raise(PaymentGateway::CardDeclined) }

    it "fails, for the reason the journey declares" do
      run = Fulfillment.new(order_id: order.id).traverse

      expect(run).to be_failed
      expect(run).to be_over
      expect(run.error).to eq(:card_declined)
    end
  end
end
```

`create_order` writes a customer, a zine, a line item and an order. The
example reads a total and a card token from them. The rows are there so that
`Order.find` has something to return.

With the read named, a spec can answer the name instead. The gem's RSpec
support for journeys is called the test bench. `rails_helper.rb` loads it.

<!-- snippet: examples/smallpress/spec/rails_helper.rb @ refactor-03 -->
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
  before { allow(PaymentGateway).to receive(:charge).and_raise(PaymentGateway::CardDeclined) }

  it "fails, for the reason the journey declares" do
    provide(:order) { Order.new(total_cents: 1600, card_token: "tok_visa") }

    run = walk(:charge, given: { order_id: 7 }, expect: be_failed)

    expect(run.error).to eq(:card_declined)
  end
end
```

- **`provide(:order) { ... }`** answers the need named `order`. The stage gets
  the block's value, and the need's own block, with its `Order.find`, does not
  run.
- **`given:`** names the arguments the journey under test is built with. The
  example does not call `Fulfillment.new`.
- **`walk(:charge, expect: be_failed)`** drives a new run up to the `charge`
  stage, then runs that one stage. `expect:` states how the stage must end:
  the name of the stage the run moves to, or `be_snagged`, or `be_failed`.

No row is created. Order 7 does not exist, and the order the stage charges
was never saved. The gateway is still stubbed; the next section deals with
it.

The seam is the name, and not the constant `Order`. Put the bare
`Order.find(@order_id)` back in the stage, give it a row to find, and the
bench refuses the example, because nothing read what it provided:

```
Journeys::Journey::Diagnostics::Complaint:
  provision_unread :order — nothing ever read it
```

A run of a journey group ends with a report headed `== Journey sweep ==`. It
lists what the examples have not walked yet, and it does not fail the suite.
The bench section below reads it.

## Collaborators get names

The stages name three classes: `Order`, `PaymentGateway` and
`SubmitPrintJobJob`. A spec that wants a gateway that declines has to stub the
constant, as the example above still does.

`companion(:name) { default }` is a class macro. It defines a private method
of that name, which returns the collaborator. The block is the default.

```ruby
stage def charge
  order = need(:order) { orders.find(@order_id) }
  charge_id = gateway.charge(amount_cents: order.total_cents, card_token: order.card_token)
  order.record_payment(charge_id)
end

stage def send_to_printer
  print_queue.perform_later(@order_id)
end

companion(:orders) { Order }
companion(:gateway) { PaymentGateway }
companion(:print_queue) { SubmitPrintJobJob }
```

`Order` is a companion too, named `orders`, because the journey calls `find`
on it.

In the app each method returns its default.

### A spec supplies the companion

On the bench a companion is only what the spec supplies. The example of the
last section, unchanged, now stops at `gateway.charge`:

```
Journeys::Journey::UnmetCompanion:
  companion :gateway for Fulfillment: nothing on this isolated scout answers it; register bench.companion(:gateway) { … } in JourneyTestBenchSupport.configure, or accompany(:gateway) { … }
```

Its stub is still on `PaymentGateway`, and the stage no longer goes there.
The bench calls the run it drives a scout. `accompany` puts an object in a
companion's place by name:

```ruby
RSpec.describe Fulfillment, type: :journey do
  it "fails, for the reason the journey declares" do
    declining = Class.new { def self.charge(**) = raise(PaymentGateway::CardDeclined) }
    accompany(:gateway) { declining }
    provide(:order) { Order.new(total_cents: 1600, card_token: "tok_visa") }

    run = walk(:charge, given: { order_id: 7 }, expect: be_failed)

    expect(run.error).to eq(:card_declined)
  end
end
```

The gateway of this example is a class with one method. No constant is
stubbed, no row is written, and the real gateway is not called.

## The hand-off is an `enact`

`send_to_printer` changes the world: it puts a job on the queue. Nothing in
the run says that it did. A spec learns of it by reading the queue, as
chapter 2's does:

```ruby
RSpec.describe Fulfillment do
  let(:order) { create_order(total_cents: 1600) }

  before { allow(PaymentGateway).to receive(:charge).and_return("ch_123") }

  it "hands a charged order to the printer" do
    run = Fulfillment.new(order_id: order.id).traverse

    expect(run).to be_succeeded
    expect(SubmitPrintJobJob).to have_been_enqueued.with(order.id)
  end
end
```

The claim is about Active Job's test queue, and holds for as long as the
hand-off is a job of that class.

`enact(:name, key: value) { |key:| ... }`, called in a stage, hands an effect
to the world under a name. The keywords are the payload. The block is the
action, and it receives the payload.

```ruby
stage def send_to_printer
  enact(:request_printing, order_id: @order_id) { |order_id:| print_queue.perform_later(order_id) }
end
```

The job is enqueued as before, and the run has a record of the handover.

```ruby
run = Fulfillment.new(order_id: order.id).traverse
run.enacted?(:request_printing)   # => true
```

On the bench the action is not run. The handover is recorded with its
payload, and the example reads the record:

```ruby
RSpec.describe Fulfillment, type: :journey do
  it "hands a charged order to the printer" do
    order = create_order(total_cents: 1600)
    provide(:order) { order }
    accompany(:gateway) { PaymentGateway }

    run = walk(:send_to_printer, given: { order_id: order.id }, expect: :arrive)

    expect(run).to have_enacted(:request_printing).with(order_id: order.id)
    expect(SubmitPrintJobJob).not_to have_been_enqueued
  end
end
```

**`have_enacted(:name).with(...)`** reads the record of effects handed over.
The example states what the journey decided: which effect, with which
payload. It supplies no `print_queue`, and none is asked for, because the
block did not run. The last line is there to show that; an example would not
keep it.

`walk(:send_to_printer)` runs `charge` on its way. That stage still pays and
files the payment itself, so the example gives it a saved order and the real
gateway, which in this app is a simulation. The section on `transact` removes
both.

The name is a symbol, and Ruby does not check a symbol. This stage runs, and
enqueues the job:

```ruby
stage def send_to_printer
  enact(:request_printng, order_id: @order_id) { |order_id:| print_queue.perform_later(order_id) }
end
```

```ruby
run.finished?                     # => true
run.enacted?(:request_printing)   # => false
```

Every reader of the name is wrong from then on, and nothing raises.

`enact def` moves the action out of the stage and makes the name a method.

```ruby
stage def send_to_printer
  request_printing(order_id: @order_id)
end

enact def request_printing!(order_id:) = print_queue.perform_later(order_id)
```

The method with the bang is the action: the block of the inline form, with
the same parameters. The declaration generates a second method without the
bang, `request_printing`, and that is the one the stage calls. The generated
method does what the inline `enact` did: it hands the action over under the
name `:request_printing`, with the keywords as the payload.

The example above passes unchanged: the name and the payload are the same.

A misspelt call is now a call to a method that does not exist.

```ruby
run = Fulfillment.new(order_id: order.id).traverse
# => #<Fulfillment stage: :send_to_printer>
run.error
# => #<NoMethodError: undefined method 'request_printng' for an instance of Fulfillment>
```

For that reason a stage calls the generated method of a declared effect, and
does not write `enact(:request_printing, ...)` beside the declaration. The
symbol form would still work, and would give the check up again.

An `enact` returns `nil`. If the journey needs something back from an effect,
the effect is not an `enact`.

## The charge is a `transact`

The charge is an effect too. Written as an `enact` in the stage, its action
files the charge id itself, since an `enact` returns nothing to the stage:

```ruby
stage def charge
  order = need(:order) { orders.find(@order_id) }
  enact(:charge_card, order_id: @order_id, amount_cents: order.total_cents, card_token: order.card_token) do |order_id:, amount_cents:, card_token:|
    charge_id = gateway.charge(amount_cents:, card_token:)
    orders.find(order_id).record_payment(charge_id)
  end
end
```

This runs, and an order placed with it is charged and marked paid. It has one
fault. An `enact` is handed over every time the stage reaches it, and a stage
that snags is run again from its first line. At this tag nothing follows the
call in `charge`, so nothing can snag after it. Chapter 4 adds a line that
can. To see what happens then, add one by hand, as the last line of the
stage, that raises the first time the stage is entered:

```ruby
  raise "raised by hand, the first time" if (@entries = @entries.to_i + 1) == 1
end
```

```ruby
run = Fulfillment.new(order_id: order.id).traverse
# => #<Fulfillment stage: :charge>
run.error
# => #<RuntimeError: raised by hand, the first time>
run.traverse
# => #<Fulfillment stage: :finished>
PaymentGateway::Charge.succeeded.count
# => 2
```

The card is charged twice.

A `transact` is an effect that answers, and that is handed over once. The
first ask in a run executes the action and records what it answered, its
receipt, in the run's ledger of effects. A later ask in the same run returns
the recorded receipt and does not execute the action.

```ruby
stage def charge
  order = need(:order) { orders.find(@order_id) }
  transact(:charge_card, as: Symbol, order_id: @order_id, amount_cents: order.total_cents, card_token: order.card_token) do |order_id:, amount_cents:, card_token:|
    charge_id = gateway.charge(amount_cents:, card_token:)
    orders.find(order_id).record_payment(charge_id)
    :charged
  end
end
```

The stage differs from the last in three places: the word `transact`, the
keyword `as: Symbol`, and the last line of the block. `as:` names the type of
the receipt. It is not part of the payload, and the block does not receive
it. The value of the block is the receipt.

With the same line added by hand, the same four calls end with one charge:

```ruby
PaymentGateway::Charge.succeeded.count
# => 1
```

The second entry to the stage asked again. The ledger answered `:charged`,
and the block did not run.

A receipt records that something was done, and is kept small on purpose: it
is an `Integer`, a `Symbol`, or a `Data` whose members are integers, booleans
or `nil`. The gateway's charge id is a `String`, so it cannot be the receipt.
The action files the charge id where it belongs, on the order, and answers
`:charged`.

### A spec provides the receipt

Chapter 2's example of the charge stubs the gateway and asks the stub what it
received:

```ruby
RSpec.describe Fulfillment do
  let(:order) { create_order(total_cents: 1600) }

  before { allow(PaymentGateway).to receive(:charge).and_return("ch_123") }

  it "charges the order total to the card" do
    Fulfillment.new(order_id: order.id).traverse

    expect(PaymentGateway).to have_received(:charge).with(amount_cents: 1600, card_token: "tok_visa")
  end
end
```

On the bench a `transact` is not run. The spec provides its receipt, by the
name of the effect, and the handover is recorded as an `enact`'s is:

```ruby
RSpec.describe Fulfillment, type: :journey do
  it "charges the order total to the card" do
    provide(:order) { Order.new(total_cents: 1600, card_token: "tok_visa") }
    provide charge_card: :charged

    run = walk(:charge, given: { order_id: 7 }, expect: :send_to_printer)

    expect(run).to have_enacted(:charge_card).with(order_id: 7, amount_cents: 1600, card_token: "tok_visa")
  end
end
```

`provide charge_card: :charged` is `provide(:charge_card) { :charged }`. The
gateway is neither stubbed nor accompanied, because the action that calls it
does not run. The order is unsaved again, because the stage no longer files
anything on it.

Against the stage above, the bench refuses the example:

```
Journeys::Journey::Diagnostics::Complaint:
  Fulfillment handed over :charge_card, which its class never declares — a manifest is worth having only when it is complete; declare it with `enact def charge_card!` or `transact def charge_card!`
```

The class declares one effect, `request_printing`. The bench reads the
effects a class declares as the list of everything the journey hands over,
and the sweep is drawn from that list. A handover under a name the list does
not have is refused. A class that declares no effect makes no such list,
which is why the inline `enact` of the last section was accepted.

### The `transact` is declared

`transact def` declares the effect, as `enact def` does. The block becomes
the method with the bang, and the stage calls the generated method without
it.

```ruby
stage def charge
  order = need(:order) { orders.find(@order_id) }
  charge_card(order_id: @order_id, amount_cents: order.total_cents, card_token: order.card_token)
end

docket to: Symbol
transact def charge_card!(order_id:, amount_cents:, card_token:)
  charge_id = gateway.charge(amount_cents:, card_token:)
  orders.find(order_id).record_payment(charge_id)
  :charged
end
```

`docket` sets options for the declaration that follows it. Its `to: Symbol`
is the `as: Symbol` of the inline form: the type of the receipt, which a
`transact` must name.

The name and the payload are the same, so the example passes as it is
written, and the line added by hand still ends with one charge.

The declaration moves one check earlier. A type that no receipt may have,
written inline, is refused when the stage first runs:

```
Journeys::Journey::StageError:
  transact :charge_card for Fulfillment: transact :charge_card: as: String is no answer type. An answer is the receipt of an attempt, so it is small: answer an Integer, a Symbol, or a Data report of Integers and flags (ADR-0041)
```

Written on a docket, it is refused when the class is loaded, before any run
exists.

The example of the printer loses its row and its gateway as the example of
the charge did:

```ruby
it "hands a charged order to the printer" do
  provide(:order) { Order.new(total_cents: 1600, card_token: "tok_visa") }
  provide charge_card: :charged

  run = walk(:send_to_printer, given: { order_id: 7 }, expect: :arrive)

  expect(run).to have_enacted(:request_printing).with(order_id: 7)
end
```

A `transact` that is asked and not provided fails the example. Without the
`provide charge_card:` line:

```
Journeys::Journey::UnmetNeed:
  unprovided transact :charge_card for Fulfillment — provide its answer, or pass it through
```

The run of this chapter is still in memory, so its ledger lasts only as long
as the object does. Chapter 4 stores it, and says exactly when.

The need for the order is still written where it is asked. `charge` is its
only reader, so it stays there.

## The journey, declared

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
    order = need(:order) { orders.find(@order_id) }
    charge_card(order_id: @order_id, amount_cents: order.total_cents, card_token: order.card_token)
  end

  stage def send_to_printer
    request_printing(order_id: @order_id)
  end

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

The stages keep the decisions and have lost the calls. A companion is used
in the default of a need or in an action, and nowhere else.

The class reads top to bottom in a fixed order: facts about the whole journey
(`fail_on`), then the stages, then companions, and effects. The stages come
before the declarations they call, because they are the table of contents.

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

The sections above met the bench one handle at a time: `provide` for a need,
`accompany` for a companion, `have_enacted` for an effect, `provide` again for
a `transact`. This section gathers the rules and adds what a whole spec file
wants.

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
        T2 --> M2[record of handovers]
        S2 --> E2[enact :request_printing] --> M2
    end
```

### The group states it once

Each example above builds the journey with `given: { order_id: 7 }` and
answers `order` with the same unsaved order. At the group level `given` and
`provide` say both once, for every walk in the group.

```ruby
RSpec.describe Fulfillment, type: :journey do
  given { { order_id: 7 } }

  provide(:order) { Order.new(total_cents: 1600, card_token: "tok_visa") }

  it "charges the order total to the card" do
    provide charge_card: :charged

    run = walk(:charge, expect: :send_to_printer)

    expect(run).to have_enacted(:charge_card).with(order_id: 7, amount_cents: 1600, card_token: "tok_visa")
  end

  it "hands a charged order to the printer" do
    provide charge_card: :charged

    run = retrace

    expect(run).to be_succeeded
    expect(run).to have_enacted(:request_printing).with(order_id: 7)
  end

  it "has not reached the printer when the charge is done" do
    provide charge_card: :charged

    run = retrace(to: :send_to_printer)

    expect(run).to be_past_charge
    expect(run).not_to have_enacted(:request_printing)
  end
end
```

The three examples pass. `retrace` drives a run to its end, and
`retrace(to: :stage)` stops it standing on that stage. A fourth example,
which the bench adds to the group, fails; it is described below.

Each example begins with the same line, and every example that walks past
`charge` will begin with it too. The line says how a walk of this journey
goes, which is a fact about the group and not about one example.

A `travelog` states it once: the story of one whole walk, with each answer
laid down at the point where the walk reads it.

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

The words this file adds to those of the earlier sections:

- **`given { { order_id: 7 } }`** is the `given:` of every walk in the group.
- **`provide(:order) { ... }`** at the group level answers the need for every
  walk in the group. A `provide` inside an example answers for that example.
  A block that raises makes the need or `transact` raise, which is how the
  declined card is now stated: no gateway is supplied to decline it.
- **`travelog :default`** is the story of one whole walk: which answers are
  laid down, and when. The answer for `charge_card` is provided once the walk
  stands on `charge`, the stage that asks for it. With no travelog the walk is
  a plain `traverse`, and each example provides what it reads, as above.
- **`retrace`** replays the travelog and returns the run.
- **`walk(:stage, expect:)`** replays the travelog up to a stage, then runs
  that one stage. The example provides the answers that stage reads, which is
  why the first example keeps its `provide` line.
- **`continue(expect:)`** runs the stage the run stands on.
- **`fail_at(:name, with: Error, once: true)`** makes the named need or effect
  raise the next time it is asked, once. It is called after `retrace`.

The bench is strict. The refusals of the earlier sections are its rule: an
example fails if it provides an answer that nothing reads, if a stage calls a
companion the example did not supply, or if a stage asks for an answer that
was not provided.

The bench adds one example to a group that has a `given` or a travelog,
"retraces :default to its end". It replays the default travelog with the real
actions of its `enact`s running. In this group it enqueues a real
`SubmitPrintJobJob` on the test queue. It has no example body to provide
answers in, so it reads them from the travelog. In the group with no
travelog, above, it was the one example that failed: nothing answered
`charge_card`, so the action ran, and looked for order 7.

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
86 examples, 1 failure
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

## The four forms

| Form | Started in a stage as | States | The stage calls |
|---|---|---|---|
| `need(:name) { default }`, in the stage | the read itself | a fact the journey reads from the world | `need(:name) { default }` |
| `companion(:name) { default }` | a constant | a collaborator the journey talks to | `name` |
| `enact def name!(...)` | `enact(:name, ...) { }` | an effect the journey hands to the world, with nothing read back | `name(...)` |
| `transact def name!(...)` | `transact(:name, as: Type, ...) { }`, and before that an `enact` | an effect whose answer the journey reads, and which must not be repeated | `name(...)` |

Each form puts a name between the stage and the world. In production the name
resolves to the block or method written beside it. In a spec the bench
resolves it.

## State of the app

- Journeys: `Fulfillment`, in memory, built from an order id. One need
  (`order`), asked in the `charge` stage, three companions (`orders`,
  `gateway`, `print_queue`), one `transact` (`charge_card`), one `enact`
  (`request_printing`).
- Service objects: `PlaceOrder`, `SubmitPrintJob`, `CheckPrintJob`,
  `BuyShippingLabel`, `CancelOrder`.
- Jobs: `SubmitPrintJobJob`, `PollPrintJobJob`, `ShipOrderJob`.
- Specs: 86 examples. `fulfillment_spec.rb` and `place_order_spec.rb` contain
  no `allow` or `instance_double`. The specs for the remaining services and
  jobs are unchanged.
