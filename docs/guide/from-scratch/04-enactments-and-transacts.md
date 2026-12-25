# 4. Enactments and transacts

This chapter names every change `Fulfillment` makes to the world. It starts
with the mailer call in `confirm`, hands it over under a name with `enact`,
and then declares it, so that the stage calls a method. An effect that must
happen once gets a `docket`. The charge is an effect whose answer the stage
needs, and becomes a `transact`, which a run performs once and remembers: in
the stage first, and then declared. The charge carries an idempotency key,
and the gateway's charge id is read back as a need. With the changes named,
the bench records each one, and the journey's examples stop looking at tables
and mail queues. Each declared change then gets one example that runs it for
real.

## An effect in a stage

`confirm` at `scratch-03` changes the world twice.

<!-- snippet: examples/smallpress-greenfield/app/journeys/fulfillment.rb @ scratch-03 -->
```ruby
  stage def confirm
    order = self.order
    order.record_printing
    mailer.confirmation(order).deliver_later
  end
```

Each change is a call in the middle of the stage. The run keeps no record that
it sent the mail. A spec learns of it by reading the mail queue, as chapter
3's does:

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-03 -->
```ruby
  it "confirms a charged order to the customer" do
    expect { walk(:confirm, expect: :arrive) }.to have_enqueued_mail(OrderMailer, :confirmation).with(order)

    expect(order.reload.print_vendor).to eq("staple-and-fold")
  end
```

The claim is about Action Mailer's test queue, and the group accompanies the
real mailer so that there is a queue to read.

## The effect gets a name

`enact` hands an effect over under a name.

```ruby
stage def confirm
  order = self.order
  order.record_printing
  enact(:send_confirmation, order_id: @order_id) { |order_id:| mailer.confirmation(orders.find(order_id)).deliver_later }
end
```

`enact(:send_confirmation, order_id: @order_id) { ... }` runs the block, and
records that the effect named `send_confirmation` was handed over. The
keywords are the effect's **payload**, and the block receives them.

The mail is sent as before. The run now knows that it sent it:

```ruby
run = Fulfillment.new(order_id: order.id).traverse

run.enacted?(:send_confirmation)                      # => true
run.enacted?(:send_confirmation, order_id: order.id)  # => true
run.enacted?(:charge_card)                            # => false
```

On the bench the effect is recorded and its block is not run. The same
example states the handover, in a group that supplies no mailer:

```ruby
RSpec.describe Fulfillment, type: :journey do
  provide(:order) { create_order(total_cents: 1600) }
  given { { order_id: order.id } }

  accompany(:gateway) { PaymentGateway }

  it "confirms a charged order to the customer" do
    run = walk(:confirm, expect: :arrive)

    expect(run).to have_enacted(:send_confirmation).with(order_id: order.id)
  end
end
```

**`have_enacted(:name).with(...)`** reads the record of effects handed over.
The example states what the journey decided: which effect, with which
payload. The mail queue is not read, and no `mailer` is asked for, because
the block did not run.

An `enact` returns `nil`. The effect goes one way, from the journey to the
world.

## Declaring the effect

The name of the inline form is a symbol written in the stage. A misspelt
symbol is another effect:

```ruby
enact(:send_confirmatoin, order_id: @order_id) { |order_id:| mailer.confirmation(orders.find(order_id)).deliver_later }
```

The mail is sent, the run finishes, and the ledger holds `send_confirmatoin`.
Code that asks `enacted?(:send_confirmation)` is told `false`, and nothing
reports the mistake.

`enact def` declares the effect on the class and gives the stage a method to
call.

```ruby
stage def confirm
  record_printing(order_id: @order_id)
  send_confirmation(order_id: @order_id)
end
# ...
enact def record_printing!(order_id:) = orders.find(order_id).record_printing
enact def send_confirmation!(order_id:) = mailer.confirmation(orders.find(order_id)).deliver_later
```

