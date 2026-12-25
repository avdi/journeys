# 4. Durable

This chapter stores each run of `Fulfillment` in a database table and drives
it from a job. `PlaceOrder` saves the order and launches a run; it does not
charge the card. A job finds the run, drives it, and is retried while the run
is snagged. The status page reads the run for the part of the process that
the journey owns. The retry loop in `PlaceOrder` is deleted. The charge now
happens after the request, so a new order is `pending` for a moment that a
customer can see. The charge carries an idempotency key, and with the stored
ledger that closes the crash window of problem 4 for the card.

## What durable means

A durable run is written to its table when it is launched, and again each time
a stage ends: when it completes, when it snags, and when the run fails. A run
that is at rest is always in the table. Any process can load it by id and
drive it from the stage it stands on.

The run of chapter 3 lived in one web request. The run of this chapter lives
in a row. The request, the job that charges, and the job that retries are
separate processes that each load the same run.

## The journey

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ refactor-03 -->
```ruby
class Fulfillment
  include Journeys::Journey

  fail_on PaymentGateway::CardDeclined, reason: :card_declined

  def initialize(order_id:)
    @order_id = order_id
  end
```

The journey of chapter 3 takes its input in `initialize` and keeps it in an
instance variable. Making it durable starts with one changed line.

```ruby
class Fulfillment
  include Journeys::Journey::Durable

  fail_on PaymentGateway::CardDeclined, reason: :card_declined

  def initialize(order_id:)
    @order_id = order_id
  end
```

`Journeys::Journey::Durable` includes `Journeys::Journey` and adds storage.
With `initialize` left as it was, the class cannot be built:

```ruby
Fulfillment.new(order_id: 12)
# ArgumentError: Fulfillment declares no field order_id
```

A durable run is built in two ways. `Fulfillment.new` builds it once, in the
process that starts it. `Fulfillment.find(id)` builds it again in every
process that loads it, from a row, and no caller is there to pass
`order_id:`. So the gem does the building in both cases, and the class says
what a run is built with in a form the gem can write to a column and read
back. That form is `field`.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ refactor-04 -->
```ruby
class Fulfillment
  include Journeys::Journey::Durable

  field :order_id, required: true

  fail_on PaymentGateway::CardDeclined, reason: :card_declined

  def self.for_order(order)
    record = Record.find_by(order_id: order.id)
    record && find(record.id)
  end

  # ...
  stage def send_to_printer
    request_printing(order_id:)
  end

  need(:order) { orders.find(order_id) }
```

`field :order_id, required: true` is the `initialize` it replaces, with two
additions. It takes `order_id:` as a keyword of `new` and assigns
`@order_id`, as the method did. It defines a reader, `order_id`. And it names
a column of the run's table, which `find` reads to assign `@order_id` again.

```ruby
run = Fulfillment.new(order_id: 12)
run.order_id            # => 12
run.instance_variables  # => [:@order_id]
Fulfillment.new
# ArgumentError: Fulfillment requires order_id
```

A field is an input the run is built with and keeps for its whole life. The
stages read `order_id` where they read `@order_id`.

`Fulfillment.find(id)` loads a stored run. `for_order` is the app's own finder:
it looks the row up by its order and loads the run by id.

