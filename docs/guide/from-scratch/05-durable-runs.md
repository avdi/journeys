# 5. Durable runs

This chapter stores each run of `Fulfillment` in a database table and drives
it from a job. `PlaceOrder` saves the order and launches a run; no stage runs
in the web request. A job finds the run, drives it, and is retried while the
run is snagged. The status page loads the run and reads it. The retry loop in
the controller is deleted. The stored ledger and the idempotency key together
keep the card from being charged twice when a process stops part-way, and a
spec stops one there to show it.

## What durable means

A durable run is written to its table when it is launched, and again each time
a stage ends: when it completes, when it snags, and when the run fails. A run
that is at rest is always in the table. Any process can load it by id and
drive it from the stage it stands on.

The run of chapter 4 lived in one web request. The run of this chapter lives
in a row. The request, the job that charges, and the job that retries are
separate processes that each load the same run.

## The journey

Chapter 4's class takes its input in `initialize` and keeps it in an instance
variable.

<!-- snippet: examples/smallpress-greenfield/app/journeys/fulfillment.rb @ scratch-04 -->
```ruby
class Fulfillment
  include Journeys::Journey

  fail_on PaymentGateway::CardDeclined, reason: :card_declined

  def initialize(order_id:)
    @order_id = order_id
  end
```

A durable journey includes `Journeys::Journey::Durable`, which includes
`Journeys::Journey` and adds storage. With that one line changed, the class
cannot be built:

```ruby
class Fulfillment
  include Journeys::Journey::Durable

  fail_on PaymentGateway::CardDeclined, reason: :card_declined

  def initialize(order_id:)
    @order_id = order_id
  end
```

```ruby
Fulfillment.new(order_id: 12)
# ArgumentError: Fulfillment declares no field order_id
```

A durable run is built in two places. The code that starts a run builds it
with `new`. Every later process builds it again with `find`, from its row, and
has no arguments to hand to `initialize`. An instance variable set in
`initialize` would be set in the first process and in no other. So a durable
class does not write `initialize`. It names each input to the gem, and the gem
takes the input in `new`, writes it to the row, and reads it back in `find`.
The name for such an input is a field.

<!-- snippet: examples/smallpress-greenfield/app/journeys/fulfillment.rb @ scratch-05 -->
```ruby
class Fulfillment
  include Journeys::Journey::Durable

  field :order_id, required: true

  fail_on PaymentGateway::CardDeclined, reason: :card_declined

  def self.for_order(order)
    record = Record.find_by(order_id: order.id)
    record && find(record.id)
  end

  private

  stage def charge
    order = self.order
    charge_card(order_id:, amount_cents: order.total_cents, card_token: order.card_token, idempotency_key: order.reference)
    record_payment(order_id:, charge_id: need(:charge_id, order.reference))
  end

  stage def confirm
    record_printing(order_id:)
    send_confirmation(order_id:)
  end

  need(:order) { orders.find(order_id) }
```

`field :order_id, required: true` takes the place of `initialize` and of
`@order_id`. A field is an input the run is built with and keeps for its whole
life. It has a column in the run's table. The class is built with fields as
keywords:

```ruby
Fulfillment.new(order_id: 12)
Fulfillment.new
# ArgumentError: Fulfillment requires order_id
```

`order_id` is a reader the field defines, so the stages write `order_id:`
where chapter 4 wrote `order_id: @order_id`.

`Fulfillment.find(id)` loads a stored run. `for_order` is the app's own
finder: it looks the row up by its order and loads the run by id.

The needs, the companions and the effects are the ones chapter 4 declared.

An instance variable that a stage assigns is not a field, and the row does not
hold it. `Fulfillment` hands nothing from `charge` to `confirm`, so it has no
such variable. Chapter 6 has the first value that must cross from one stage to
a later one, and stores it.

## The table and its record

<!-- snippet: examples/smallpress-greenfield/db/migrate/20260201000001_create_fulfillments.rb @ scratch-05 -->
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
| `wake_key`, `wake_at`, `wake_description` | a wait, for chapter 6 |
| `lock_version` | optimistic locking, so two processes cannot both advance one run |
| `snapshot_schema_version` | the version of the stored members, for a journey that changes shape |