The method with the bang is the **action**: the block of the inline form,
written as a method. The declaration generates a second method without the
bang, `send_confirmation`, and that is the one the stage calls.
`send_confirmation(order_id: @order_id)` does what
`enact(:send_confirmation, order_id: @order_id) { ... }` did: it runs the
action and records the handover. The name and the payload are the same, so
the example above passes as it stands.

A stage calls the generated method, and not `enact(:send_confirmation, ...)`,
because Ruby checks a method name. A misspelt call does not hand over an
effect of another name. It raises, and the run snags on the stage with the
error:

```
NoMethodError: undefined method 'send_confirmatoin' for an instance of Fulfillment
```

Filing the print vendor on the order is declared in the same way. The stage
does not read the order: each action finds it by the id in its payload.

A call that leaves a payload keyword out is refused before the action runs.
With `send_confirmation` called bare:

```
Journeys::Journey::StageError:
  enact :send_confirmation for Fulfillment: payload is missing required keyword(s) [:order_id]
```

A `transact`, which a later section declares, is held to its keywords in the
same way.

## An effect that happens once

A stage that snags is run again from its first line, and every effect above
the snag is handed over again. The bench can make a stage raise as it ends.
This example does, then drives the stage again:

```ruby
it "confirms once when the stage is driven twice" do
  retrace(to: :confirm)
  fail_at(:confirm, with: IOError, once: true, after: :body)

  continue(expect: be_snagged)
  run = continue(expect: :arrive)

  expect(run).to have_enacted(:send_confirmation).once
end
```

```
expected Fulfillment to have enacted :send_confirmation once, but found 2. Recorded:
  (order_id: 1)
  (order_id: 1)
```

`.once` counts the handovers on the record, as `.exactly(2).times` does. Two
handovers are two mails to the customer. `record_printing` ran twice as
well, which does no harm: it files the same vendor both times.

`docket` sets options for the declaration that follows it.

```ruby
docket unique_by: :order_id
enact def send_confirmation!(order_id:) = mailer.confirmation(orders.find(order_id)).deliver_later
```

`unique_by: :order_id` says that the effect happens once for each order. The
handover is entered in the ledger under the order's id, and a handover the run
already holds for that key is skipped. With the docket the example passes.

## An effect with an answer

`charge` at `scratch-03` also changes the world twice, and the second change
uses what the first one answered.

<!-- snippet: examples/smallpress-greenfield/app/journeys/fulfillment.rb @ scratch-03 -->
```ruby
  stage def charge
    order = self.order
    charge_id = gateway.charge(amount_cents: order.total_cents, card_token: order.card_token)
    order.record_payment(charge_id)
  end
```

Both calls become `enact`s, as the two in `confirm` did.

```ruby
stage def charge
  order = self.order
  charge_id = charge_card(order_id: @order_id, amount_cents: order.total_cents, card_token: order.card_token)
  record_payment(order_id: @order_id, charge_id:)
end
# ...
enact def charge_card!(order_id:, amount_cents:, card_token:) = gateway.charge(amount_cents:, card_token:)
enact def record_payment!(order_id:, charge_id:) = orders.find(order_id).record_payment(charge_id)
```

This does not work. An `enact` returns `nil`, so the card is charged and the
order is filed as paid with no charge id:

```ruby
run = Fulfillment.new(order_id: order.id).traverse
# => #<Fulfillment stage: :finished>
PaymentGateway::Charge.succeeded.count  # => 1
order.reload.payment_charge_id          # => nil
```

It also charges twice. An example that makes `record_payment` raise once, and
drives the stage again, counts the handovers of `charge_card`:

```
expected Fulfillment to have enacted :charge_card once, but found 2. Recorded:
  (order_id: 1, amount_cents: 1600, card_token: "tok_visa")
  (order_id: 1, amount_cents: 1600, card_token: "tok_visa")
```

`unique_by:` would stop the second charge, and the stage would still have no
answer. The charge is an effect that must not happen twice, and whose answer
the stage reads, the same on every ask. That is a `transact`.