The `send_to_printer` stage, the `order` need and the companions are
unchanged. The `charge` stage and its effects change too; they are the subject
of [Charging once](#charging-once) below.

An instance variable that a stage assigns, for a later stage to read, is not a
field and is not stored by this declaration. `Fulfillment` assigns none
between `charge` and `send_to_printer`. Chapter 5 has the first, and shows
what happens to it.

## The table and its record

<!-- snippet: examples/smallpress/db/migrate/20260201000001_create_fulfillments.rb @ refactor-04 -->
```ruby
class CreateFulfillments < ActiveRecord::Migration[8.1]
  def change
    create_table :fulfillments do |t|
      t.references :order, null: false, foreign_key: true, index: { unique: true }
      Journeys::ActiveRecordHaven.columns(t)
      t.timestamps
    end
  end
end
```

The table has one column for each field, the columns the gem needs, and
timestamps. The unique index allows one fulfillment for an order.

`Journeys::ActiveRecordHaven.columns(t)` adds the gem's columns:

| Column | Holds |
|---|---|
| `stage` | the stage the run stands on |
| `log` | the stages that have completed, in order |
| `error_message` | the class name of the error a snagged run holds, or the reason of a failed one |
| `failed`, `abandonment_reason` | whether the run failed, and its reason |
| `enacted` | the ledger of effects handed over, with each `transact`'s receipt |
| `ended_at` | when the run finished or failed |
| `wake_key`, `wake_at`, `wake_description` | a wait, for chapter 5 |
| `lock_version` | optimistic locking, so two processes cannot both advance one run |
| `snapshot_schema_version` | the version of the stored members, for a journey that changes shape |

The record class is an ordinary model that names the journey it stores.

<!-- snippet: examples/smallpress/app/journeys/fulfillment/record.rb @ refactor-04 -->
```ruby
class Fulfillment::Record < ApplicationRecord
  include Journeys::ActiveRecordHaven::Record

  self.table_name = "fulfillments"
  persists "Fulfillment"
end
```

The app queries it like any model. The module adds three scopes:
`journey_in_flight`, `journey_ended` and `journey_due_to_wake`.

The first time a `Fulfillment` is built or found, the gem compares the
journey's fields with the table's columns and raises
`Journeys::Journey::ConfigurationError` if a column is missing.

## The initializer

A haven is the place a journey class is stored. The initializer registers one
for `Fulfillment` and says how a launched run gets driven.

<!-- snippet: examples/smallpress/config/initializers/journeys.rb @ refactor-04 -->
```ruby
require "journeys/active_record_haven"
require "journeys/active_job"

Journeys::Journey.havens.register "Fulfillment", Journeys::ActiveRecordHaven.new(record: "Fulfillment::Record")
Journeys::Journey.default_launch_strategy = Journeys::ActiveJobLaunchStrategy.new

Journeys::JourneyJob.retry_on StandardError, attempts: 5, wait: :polynomially_longer
```

Both classes are named as strings, so the initializer does not load them.

`ActiveJobLaunchStrategy` enqueues a `Journeys::JourneyJob` for a launched run.
The last line gives that job a retry rule; the next section explains why it
names `StandardError`.

## Launching

<!-- snippet: examples/smallpress/app/services/place_order.rb @ refactor-03 -->
```ruby
  def call
    order = build_order
    return order unless order.save

    run = drive(Fulfillment.new(order_id: order.id))
    order.reload
    order.update!(status: "failed", failure_reason: failure_reason(run)) if run.at_charge?
    order
  end
```

<!-- snippet: examples/smallpress/app/services/place_order.rb @ refactor-04 -->
```ruby
  def call
    order = build_order
    return order unless order.save

    Fulfillment.new(order_id: order.id).launch
    order
  end
```

`launch` writes the run's row, then hands the run to the launch strategy, which
enqueues the job. No stage runs in the request. `launch` raises
`Journeys::Journey::LaunchRefused` if the job cannot be enqueued.

`launch` does not return the run. Code that needs the run's id keeps the run in
a variable, or writes `Fulfillment.new(order_id:).tap(&:launch)`.

`CHARGE_ATTEMPTS`, `FAILURE_REASONS`, `drive` and `failure_reason` are deleted
from `PlaceOrder`. It builds an order and launches a run.

## The job

`Journeys::JourneyJob` takes a class name and an id.

<!-- snippet: lib/journeys/active_job.rb -->
```ruby
def perform(journey_class_name, journey_id)
  journey = journey_class_name.constantize.find(journey_id)
  return if journey.over?

  journey.traverse(wait: false)
  last = journey.journey_last
  last.equal?(journey) ? settle(last) : hand_on(last)
end
```

`journey_last` is the run itself unless the run handed its work on to a
successor, which the advanced part covers. For every run in this part the job
calls `settle`.

It loads the run. If the run is already finished or failed, it does nothing, so
a job delivered twice is harmless. Otherwise it drives the run as far as it
will go. Then:

- a run that **finished** needs nothing more;
- a run that **failed** needs nothing more: its row says why, and the job
  completes without an error;
- a run that **snagged** makes the job raise the snag's error, so that the
  queue's retry rule applies.

`JourneyJob` has no retry rule for snags of its own. The app gives it one, in
the initializer:

```ruby
Journeys::JourneyJob.retry_on StandardError, attempts: 5, wait: :polynomially_longer
```

This is the rule `ApplicationJob` has, and in chapter 0 it was the cause of
problem 5: it retried errors that could not go away. Here it is correct. The
journey has already sorted its errors. An error that reaches the job is a snag,
and a snag is by definition worth another try. An error that is an answer was
declared with `fail_on`, ended the run, and never reaches the job.

```mermaid
sequenceDiagram
    actor Customer
    participant PO as PlaceOrder
    participant R as fulfillments row
    participant Q as job queue
    participant J as JourneyJob
    participant F as Fulfillment
    participant G as PaymentGateway

    Customer->>PO: POST /orders
    PO->>R: launch: insert, stage embark
    PO->>Q: JourneyJob("Fulfillment", id)
    PO-->>Customer: redirect to the status page

    Q->>J: perform
    J->>R: find
    J->>F: traverse
    F->>R: embark done, stage charge
    F->>G: charge
    G--xF: Timeout
    F->>R: snagged at charge
    J--xQ: raises Timeout, retried in 3 s

    Q->>J: perform
    J->>R: find
    J->>F: traverse
    F->>G: charge
    G-->>F: ch_123
    F->>R: charge done, ledger has charge_card
    F->>Q: send_to_printer: SubmitPrintJobJob
    F->>R: finished
```

After five attempts the job gives up and raises. The run does not change: it
rests in its row, snagged on `charge`. Launching it again enqueues a new job:

```ruby
Fulfillment.find(id).launch
```

```mermaid
stateDiagram-v2
    [*] --> at_embark: launch writes the row
    at_embark --> at_charge: job: embark returns
    at_charge --> snagged: charge raises
    snagged --> snagged: job retried, charge raises again
    snagged --> at_send_to_printer: job retried, charge returns
    at_charge --> at_send_to_printer: charge returns
    at_charge --> failed: CardDeclined
    snagged --> failed: job retried, CardDeclined
    at_send_to_printer --> finished: send_to_printer and arrive return
    finished --> [*]
    failed --> [*]

    note right of snagged
        the row holds stage charge
        and the error's class name
    end note
    note right of failed
        failed is true
        abandonment_reason is card_declined
    end note
```

![Side view: a snagged run resting at charge between job attempts](../diagrams/side-view-refactor-04-snagged.svg)

## The row, boundary by boundary

These are the gem's columns of one run, for an order paid with a card whose
first charge times out.

| After | `stage` | `log` | `error_message` | `enacted` |
|---|---|---|---|---|
| `launch` | `embark` | `[]` | | `{}` |
| job 1: `charge` times out | `charge` | `["embark"]` | `PaymentGateway::Timeout` | `{}` |
| job 2: `charge`, `send_to_printer`, `arrive` | `finished` | `["embark", "charge", "send_to_printer", "arrive"]` | | `{"charge_card": {"12": ["2026-12-25T19:05:37Z", "charged"]}, "record_payment": "2026-12-25T19:05:37Z", "request_printing": "2026-12-25T19:05:37Z"}` |

The `enacted` column is the ledger. Each effect that was handed over has the
time of the handover. `charge_card` is entered under the order's id, 12, with
its receipt beside the time.

For a declined card the row ends as `stage: "charge"`, `failed: true`,
`abandonment_reason: "card_declined"`.

A loaded run answers the same predicates as a run in memory. Its `error` is
read from the row: the reason, as a symbol, for a failed run, and the error's
class name, as a string, for a snagged one. The exception object does not
survive the process that raised it.

```ruby
run = Fulfillment.find(id)
run.snagged?   # => true
run.at_charge? # => true
run.error      # => "PaymentGateway::Timeout"
```

## The status page reads the run

Until now `PlaceOrder` copied the outcome of the charge onto the order, and
the status page read the order. The run is in the database now, so the page
reads it.

<!-- snippet: examples/smallpress/app/controllers/orders_controller.rb @ refactor-03 -->
```ruby
  def show
    @order = Order.find(params[:id])
    @status_message = status_message(@order)
  end
```

<!-- snippet: examples/smallpress/app/controllers/orders_controller.rb @ refactor-04 -->
```ruby
class OrdersController < ApplicationController
  PAYMENT_FAILURES = { card_declined: "The card was declined" }.freeze
  # ...
  def show
    @order = Order.find(params[:id])
    @status_message = status_message(@order, Fulfillment.for_order(@order))
  end
  # ...
  def status_message(order, fulfillment)
    return payment_message(fulfillment) if fulfillment && !fulfillment.past_charge?

    case order.status
    when "pending" then "We are processing your payment."
    when "paid" then "Payment received. We are sending your zines to the printer."
    when "printing" then "Your zines are being printed."
    when "printed" then "Your zines are printed and waiting for a shipping label."
    when "shipped" then "Your order is on its way. Tracking number: #{order.tracking_number}"
    when "failed" then "Something went wrong with your order: #{order.failure_reason}"
    when "cancelled" then "This order was cancelled."
    end
  end

  def payment_message(fulfillment)
    if fulfillment.failed?
      "Something went wrong with your order: #{PAYMENT_FAILURES.fetch(fulfillment.error)}"
    else
      "We are processing your payment."
    end
  end
```

Until the run is past `charge`, the page describes the run: failed, with the
sentence for its reason, or still being charged. Once the run is past
`charge`, the rest of the process is still the service objects', and the page
reads `orders.status` as before.

Nothing writes `status: "failed"` or `failure_reason` for a declined card. The
order of a declined card stays `pending`, and the run says what happened.
`CheckPrintJob` still writes both columns for a print failure.

One rule changes with this. `pending` was a status no customer saw, because
the charge ran inside the request. It can now last several seconds, or
minutes while a snagged charge is retried. An order in that state has a run
that is about to charge the card, and `CancelOrder` knows nothing about runs,
so a `pending` order cannot be cancelled.

<!-- snippet: examples/smallpress/app/models/order.rb @ refactor-04 -->
```ruby
  CANCELLABLE_STATUSES = %w[paid printing printed].freeze
```

Chapter 8 makes cancelling a journey that can end a run in flight.

## Charging once

Problem 4 in chapter 0 was a crash window: the card is charged, the record of
the charge is lost, and the retry charges again. At `refactor-03` the action
had the same window inside it.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ refactor-03 -->
```ruby
  docket to: Symbol
  transact def charge_card!(order_id:, amount_cents:, card_token:)
    charge_id = gateway.charge(amount_cents:, card_token:)
    orders.find(order_id).record_payment(charge_id)
    :charged
  end
```

The action does two things to the world, and the receipt is recorded only if
both succeed. If `record_payment` raises, the card is charged and the ledger
has no entry, so the next attempt charges again. The gateway accepts an
idempotency key, and the action sends none.

The stage now does the two things one at a time. The action charges, with a
key, and files nothing. The stage asks the gateway for the id of the charge
made under that key, and hands the id to a second effect.

```ruby
stage def charge
  order = self.order
  charge_card(order_id:, amount_cents: order.total_cents, card_token: order.card_token, idempotency_key: order.reference)
  charge_id = need(:charge_id, order.reference) { |idempotency_key| gateway.find_charge(idempotency_key) }
  record_payment(order_id:, charge_id:)
end

docket unique_by: :order_id, to: Symbol
transact def charge_card!(order_id:, amount_cents:, card_token:, idempotency_key:)
  gateway.charge(amount_cents:, card_token:, idempotency_key:).then { :charged }
end

enact def record_payment!(order_id:, charge_id:) = orders.find(order_id).record_payment(charge_id)
```

The need is written in the stage, as the order's was at first in chapter 3.
It has one more part: `need(:charge_id, order.reference)` asks for one
instance of the need, the charge id for this reference, and the block
receives the instance.

A spec answers this need as it answers `order`, by name:

```ruby
it "files the gateway's charge id on the order" do
  provide(:order) { Order.new(id: 7, total_cents: 1600, card_token: "tok_visa") }
  provide charge_card: :charged, charge_id: "ch_123"

  run = walk(:charge, given: { order_id: 7 }, expect: :send_to_printer)

  expect(run).to have_enacted(:record_payment).with(order_id: 7, charge_id: "ch_123")
end
```

The provided order has an id, because the stage now asks it for its
reference. `provide charge_id: "ch_123"` answers the need for every instance.
The charge id is a string the spec made up. No gateway is stubbed, and none
is asked.

The suite passes with the need in this form. The block moves to the class for
the reason the order's did: it is written once, however many stages come to
ask. It also takes the companion out of the stage. The ask stays in the stage,
because it takes an argument the stage holds.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ refactor-04 -->
```ruby
  stage def charge
    order = self.order
    charge_card(order_id:, amount_cents: order.total_cents, card_token: order.card_token, idempotency_key: order.reference)
    record_payment(order_id:, charge_id: need(:charge_id, order.reference))
  end
  # ...
  need(:order) { orders.find(order_id) }
  need(:charge_id) { |idempotency_key| gateway.find_charge(idempotency_key) }
  # ...
  docket unique_by: :order_id, to: Symbol
  transact def charge_card!(order_id:, amount_cents:, card_token:, idempotency_key:)
    gateway.charge(amount_cents:, card_token:, idempotency_key:).then { :charged }
  end

  enact def record_payment!(order_id:, charge_id:) = orders.find(order_id).record_payment(charge_id)
```

Each action is one statement: one call to one collaborator.

- **`charge_card`** charges the card and answers `:charged`. It sends the
  order's reference, `SP-000012`, as the idempotency key. The gateway answers a
  key it has seen with the charge it already made, and takes no more money.
- **`need(:charge_id, order.reference)`** reads the gateway's id for that
  charge. A receipt is a `Symbol`, an `Integer` or a small `Data`; the charge
  id is a `String`, and a fact the gateway can tell again, so the journey asks
  for it as a need. The second argument is the need's instance: it says which
  charge id is asked for, and the default block receives it.
- **`record_payment`** files the id on the order. It is an `enact`: the
  journey reads nothing back from it.

`unique_by: :order_id` enters the handover in the ledger under the order's id.
A `transact` is answered once for each such entry. A run has one order, so the
option changes nothing about when the charge happens; it puts the order's id
in the ledger and in the bench's journal, where `charge_card[12]` says which
charge was handed over.

### What stops a second charge

Two mechanisms stop a second charge, and each covers a different interval.

```mermaid
sequenceDiagram
    participant F as Fulfillment, stage charge
    participant G as PaymentGateway
    participant O as orders row
    participant R as fulfillments row

    F->>G: charge_card: charge, key SP-000012
    G-->>F: ch_123
    Note over F,R: A. a stop here: the card is charged, the ledger is not written
    F->>G: need charge_id: find_charge(SP-000012)
    G-->>F: ch_123
    F->>O: record_payment(ch_123)
    Note over F,R: B. a raise here is a snag: the ledger is written with it
    F->>R: stage boundary: ledger has charge_card
    Note over F,R: C. from here on the ledger answers
```

**The ledger stops a second call once the handover is recorded.** A receipt is
recorded in memory when the action returns, and written to the row at the next
stage boundary. A snag is a stage boundary. Once the row has the receipt, no
drive of this run calls the gateway for this charge again. That covers:

- a job delivered twice, or a run launched twice;
- a run driven again after `send_to_printer` snagged;
- a snag later in the `charge` stage, after `charge_card` returned: point B.
  If `record_payment` raises, the run snags on `charge` with `charge_card` in
  its ledger. The retry runs the stage from its first line, `charge_card`
  answers `:charged` from the ledger, the need reads the id again, and
  `record_payment` files it.

**The key covers a stop between the gateway's answer and that record.** If the
process dies at A, nothing is written. The row says the run stands on `charge`
with an empty ledger, and the next job hands `charge_card` over again. The
gateway finds the key, answers with the first charge, and the stage goes on as
if it had charged.

| Stop | Ledger in the row | The retry | Charges |
|---|---|---|---|
| A: the process dies after the gateway answers | empty | calls the gateway again, with the same key | 1 |
| B: `record_payment` raises | has `charge_card` | does not call the gateway | 1 |
| C: any later stage snags | has `charge_card` | does not run `charge` | 1 |

Neither mechanism is enough alone. Without the key, A charges twice. Without
the ledger, every retry of every later failure calls the gateway again and
depends on the gateway remembering the key, which gateways do for a limited
time.

The suite holds both cases. They are in the `passthrough :charge_card` group,
where the action runs against the simulated gateway and the charges can be
counted.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ refactor-04 -->
```ruby
  passthrough :charge_card do
    accompany(:gateway) { PaymentGateway }
    # ...
    it "charges once when filing the charge id raises" do
      provide charge_id: "ch_123"
      retrace(to: :charge)
      fail_at(:record_payment, with: ActiveRecord::ConnectionTimeoutError, once: true)

      continue(expect: be_snagged)
      run = continue(expect: :send_to_printer)

      expect(run).to have_enacted(:charge_card).once
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end

    it "charges once when the process dies before the stage ends" do
      provide charge_id: "ch_123"
      retrace(to: :charge)

      resumed = crash_in(:charge, after: :charge_card).resume
      resumed.continue

      expect(resumed).to have_enacted(:charge_card).exactly(2).times
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end
  end
```

The first example is case B. `fail_at` makes `record_payment` raise once. The
stage snags and is driven again, and `charge_card` was handed over once: the
ledger answered the second time.

The second is case A. `crash_in(:charge, after: :charge_card)` runs the stage
on which the run stands and stops it dead as soon as `charge_card` has been
handed over. Nothing is written: no snag, no boundary. `resume` loads the run
again from its haven, as the next job would, and returns it. The resumed run
hands `charge_card` over a second time, the gateway is called twice, and one
charge exists.

The job-level example from the model group covers a job delivered twice:

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ refactor-04 -->
```ruby
  it "does not charge again when the job is delivered twice" do
    run = launch

    2.times { Journeys::JourneyJob.perform_now("Fulfillment", run.id) }

    expect(PaymentGateway::Charge.succeeded.count).to eq(1)
  end
```

In chapter 0 the guard against a second charge was
`return if order.payment_charge_id`, a column that the step itself wrote after
the charge. Here the guard for a completed charge is the run's own ledger, and
the guard for an interrupted one is a key the gateway holds. The print job and
the shipping label take the same shape in chapters 5 and 6.

## The specs

### The bench keeps runs in memory

A durable journey writes its row wherever it runs, the bench included. A
support file gives each `type: :journey` example a haven that keeps runs in
memory, so those examples write nothing to `fulfillments`. `crash_in` and
`resume` work against that haven as they would against the table.

<!-- snippet: examples/smallpress/spec/support/journey_bench.rb @ refactor-04 -->
```ruby
RSpec.configure do |config|
  config.around(type: :journey) do |example|
    in_memory = Journeys::Journey::HavenRegistry.new(described_class.name => Journeys::Journey::MemoryHaven.new)
    Journeys::Journey.with_havens(in_memory) { example.run }
  end
end
```

### The journey group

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
```

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ refactor-04 -->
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

    run = walk(:charge, expect: :send_to_printer)

    expect(run).to have_enacted(:charge_card)
      .with(order_id: order.id, amount_cents: 1600, card_token: "tok_visa", idempotency_key: order.reference)
  end

  it "files the gateway's charge id on the order" do
    provide charge_card: :charged, charge_id: "ch_123"

    run = walk(:charge, expect: :send_to_printer)

    expect(run).to have_enacted(:record_payment).with(order_id: order.id, charge_id: "ch_123")
  end
```

The stage reads one more fact, so the travelog and the examples provide one
more answer. `provide charge_id: "ch_123"` answers the need for every
instance.

The group's order is a saved row. The whole-trip example that the bench adds
to the group runs the real action of every `enact`, and `record_payment!`
finds the order and updates it. The other examples in the group still run no
action: `record_payment` is recorded, and the assertion reads the record.

The new need and the new effect each get a `passthrough` group, so the sweep
stays clean.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ refactor-04 -->
```ruby
  passthrough :charge_id do
    accompany(:gateway) { PaymentGateway }

    it "reads the charge back from the gateway by the order's reference" do
      charge_id = PaymentGateway.charge(amount_cents: 1600, card_token: "tok_visa", idempotency_key: order.reference)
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

      expect(order.reload).to have_attributes(status: "paid", payment_charge_id: "ch_123")
    end
  end
```

### A model group for what the row must do

A second group in the same file, `type: :model`, uses the real table, the real
job and the simulated gateway.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ refactor-04 -->
```ruby
RSpec.describe Fulfillment, type: :model do
  let(:order) { create_order(total_cents: 1600) }

  def launch
    Fulfillment.new(order_id: order.id).tap(&:launch)
  end

  def stored_run
    Fulfillment.for_order(order)
  end

  it "is stored when launched, before any stage runs" do
    run = launch

    expect(Fulfillment::Record.find(run.id)).to have_attributes(order_id: order.id, stage: "embark")
    expect(Journeys::JourneyJob).to have_been_enqueued.with("Fulfillment", run.id)
    expect(PaymentGateway::Charge.count).to eq(0)
  end

  it "is driven to its end by the job" do
    launch

    perform_enqueued_jobs

    expect(stored_run).to be_succeeded
    expect(order.reload.status).to eq("paid")
    expect(SubmitPrintJobJob).to have_been_enqueued.with(order.id)
  end
  # ...
  context "when the card is declined" do
    let(:order) { create_order(card_token: "tok_declined") }

    it "ends failed, with its reason in the row, and is not retried" do
      run = launch

      perform_enqueued_jobs

      expect(stored_run).to be_failed
      expect(stored_run.error).to eq(:card_declined)
      expect(Fulfillment::Record.find(run.id)).to have_attributes(failed: true, abandonment_reason: "card_declined", stage: "charge")
      expect(enqueued_jobs).to be_empty
    end
  end

  context "when the gateway times out" do
    let(:order) { create_order(card_token: "tok_flaky") }

    it "rests snagged on the charge, and the job is retried" do
      run = launch

      perform_enqueued_jobs

      expect(stored_run).to be_snagged
      expect(stored_run).to be_at_charge
      expect(Journeys::JourneyJob).to have_been_enqueued.with("Fulfillment", run.id)
    end

    it "charges once the gateway answers" do
      launch

      3.times { perform_enqueued_jobs }

      expect(stored_run).to be_succeeded
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end
  end
end
```

Each example loads the run again with `stored_run`, as another process would.

### `PlaceOrder` and the requests

`place_order_spec.rb` loses its examples about declined and flaky cards.
`PlaceOrder` does not see the charge.

<!-- snippet: examples/smallpress/spec/services/place_order_spec.rb @ refactor-04 -->
```ruby
  it "launches a fulfillment for the order" do
    order = place_order

    run = Fulfillment.for_order(order)
    expect(run).not_to be_started
    expect(Journeys::JourneyJob).to have_been_enqueued.with("Fulfillment", run.id)
  end

  it "leaves the charge to the fulfillment" do
    order = place_order

    expect(order.status).to eq("pending")
    expect(PaymentGateway::Charge.count).to eq(0)
  end
```

The request specs run the jobs between the post and the page.

<!-- snippet: examples/smallpress/spec/requests/orders_spec.rb @ refactor-03 -->
```ruby
    it "shows a failed order when the card is declined" do
      post orders_path, params: order_params(card_token: "tok_declined")
      follow_redirect!

      expect(response.body).to include("Something went wrong with your order: The card was declined")
    end
```

<!-- snippet: examples/smallpress/spec/requests/orders_spec.rb @ refactor-04 -->
```ruby
    it "shows a failed order when the card is declined" do
      post orders_path, params: order_params(card_token: "tok_declined")
      perform_enqueued_jobs
      follow_redirect!

      expect(response.body).to include("Something went wrong with your order: The card was declined")
      expect(response.body).not_to include("Cancel order")
    end

    it "keeps processing while the gateway times out, then charges once" do
      post orders_path, params: order_params(card_token: "tok_flaky")

      perform_enqueued_jobs
      get order_path(Order.last)
      expect(response.body).to include("We are processing your payment.")

      2.times { perform_enqueued_jobs }
      expect(Order.last.status).to eq("paid")
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end
```

`fulfilling_an_order_spec.rb`, the walk from the form to the tracking number,
is unchanged and passes. The charge moved from the request to a job, and
`work_off_due_jobs` runs it with the others.

## What chapter 2 left missing

| Chapter 2 | Now |
|---|---|
| Three attempts back to back, inside the request | Five attempts by the queue, with growing waits, after the request |
| A run still snagged after the last attempt is thrown away | It rests in its row and can be launched again |
| A snag on `send_to_printer` leaves a paid order with no run | The run rests on `send_to_printer` and is retried |
| If the process stops, nothing says which stage was running | The row holds the stage and the log |
| The charge can repeat if its record is lost | The ledger answers once the charge is recorded; the idempotency key covers the interval before that |

## State of the app

- Journeys: `Fulfillment`, durable, stored in `fulfillments` through
  `Fulfillment::Record`, launched by `PlaceOrder` and driven by
  `Journeys::JourneyJob`. Stages `charge` and `send_to_printer`. Two needs
  (`order`, `charge_id`), one `transact` (`charge_card`, sent with an
  idempotency key), two `enact`s (`record_payment`, `request_printing`).
- Service objects: `PlaceOrder` (builds the order, launches the run),
  `SubmitPrintJob`, `CheckPrintJob`, `BuyShippingLabel`, `CancelOrder`.
- Jobs: `SubmitPrintJobJob`, `PollPrintJobJob`, `ShipOrderJob`, under
  `ApplicationJob`'s retry rule.
- `orders.status`: written by `Order#record_payment` (`paid`) and by the
  remaining services. Not written for a declined card. `pending` orders cannot
  be cancelled.
- Specs: 99 examples.