The record class is an ordinary model that names the journey it stores.

<!-- snippet: examples/smallpress-greenfield/app/journeys/fulfillment/record.rb @ scratch-05 -->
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

```mermaid
classDiagram
    class Fulfillment {
        <<journey>>
        field order_id
        launch()
        find(id)
        for_order(order)
    }
    class Record["Fulfillment::Record"] {
        <<ActiveRecord>>
        order_id
        stage
        log
        enacted
        error_message
        failed
        wake_at
        lock_version
    }
    class Haven["Journeys::ActiveRecordHaven"] {
        writes a run at each stage boundary
        restores a run from its row
    }
    class JourneyJob["Journeys::JourneyJob"] {
        perform(class_name, id)
    }
    class Order
    Fulfillment ..> Haven : stored through
    Haven ..> Record : reads and writes
    Record --> Order : order_id
    JourneyJob ..> Fulfillment : find, traverse
```

## The initializer

A haven is the place a journey class is stored. The initializer registers one
for `Fulfillment` and says how a launched run gets driven.

<!-- snippet: examples/smallpress-greenfield/config/initializers/journeys.rb @ scratch-05 -->
```ruby
require "journeys/active_record_haven"
require "journeys/active_job"

Journeys::Journey.havens.register "Fulfillment", Journeys::ActiveRecordHaven.new(record: "Fulfillment::Record")
Journeys::Journey.default_launch_strategy = Journeys::ActiveJobLaunchStrategy.new

Journeys::JourneyJob.retry_on StandardError, attempts: 5, wait: :polynomially_longer
```

Both classes are named as strings, so the initializer does not load them.

`ActiveJobLaunchStrategy` enqueues a `Journeys::JourneyJob` for a launched run.
The last line gives that job a retry rule; the section on the job explains why
it names `StandardError`.

## Launching

<!-- snippet: examples/smallpress-greenfield/app/services/place_order.rb @ scratch-05 -->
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

The run is launched where the order is saved, so the controller has nothing
to drive.

<!-- snippet: examples/smallpress-greenfield/app/controllers/orders_controller.rb @ scratch-05 -->
```ruby
    if @order.persisted?
      redirect_to @order
    else
```

`CHARGE_ATTEMPTS`, `drive` and `trouble_with` are deleted from the controller.
The queue does what the loop did, with time between the attempts.

<!-- snippet: examples/smallpress-greenfield/spec/services/place_order_spec.rb @ scratch-05 -->
```ruby
  it "launches a fulfillment for the order" do
    order = place_order

    run = Fulfillment.for_order(order)
    expect(run).not_to be_started
    expect(Journeys::JourneyJob).to have_been_enqueued.with("Fulfillment", run.id)
  end

  it "leaves the charge to the fulfillment" do
    order = place_order

    expect(PaymentGateway::Charge.count).to eq(0)
  end
```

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

A rule that retries every `StandardError` is usually too broad: it retries
errors that cannot go away. Here it is correct. The journey has already
sorted its errors. An error that reaches the job is a snag, and a snag is by
definition worth another try. An error that is an answer was declared with
`fail_on`, ended the run, and never reaches the job.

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
    F->>R: confirm done, finished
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
    snagged --> at_confirm: job retried, charge returns
    at_charge --> at_confirm: charge returns
    at_charge --> failed: CardDeclined
    snagged --> failed: job retried, CardDeclined
    at_confirm --> finished: confirm and arrive return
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

![Side view: a snagged run resting at charge between job attempts](../diagrams/side-view-scratch-05-snagged.svg)

## The row, boundary by boundary

These are the gem's columns of one run, for an order paid with a card whose
first two charges time out.