`transact`, called in a stage, is written as the inline `enact` was, with one
keyword more.

```ruby
stage def charge
  order = self.order
  transact(:charge_card, as: Symbol, amount_cents: order.total_cents, card_token: order.card_token) do |amount_cents:, card_token:|
    gateway.charge(amount_cents:, card_token:).then { :charged }
  end
end
```

A `transact` is an `enact` that answers. The value of the block is the
answer, its **receipt**. `as:` names the type of the receipt; it is not part
of the payload, and the block does not receive it. The first ask in a run
executes the block and records the receipt in the run's ledger of effects. A
later ask in the same run returns the recorded receipt and does not execute
the block.

To see it, add a last line to the stage that raises the first time the stage
is entered, and drive the run twice:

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
# => 1
```

The stage ran twice and asked twice. Each ask returned `:charged`, and the
card was charged once.

### The transact is declared

The inline form does not pass the bench in this class. The class declares
its other effects, and the bench reads the effects a class declares as the
list of everything the journey hands over. An example that walks `charge` is
refused:

```
Journeys::Journey::Diagnostics::Complaint:
  Fulfillment handed over :charge_card, which its class never declares — a manifest is worth having only when it is complete; declare it with `enact def charge_card!` or `transact def charge_card!`
```

`transact def` declares the effect, as `enact def` does.

```ruby
docket unique_by: :order_id, to: Symbol
transact def charge_card!(order_id:, amount_cents:, card_token:, idempotency_key:)
  gateway.charge(amount_cents:, card_token:, idempotency_key:).then { :charged }
end
```

The block is now the method with the bang. The `to: Symbol` of the docket is
the `as: Symbol` of the inline form: the type of the receipt, which a
`transact` must name.

The declaration can say two things the inline form cannot.

- An inline `transact` takes no docket. It has one address in the ledger, its
  name, and every ask of that name in a run is the same ask, whatever its
  payload. `unique_by: :order_id` enters the handover in the ledger under the
  order's id, and a `transact` is answered once for each such entry.
- A type that no receipt may have is refused inline when the stage first
  asks. On a docket it is refused when the class loads, as the section on the
  charge id shows.

The stage calls the generated method, and sends the order's reference as the
gateway's idempotency key. The section on charging once, below, says what the
key is for.

```ruby
stage def charge
  order = self.order
  charge_card(order_id: @order_id, amount_cents: order.total_cents, card_token: order.card_token, idempotency_key: order.reference)
end
```

The call returns `:charged`. The stage has a receipt and still no charge id
to file; the next section finds one.

### A spec provides the receipt

Chapter 3's example of the charge accompanies the real gateway and reads its
table of charges:

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-03 -->
```ruby
  it "charges the order total to the card, and files the charge on the order" do
    walk(:charge, expect: :confirm)

    charge = PaymentGateway::Charge.succeeded.sole
    expect(charge).to have_attributes(amount_cents: 1600, card_token: "tok_visa")
    expect(order.reload.payment_charge_id).to eq(charge.reference)
  end
```

On the bench a `transact` is not run. The spec provides its receipt, by the
name of the effect, and the handover is recorded as an `enact`'s is:

```ruby
RSpec.describe Fulfillment, type: :journey do
  provide(:order) { create_order(total_cents: 1600) }
  given { { order_id: order.id } }

  it "charges the order total to the card, under the order's reference" do
    provide charge_card: :charged

    run = walk(:charge, expect: :confirm)

    expect(run).to have_enacted(:charge_card)
      .with(order_id: order.id, amount_cents: 1600, card_token: "tok_visa", idempotency_key: order.reference)
  end
end
```

`provide charge_card: :charged` is `provide(:charge_card) { :charged }`. The
group accompanies no gateway, because the action that calls it does not run.

A `transact` that is asked and not provided fails the example. Without the
`provide` line:

```
Journeys::Journey::UnmetNeed:
  unprovided transact charge_card[1] for Fulfillment — provide its answer, or pass it through
```

`charge_card[1]` is the effect and its `unique_by:` key.

### The charge id is a need

The receipt cannot be the gateway's charge id. A class that declares
`to: String` does not load:

```
ArgumentError: transact :charge_card: to: String is no answer type. An answer is the receipt of an attempt, so it is small: answer an Integer, a Symbol, or a Data report of Integers and flags (ADR-0041)
```

A receipt records that something was done, and is kept small on purpose: it
is an `Integer`, a `Symbol`, or a `Data` whose members are integers, booleans
or `nil`. The ledger is kept for the life of the run and beyond, and holds no
customer data and no provider's payload. So the action answers `:charged`.

The charge id is a fact the gateway can tell again. The journey asks for it,
with a need of the form chapter 3 built.

```ruby
need(:charge_id) { |idempotency_key| gateway.find_charge(idempotency_key) }
```

```ruby
record_payment(order_id: @order_id, charge_id: need(:charge_id, order.reference))
```

`need(:charge_id, order.reference)` asks for one instance of the need: the
charge id for this reference. The second argument is the instance, and the
default block receives it. The ask is written in the stage, and not as a bare
`charge_id`, because it takes an argument the stage holds.

A spec answers this need as it answers any other, by name. The example of the
charge gains a second answer, and a second example states where the id goes:

```ruby
it "files the gateway's charge id on the order" do
  provide charge_card: :charged, charge_id: "ch_123"

  run = walk(:charge, expect: :confirm)

  expect(run).to have_enacted(:record_payment).with(order_id: order.id, charge_id: "ch_123")
end
```

`provide charge_id: "ch_123"` answers the need for every instance. The id is
a string the spec made up; no gateway was asked for it.

## The journey

<!-- snippet: examples/smallpress-greenfield/app/journeys/fulfillment.rb @ scratch-04 -->
```ruby
  stage def charge
    order = self.order
    charge_card(order_id: @order_id, amount_cents: order.total_cents, card_token: order.card_token, idempotency_key: order.reference)
    record_payment(order_id: @order_id, charge_id: need(:charge_id, order.reference))
  end

  stage def confirm
    record_printing(order_id: @order_id)
    send_confirmation(order_id: @order_id)
  end

  need(:order) { orders.find(@order_id) }
  need(:charge_id) { |idempotency_key| gateway.find_charge(idempotency_key) }

  companion(:orders) { Order }
  companion(:gateway) { PaymentGateway }
  companion(:mailer) { OrderMailer }

  docket unique_by: :order_id, to: Symbol
  transact def charge_card!(order_id:, amount_cents:, card_token:, idempotency_key:)
    gateway.charge(amount_cents:, card_token:, idempotency_key:).then { :charged }
  end

  enact def record_payment!(order_id:, charge_id:) = orders.find(order_id).record_payment(charge_id)
  enact def record_printing!(order_id:) = orders.find(order_id).record_printing

  docket unique_by: :order_id
  enact def send_confirmation!(order_id:) = mailer.confirmation(orders.find(order_id)).deliver_later