| After | `stage` | `log` | `error_message` | `enacted` |
|---|---|---|---|---|
| `launch` | `embark` | `[]` | | `{}` |
| job 1: `charge` times out | `charge` | `["embark"]` | `PaymentGateway::Timeout` | `{}` |
| job 2: `charge` times out | `charge` | `["embark"]` | `PaymentGateway::Timeout` | `{}` |
| job 3: `charge`, `confirm`, `arrive` | `finished` | `["embark", "charge", "confirm", "arrive"]` | | `{"charge_card": {"12": ["2026-12-25T20:03:28Z", "charged"]}, "record_payment": "2026-12-25T20:03:28Z", "record_printing": "2026-12-25T20:03:28Z", "send_confirmation": {"12": "2026-12-25T20:03:28Z"}}` |

The `enacted` column is the ledger of chapter 4. Each effect that was handed
over has the time of the handover. `charge_card` and `send_confirmation` are
entered under the order's id, 12, and the `transact` has its receipt beside
the time. The ledger stays in the row after the run has finished.

For a declined card the row ends as `stage: "charge"`, `failed: true`,
`abandonment_reason: "card_declined"`.

A loaded run answers the same predicates as a run in memory. Its `error` is
read from the row: the reason, as a symbol, for a failed run, and the error's
class name, as a string, for a snagged one. The exception object does not
survive the process that raised it.

```ruby
run = Fulfillment.find(id)
# => #<Fulfillment id: 3, stage: :charge>
run.snagged?   # => true
run.at_charge? # => true
run.error      # => "PaymentGateway::Timeout"
```

## The status page reads the run

Chapter 1's page read `orders.paid_at`, and chapter 2's showed a failure once,
in an alert. The run is in the database now, so the page loads it and asks.

<!-- snippet: examples/smallpress-greenfield/app/controllers/orders_controller.rb @ scratch-05 -->
```ruby
class OrdersController < ApplicationController
  FAILURES = { card_declined: "The card was declined" }.freeze
  # ...
  def show
    @order = Order.find(params[:id])
    @status_message = status_message(Fulfillment.for_order(@order))
  end
  # ...
  def status_message(fulfillment)
    if fulfillment.failed? then failure_message(fulfillment.error)
    elsif fulfillment.past?(:charge) then "Payment received. We are sending your zines to the printer."
    else "We are processing your payment."
    end
  end

  def failure_message(reason)
    "Something went wrong with your order: #{FAILURES.fetch(reason)}."
  end
```

The page asks two kinds of question. `failed?` asks how the run ended.
`past?(:charge)` asks how far it has got. A run that is snagged on `charge`
and waiting for its retry is neither failed nor past `charge`, so the page
says the payment is being processed, which is true.

Each sentence is tied to a stage by name. A stage name that the journey does
not declare raises, so a renamed stage breaks the page's spec and not the
page.

<!-- snippet: examples/smallpress-greenfield/spec/requests/orders_spec.rb @ scratch-05 -->
```ruby
    it "places the order, launches its fulfillment, and shows its status page" do
      expect { post orders_path, params: order_params }.to have_enqueued_job(Journeys::JourneyJob)

      order = Order.last
      expect(response).to redirect_to(order_path(order))
      follow_redirect!
      expect(response.body).to include("We are processing your payment.")
    end
    # ...
    it "shows a failed order when the card is declined" do
      post orders_path, params: order_params(card_token: "tok_declined")
      perform_enqueued_jobs
      follow_redirect!

      expect(response.body).to include("Something went wrong with your order: The card was declined.")
    end

    it "keeps processing while the gateway times out, then charges once" do
      post orders_path, params: order_params(card_token: "tok_flaky")

      perform_enqueued_jobs
      get order_path(Order.last)
      expect(response.body).to include("We are processing your payment.")

      2.times { perform_enqueued_jobs }
      expect(Fulfillment.for_order(Order.last)).to be_past_charge
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end
```

The request specs run the jobs between the post and the page. A failure is on
the page at every visit, because the row keeps the reason.

## Charging once, across processes

Chapter 4 gave the charge two protections and could show only one of them.
With the run in a row, both have work to do, and each covers a different
interval.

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
- a run driven again after `confirm` snagged;
- a snag later in the `charge` stage, after `charge_card` returned: point B.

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