end
```

The stages now read as the process: charge the card, record the payment,
record the printing, send the confirmation. No stage mentions a companion.
The effects come last in the class, after the companions they use.

`charge` does three things, one at a time, and each action is one statement.

- **`charge_card`** charges the card and answers `:charged`. It sends the
  order's reference, `SP-000012`, as the idempotency key.
- **`need(:charge_id, order.reference)`** reads the gateway's id for that
  charge.
- **`record_payment`** files the id on the order.

```mermaid
classDiagram
    class Fulfillment {
        order_id
        charge()
        confirm()
    }
    class order {
        <<need>>
    }
    class charge_id {
        <<need>>
        by idempotency key
    }
    class charge_card {
        <<transact>>
        answers :charged
    }
    class record_payment {
        <<enact>>
    }
    class record_printing {
        <<enact>>
    }
    class send_confirmation {
        <<enact>>
        once for an order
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
    Fulfillment ..> order : charge reads
    Fulfillment ..> charge_card : charge hands over
    Fulfillment ..> charge_id : charge reads
    Fulfillment ..> record_payment : charge hands over
    Fulfillment ..> record_printing : confirm hands over
    Fulfillment ..> send_confirmation : confirm hands over
    order ..> orders
    charge_id ..> gateway
    charge_card ..> gateway
    record_payment ..> orders
    record_printing ..> orders
    send_confirmation ..> mailer
```

### The ledger

Each handover is entered in the run's ledger. A run answers questions about
it.

```ruby
run = Fulfillment.new(order_id: order.id).traverse(to: :confirm)

run.enacted?(:charge_card)                      # => true
run.enacted?(:charge_card, order_id: order.id)  # => true
run.enacted?(:send_confirmation)                # => false
run.enacted_at(:record_payment)                 # => "2026-12-25T20:02:41Z"
```

The ledger holds names, keys, times and receipts. It records that the journey
handed something over, and when. It does not record what the world did with
it: an entry for `send_confirmation` means the mail was given to the mail
queue.

## Charging once

Chapter 3 ended with a stage that charged again whenever it was driven again.
Two things now stand in the way of a second charge.

```mermaid
sequenceDiagram
    participant F as Fulfillment, stage charge
    participant L as the run's ledger
    participant G as PaymentGateway
    participant O as orders row

    F->>G: charge_card: charge, key SP-000012
    G-->>F: ch_123
    F->>L: charge_card, order 12, :charged
    F->>G: need charge_id: find_charge(SP-000012)
    G-->>F: ch_123
    F->>O: record_payment(ch_123)
    O--xF: ConnectionTimeoutError
    Note over F: snagged at charge, driven again
    F->>L: charge_card for order 12?
    L-->>F: :charged
    Note over F,G: the gateway is not called
    F->>G: need charge_id: find_charge(SP-000012)
    G-->>F: ch_123
    F->>O: record_payment(ch_123)
```

**The ledger stops a second call once the handover is recorded.** If
`record_payment` raises, the run snags on `charge` with `charge_card` in its
ledger. The retry runs the stage from its first line, `charge_card` answers
`:charged` from the ledger, the need reads the id again, and `record_payment`
files it. The stage is written to be run again: every line of it either
checks the ledger first or is harmless to repeat.

**The key covers a charge the ledger does not hold.** The ledger of this
chapter's run is in memory, and lasts as long as the object does. A charge
the gateway made for a run that is gone, or whose receipt was never recorded,
is unknown to any ledger. The gateway answers a key it has seen with the
charge it already made, and takes no more money. Chapter 5 stores the run and
its ledger in a table, shows the exact moment the key is needed, and proves
it with a spec that stops the process there.

## What an action may do

Every action in `Fulfillment` is one statement. That is a rule, and it has
reasons.

- An action calls one collaborator, once. A loop over effects belongs in the
  stage, around a one-line effect.
- An action writes nothing on the journey: no instance variable. The bench
  does not run actions, and a `unique_by:` effect skips its action on a
  repeat, so a value set in an action is absent on both paths.
- An action has no `rescue`. An error leaves the handover unrecorded and goes
  to the stage, where `fail_on` or the stage itself deals with it.
- An action does not end the run. Only a stage calls `fail!`.
- An `enact` returns `nil`. If the journey needs anything back, the effect is
  a `transact`, or the answer is read as a need.

An effect goes one way: from the journey to the world. What comes back, comes
back through a receipt or a need.

## The bench records effects

Inside a `type: :journey` group, chapter 3's two rules gain two more:

- an `enact` is recorded and its action is not run, as the example of
  `send_confirmation` showed;
- a `transact` answers what the spec provides, and is recorded, as the
  example of `charge_card` showed.

```mermaid
flowchart LR
    subgraph production
        S1[stage] --> T1["transact :charge_card"] --> A1["charge_card!"] --> G1[PaymentGateway]
        S1 --> N1["need :charge_id"] --> D1["gateway.find_charge"] --> G1
        S1 --> E1["enact :record_payment"] --> A2["record_payment!"] --> DB1[(orders)]
    end
    subgraph bench["type: :journey"]
        S2[stage] --> T2["transact :charge_card"] --> P1["provide charge_card: :charged"]
        T2 --> J[record of handovers]
        S2 --> N2["need :charge_id"] --> P2["provide charge_id: ch_123"]
        S2 --> E2["enact :record_payment"] --> J
    end
```

### Each example provides its answers

The two examples of the charge, above, each provide the answers their walk
reaches. So must an example that only passes through `charge` on its way
elsewhere.

```ruby
RSpec.describe Fulfillment, type: :journey do
  provide(:order) { create_order(total_cents: 1600) }
  given { { order_id: order.id } }

  it "confirms a charged order to the customer" do
    provide charge_card: :charged, charge_id: "ch_123"

    run = walk(:confirm, expect: :arrive)

    expect(run).to have_enacted(:record_printing).with(order_id: order.id)
    expect(run).to have_enacted(:send_confirmation).with(order_id: order.id)
  end

  it "has confirmed nothing when the charge is done" do
    provide charge_card: :charged, charge_id: "ch_123"

    run = retrace(to: :confirm)

    expect(run).to be_past_charge
    expect(run).not_to have_enacted(:send_confirmation)
  end
end
```

These two examples are not about the charge. Each provides the charge's
answers only to get past `charge`, and every later example that walks beyond
that stage would do the same.

### The travelog lays the answers down

The way past `charge` is the same for every example, so it is told once, in
the travelog.

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-04 -->
```ruby
RSpec.describe Fulfillment, type: :journey do
  provide(:order) { create_order(total_cents: 1600) }
  given { { order_id: order.id } }

  travelog :default do
    traverse to: :charge
    provide charge_card: :charged, charge_id: "ch_123"
    traverse
  end

  it "charges the order total to the card, under the order's reference" do
    provide charge_card: :charged, charge_id: "ch_123"

    run = walk(:charge, expect: :confirm)

    expect(run).to have_enacted(:charge_card)
      .with(order_id: order.id, amount_cents: 1600, card_token: "tok_visa", idempotency_key: order.reference)
  end

  it "files the gateway's charge id on the order" do
    provide charge_card: :charged, charge_id: "ch_123"

    run = walk(:charge, expect: :confirm)

    expect(run).to have_enacted(:record_payment).with(order_id: order.id, charge_id: "ch_123")
  end

  it "confirms a charged order to the customer" do
    run = walk(:confirm, expect: :arrive)

    expect(run).to have_enacted(:record_printing).with(order_id: order.id)
    expect(run).to have_enacted(:send_confirmation).with(order_id: order.id)
  end

  it "has confirmed nothing when the charge is done" do
    run = retrace(to: :confirm)

    expect(run).to be_past_charge
    expect(run).not_to have_enacted(:send_confirmation)
  end
```

The travelog now lays answers down as it goes. The answers for the `charge`
stage are provided once the walk stands on `charge`, the stage that asks for
them. `walk(:confirm)` and `retrace(to: :confirm)` replay the travelog through
that line, so the last two examples provide nothing. `walk(:charge)` replays
the travelog only as far as `charge`, before the answers are laid down, and
then runs the stage. An example that walks one stage states that stage's
answers itself, as the first two do.

No example reaches the gateway, the mail queue or, after the order is created,
the database. What an example asserts is what the journey decided: which
effect, with which payload.

### Outcomes

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-04 -->
```ruby
  it "fails when the card is declined" do
    provide(:charge_card) { raise PaymentGateway::CardDeclined }

    run = walk(:charge, expect: be_failed)

    expect(run.error).to eq(:card_declined)
    expect(run).not_to have_enacted(:record_payment)
  end

  it "snags when the gateway times out, and charges when driven again" do
    retrace(to: :charge)
    fail_at(:charge_card, with: PaymentGateway::Timeout, once: true)
    provide charge_card: :charged, charge_id: "ch_123"

    run = continue(expect: be_snagged)
    expect(run).to be_at_charge

    continue(expect: :confirm)
  end
```

A `provide` block that raises makes the effect raise. The declined card is
stated as what it is, an error from the charge, and needs no special card
token. `fail_at` arms an effect as it arms a need.

### One example for each real action

The examples above prove the journey's logic. They do not run
`charge_card!`, `gateway.find_charge` or `record_payment!`. A journey whose
action was `def charge_card!(...) = :charged`, with no gateway call, would
pass them all.

Each seam gets a `passthrough` group that runs its real code against its real
collaborator, with every other seam still closed.

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-04 -->
```ruby
  passthrough :charge_card do
    accompany(:gateway) { PaymentGateway }

    it "charges the gateway" do
      provide charge_id: "ch_123"

      walk(:charge)

      expect(PaymentGateway::Charge.succeeded.sole)
        .to have_attributes(amount_cents: 1600, card_token: "tok_visa", idempotency_key: order.reference)
    end

    it "charges once when filing the charge id raises" do
      provide charge_id: "ch_123"
      retrace(to: :charge)
      fail_at(:record_payment, with: ActiveRecord::ConnectionTimeoutError, once: true)

      continue(expect: be_snagged)
      run = continue(expect: :confirm)

      expect(run).to have_enacted(:charge_card).once
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end
  end

  passthrough :charge_id do
    accompany(:gateway) { PaymentGateway }

    let!(:charge_id) { PaymentGateway.charge(amount_cents: 1600, card_token: "tok_visa", idempotency_key: order.reference) }

    it "reads the charge back from the gateway by the order's reference" do
      provide charge_card: :charged

      run = walk(:charge)

      expect(run).to have_enacted(:record_payment).with(order_id: order.id, charge_id:)
    end
  end

  passthrough :record_payment do
    accompany(:orders) { Order }

    it "marks the order paid" do
      provide charge_card: :charged, charge_id: "ch_123"

      walk(:charge)

      expect(order.reload).to have_attributes(payment_charge_id: "ch_123", paid_at: be_present)
    end
  end
```

The second example of the first group is the sequence diagram above. The
stage snags after the charge and is driven again; `charge_card` was handed
over once, and the gateway holds one charge.

`passthrough :record_printing` and `passthrough :send_confirmation` complete
the set, and the sweep reports every stage, edge and walk accounted for.

The three kinds of spec divide the work:

| Kind | Proves | Touches |
|---|---|---|
| `type: :journey`, isolated | the journey's logic: asks, handovers, order, outcomes | nothing |
| `type: :journey`, `passthrough` | one need default or one action does what it says | that seam's real collaborators |
| model and request specs | what must really happen: rows, time, the whole path | everything |

## The four names

Chapters 3 and 4 put four kinds of name between a stage and the world.

| Declaration | Stands for | The stage calls |
|---|---|---|
| `need(:name) { default }` | a read of the world, written in a stage | `name`, or `need(:name, instance)` |
| `companion(:name) { default }` | a constant for a collaborator | `name` |
| `enact def name!(...)` | an effect handed over with `enact(:name, ...) { }` | `name(...)` |
| `transact def name!(...)` | an effect handed over once with `transact(:name, as: Type, ...) { }`, which answers a receipt | `name(...)` |

## State of the app

- Journeys: `Fulfillment`, in memory. Two needs (`order`, `charge_id`), three
  companions, one `transact` (`charge_card`, sent with an idempotency key),
  three `enact`s (`record_payment`, `record_printing`, `send_confirmation`).
- A run charges a card once, however often its `charge` stage is driven.
- The run and its ledger still last one request.
- Specs: 59 examples. The journey group reaches no collaborator outside its
  `passthrough` groups.