The suite holds both cases, in the `passthrough :charge_card` group, where the
action runs against the simulated gateway and the charges can be counted.

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-05 -->
```ruby
    it "charges once when filing the charge id raises" do
      provide charge_id: "ch_123"
      retrace(to: :charge)
      fail_at(:record_payment, with: ActiveRecord::ConnectionTimeoutError, once: true)

      continue(expect: be_snagged)
      run = continue(expect: :confirm)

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
```

The first example is case B, from chapter 4.

The second is case A. `crash_in(:charge, after: :charge_card)` runs the stage
on which the run stands and stops it dead as soon as `charge_card` has been
handed over. Nothing is written: no snag, no boundary. `resume` loads the run
again from its haven, as the next job would, and returns it. The resumed run
hands `charge_card` over a second time, the gateway is called twice, and one
charge exists.

`crash_in` needs a durable journey. A run that is only in memory has nothing
to be resumed from.

## The specs

### The bench keeps runs in memory

A durable journey writes its row wherever it runs, the bench included. A
support file gives each `type: :journey` example a haven that keeps runs in
memory, so those examples write nothing to `fulfillments`. `crash_in` and
`resume` work against that haven as they would against the table.

<!-- snippet: examples/smallpress-greenfield/spec/support/journey_bench.rb @ scratch-05 -->
```ruby
RSpec.configure do |config|
  config.around(type: :journey) do |example|
    in_memory = Journeys::Journey.havens.with(described_class.name => Journeys::Journey::MemoryHaven.new)
    Journeys::Journey.with_havens(in_memory) { example.run }
  end
end
```

`havens.with(...)` answers a copy of the app's registry with one haven laid
over it, and `with_havens` puts that copy in force for the block. The journey
under test is kept in memory. Any other journey is found where the
initializer put it.

The journey group of chapter 4 runs as it did. Its examples never said where
a run is kept.

### A model group for what the row must do

A second group in the same file, `type: :model`, uses the real table, the real
job and the simulated gateway.

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-05 -->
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

    work_off_due_jobs

    expect(stored_run).to be_succeeded
    expect(order.reload.payment_charge_id).to eq(PaymentGateway::Charge.succeeded.sole.reference)
    expect(ActionMailer::Base.deliveries.last.subject).to eq("We got your order #{order.reference}")
  end

  it "does not charge again when the job is delivered twice" do
    run = launch

    2.times { Journeys::JourneyJob.perform_now("Fulfillment", run.id) }

    expect(PaymentGateway::Charge.succeeded.count).to eq(1)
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

      expect(stored_run).to be_past_charge
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end
  end
end
```

Each example loads the run again with `stored_run`, as another process would.

`work_off_due_jobs` runs every job whose time has come, and repeats until none
is left, so a job enqueued by a job is run too.

<!-- snippet: examples/smallpress-greenfield/spec/support/jobs.rb @ scratch-05 -->
```ruby
module Jobs
  def work_off_due_jobs
    nil while perform_enqueued_jobs(at: Time.current).positive?
  end
end
```

## What chapters 1 and 2 left missing

| Before | Now |
|---|---|
| Three attempts back to back, inside the request | Five attempts by the queue, with growing waits, after the request |
| A run still snagged after the last attempt is thrown away | It rests in its row and can be launched again |
| The reason for a failure is shown once | The row keeps the reason, and the page reads it |
| If the process stops, nothing says which stage was running | The row holds the stage and the log |
| The charge can repeat if its record is lost | The ledger answers once the charge is recorded; the idempotency key covers the interval before that |

## State of the app

- Journeys: `Fulfillment`, durable, stored in `fulfillments` through
  `Fulfillment::Record`, launched by `PlaceOrder` and driven by
  `Journeys::JourneyJob`. Stages `charge` and `confirm`.
- The controller drives nothing. The status page loads the run and asks it.
- A card is charged once whether a job is delivered twice, a later line
  raises, or the process dies after the gateway answered.
- Specs: 69 examples: a journey group on the bench, and a model group through
  the table and the job queue.
