# 8. Cancellation

This chapter replaces the last service object that drives a process,
`CancelOrder`, with a journey, `Cancellation`. The journey ends the order's
`Fulfillment` from outside, refunds the charge if there is one, voids the
shipping label if there is one, and tells the customer. An order can be
cancelled again before its card is charged, which chapter 4 took away. A print
run that fails starts a `Cancellation`, so a rejected print is refunded.

## Cancelling at `refactor-07`

<!-- snippet: examples/smallpress/app/services/cancel_order.rb @ refactor-07 -->
```ruby
  def call
    fulfillment = Fulfillment.for_order(order)
    return false unless fulfillment&.cancellable?

    fulfillment.abandon!(:cancelled)
    PaymentGateway.refund(order.payment_charge_id) if order.payment_charge_id
    ShippingCarrier.void_label(order.label_id) if order.label_id
    order.update!(cancelled_at: Time.current)
    OrderMailer.cancelled(order).deliver_later
    true
  end
```

This is chapter 0's first problem in small. Five effects run in a row, in a
web request, and nothing records which of them happened. A gateway timeout on
the refund leaves the fulfillment ended, the money kept, and an error page; a
second click is refused, because the fulfillment is over. The object reads
`orders.payment_charge_id` and `orders.label_id` to learn what there is to
undo, and those columns are written a moment after the provider is paid.

`Fulfillment#cancellable?` was `past_charge? && !over?`, so an order that was
still being charged could not be cancelled. And when the print vendor rejects
a job, the fulfillment fails and the customer's money stays where it is.

## The journey

<!-- snippet: examples/smallpress/app/journeys/cancellation.rb @ refactor-08 -->
```ruby
class Cancellation
  include Journeys::Journey::Durable

  field :order_id, required: true

  def self.for_order(order)
    record = Record.find_by(order_id: order.id)
    record && find(record.id)
  end

  def self.start(order_id:)
    Record.exists?(order_id:) || new(order_id:).launch
  end

  private

  docket payload: -> { { order_id: } }, unique_by: :order_id
  stage enact def end_fulfillment!(order_id:) = fulfillments.for_order(orders.find(order_id))&.cancel

  stage def refund
    charge_id = need(:charge_id, order.reference)
    refund_charge(order_id:, charge_id:) if charge_id
  end

  stage def void
    label = need(:label, order.reference)
    void_label(order_id:, label_id: label.id) if label
  end

  stage def close
    record_cancellation(order_id:, cancelled_at: time_cancelled)
    send_cancellation_notice(order_id:)
  end

  need(:order) { orders.find(order_id) }
  need(:charge_id) { |idempotency_key| gateway.find_charge(idempotency_key) }
  need(:label) { |idempotency_key| carrier.find_label(idempotency_key) }

  need(:now) { Time.current }
  need(:time_cancelled, default_of: :now)

  companion(:orders) { Order }
  companion(:fulfillments) { Fulfillment }
  companion(:gateway) { PaymentGateway }
  companion(:carrier) { ShippingCarrier }
  companion(:mailer) { OrderMailer }

  docket unique_by: :order_id, to: Symbol
  transact def refund_charge!(order_id:, charge_id:)
    gateway.refund(charge_id).then { :refunded }
  end

  docket unique_by: :order_id, to: Symbol
  transact def void_label!(order_id:, label_id:)
    carrier.void_label(label_id).then { :voided }
  rescue ActiveRecord::RecordNotFound
    :already_void
  end

  docket given: { cancelled_at: Time }
  enact def record_cancellation!(order_id:, cancelled_at:) = orders.find(order_id).record_cancellation(cancelled_at)

  docket unique_by: :order_id, guaranteed: true
  enact def send_cancellation_notice!(order_id:) = mailer.cancelled(orders.find(order_id)).deliver_later
end
```

Every declaration in it was taught in an earlier chapter. Its itinerary is
`end_fulfillment`, `refund`, `void`, `close`.

```mermaid
flowchart TD
    embark([embark]) --> end_fulfillment
    end_fulfillment["end_fulfillment<br/>Fulfillment#cancel"] --> refund
    refund{"refund<br/>does the gateway hold a charge<br/>under the order's reference?"}
    refund -- yes --> refund_charge["transact refund_charge"]
    refund -- no --> void
    refund_charge --> void
    void{"void<br/>does the carrier hold a label<br/>under the order's reference?"}
    void -- yes --> void_label["transact void_label"]
    void -- no --> close
    void_label --> close
    close["close<br/>record_cancellation<br/>send_cancellation_notice"] --> arrive([arrive])
```

It is durable, so it has a table, a record class and a haven, as `Fulfillment`
does.

<!-- snippet: examples/smallpress/db/migrate/20260601000001_create_cancellations.rb @ refactor-08 -->
```ruby
class CreateCancellations < ActiveRecord::Migration[8.1]
  def change
    create_table :cancellations do |t|
      t.references :order, null: false, foreign_key: true, index: { unique: true }
      Journeys::ActiveRecordHaven.columns(t)
      t.timestamps
    end
  end
end
```

<!-- snippet: examples/smallpress/app/journeys/cancellation/record.rb @ refactor-08 -->
```ruby
class Cancellation::Record < ApplicationRecord
  include Journeys::ActiveRecordHaven::Record

  self.table_name = "cancellations"
  persists "Cancellation"
end
```

<!-- snippet: examples/smallpress/config/initializers/journeys.rb @ refactor-08 -->
```ruby
Journeys::Journey.havens.register "Fulfillment", Journeys::ActiveRecordHaven.new(record: "Fulfillment::Record")
Journeys::Journey.havens.register "Cancellation", Journeys::ActiveRecordHaven.new(record: "Cancellation::Record")
```

`JourneyJob` drives it, with the retry rule chapter 4 gave that job. A refund
that times out is a snag; the job is retried; the stages that completed are
not run again.

## Ending a run from outside

A stage ends its own run with `fail!`. Nothing is running a `Fulfillment` that
waits for the printer, and it is that run a cancellation must end.
`abandon!(reason)` ends a run that nobody is stepping.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ refactor-08 -->
```ruby
  def cancellable? = !over?

  def cancel
    abandon!(:cancelled) unless over?
  end
```

`abandon!` writes the row at once. Afterwards:

- `failed?` and `over?` are true, and `error` is the reason given.
- The stage and the log are as they were, so the row still says how far the
  run got.
- The wait is gone, and the snapshot members are cleared: the run cannot be
  resumed, so it keeps nothing to resume with. The `print_run` column of a
  cancelled fulfillment is empty.
- The `JourneyJob` booked for the next poll still runs. It finds a run that is
  over and does nothing.

The reason is required. It is the value the status page and an operator read,
and it is a symbol the app chose, as with `fail!`. The word differs because
the claim differs: `fail!` says the business of the run failed; `abandon!`
says the run was called off.

`abandon!` on a run that is over raises, so `cancel` asks first. A fulfillment
that has already failed needs no ending, and its reason stands.

For `Cancellation`, ending the fulfillment is an effect on the world outside
it, so it is an enactment. `stage enact def`, from chapter 6, makes it a stage
of its own.

### When the run moves at the same moment

`abandon!` writes through the same optimistic lock as every boundary. If a job
moved the fulfillment after `for_order` read it, the write is refused.

<!-- snippet: examples/smallpress/spec/journeys/cancellation_spec.rb @ refactor-08 -->
```ruby
  it "cannot end a fulfillment through a copy that is out of date" do
    order = order_at_the_printer
    stale = Fulfillment.for_order(order)
    Fulfillment.for_order(order).abandon!(:cancelled)

    expect { stale.abandon!(:cancelled) }.to raise_error(Journeys::Journey::StaleStoreError)
  end
```

Inside `end_fulfillment` that error is a snag. The job is retried, the stage
reads the fulfillment afresh, and ends it. The other side of the race is the
same: a `Fulfillment` whose stage was running when it was abandoned cannot
write its boundary, its job is retried, and the retry finds the run over.

That stage may already have paid a provider. This is why `end_fulfillment` is
the first stage and the stages after it ask the providers, not the `orders`
table, what there is to undo.

```mermaid
sequenceDiagram
    participant W as OrdersController
    participant C as Cancellation
    participant F as Fulfillment
    participant G as PaymentGateway
    participant S as ShippingCarrier
    participant M as OrderMailer

    W->>C: start(order_id:)
    Note over C: row written, JourneyJob booked
    W-->>W: redirect: "Your order is being cancelled."
    C->>F: end_fulfillment: cancel
    Note over F: abandon!(:cancelled): failed, over, on print
    C->>G: find_charge("SP-000012")
    G-->>C: ch_81b
    C->>G: refund(ch_81b)
    C->>S: find_label("SP-000012")
    S-->>C: none
    C->>M: close: cancelled(order)
    Note over F: 30 s later the booked JourneyJob finds the run over
```

<!-- diagram: timeline : Two horizontal lanes on one time axis. Upper lane "Fulfillment": stops charge, confirm, print in sequence, then a long hatched bar "waiting on print (PrintRun polls every 30 s)" with three small tick marks labelled "wake"; the bar is cut by a vertical red line labelled "abandon!(:cancelled)"; after the cut the lane continues as a thin grey line ending in a buffer stop "failed: cancelled", with one more tick after the cut labelled "wake: over, nothing done" and the stops ship and send_shipping_notice drawn greyed out beyond it. Lower lane "Cancellation": begins at a marker "customer clicks Cancel" slightly before the red line, then stops end_fulfillment (joined to the red line by a vertical arrow pointing up at the upper lane), refund (arrow down to a box "PaymentGateway: refund"), void (arrow down to a box "ShippingCarrier: no label", drawn dashed), close (arrow down to a box "OrderMailer: cancelled"), ending in a terminus bar "finished". -->

## What there is to undo

`CancelOrder` read `order.payment_charge_id`. `Cancellation` asks the gateway.

<!-- snippet: examples/smallpress/app/journeys/cancellation.rb @ refactor-08 -->
```ruby
  stage def refund
    charge_id = need(:charge_id, order.reference)
    refund_charge(order_id:, charge_id:) if charge_id
  end
```

The need is the one `Fulfillment` declares: the charge the gateway holds under
the order's idempotency key. It answers in three cases that the column gets
wrong or late.

| The fulfillment was ended | `orders.payment_charge_id` | The gateway, by reference |
|---|---|---|
| before its card was charged | empty | no charge: nothing is refunded |
| inside `charge`, after the gateway took the money | empty | the charge: refunded |
| after `charge` | the charge id | the charge: refunded |

The label is found the same way, so a label bought by a `ship` stage that
never recorded it is voided.

One case remains open. A charge request that is in flight at the gateway while
`refund` asks is not yet a charge, and nothing asks again. Closing that takes
a later check of the gateway for charges without a live order, which
Smallpress does not have.

### Undoing twice

Both undoing calls are `transact`s with `unique_by: :order_id`, so a retry of
a stage that already has its receipt does not call the provider again. The
window chapter 4 described remains: the process can die after the provider
acted and before the receipt is written, and the resumed stage calls again.

The gateway refunds a charge once however often it is asked. The carrier is
stricter: `void_label` finds no active label the second time and raises. The
action takes that answer for what it means.

<!-- snippet: examples/smallpress/app/journeys/cancellation.rb @ refactor-08 -->
```ruby
  docket unique_by: :order_id, to: Symbol
  transact def void_label!(order_id:, label_id:)
    carrier.void_label(label_id).then { :voided }
  rescue ActiveRecord::RecordNotFound
    :already_void
  end
```

The label id came from the carrier a moment before, so "no active label of
that id" says the label is void. The purpose of the handover is met, and the
receipt records which way.

## Starting a cancellation

<!-- snippet: examples/smallpress/app/journeys/cancellation.rb @ refactor-08 -->
```ruby
  def self.start(order_id:)
    Record.exists?(order_id:) || new(order_id:).launch
  end
```

An order has at most one cancellation. `start` launches one unless the order
has one, and the unique index on `cancellations.order_id` refuses a second row
if two requests arrive together.

The controller at `refactor-07`:

<!-- snippet: examples/smallpress/app/controllers/orders_controller.rb @ refactor-07 -->
```ruby
  def cancel
    order = Order.find(params[:id])

    if CancelOrder.new(order).call
      redirect_to order, notice: "Your order was cancelled."
    else
      redirect_to order, alert: "This order can no longer be cancelled."
    end
  end
```

And at `refactor-08`:

<!-- snippet: examples/smallpress/app/controllers/orders_controller.rb @ refactor-08 -->
```ruby
  def cancel
    order = Order.find(params[:id])

    if Fulfillment.for_order(order).cancellable?
      Cancellation.start(order_id: order.id)
      redirect_to order, notice: "Your order is being cancelled."
    else
      redirect_to order, alert: "This order can no longer be cancelled."
    end
  end
```

The request writes one row and books one job. The refund happens after the
response, so the page says "is being cancelled", and the status page reads
both runs.

<!-- snippet: examples/smallpress/app/controllers/orders_controller.rb @ refactor-08 -->
```ruby
  def status_message(order, fulfillment, cancellation)
    if FAILURES.key?(fulfillment.error) then failure_message(fulfillment.error, refunded: cancellation&.succeeded?)
    elsif cancellation then cancellation_message(cancellation)
    elsif fulfillment.succeeded? then "Your order is on its way. Tracking number: #{order.tracking_number}"
    # ...
  def cancellation_message(cancellation)
    cancellation.succeeded? ? "This order was cancelled." : "Your order is being cancelled."
  end

  def failure_message(reason, refunded:)
    "Something went wrong with your order: #{FAILURES.fetch(reason)}.#{" We have refunded your card." if refunded}"
  end
```

The button is offered while the fulfillment is not over and no cancellation
has been started.

<!-- snippet: examples/smallpress/app/views/orders/show.html.erb @ refactor-08 -->
```erb
<% if @fulfillment.cancellable? && !@cancellation %>
  <%= button_to "Cancel order", cancel_order_path(@order) %>
<% end %>
```

## A failed print starts one

A print run that fails ends the fulfillment, as chapter 7 showed. The customer
has paid by then. `Fulfillment` starts a cancellation before it fails.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ refactor-08 -->
```ruby
  stage def print
    excurse(@print_run ||= PrintRun.new(order_id:))
  rescue Journeys::Journey::ChildFailed => failure
    start_cancellation(order_id:)
    fail!(failure.reason)
  end
  # ...
  companion(:cancellations) { Cancellation }
  # ...
  docket unique_by: :order_id
  enact def start_cancellation!(order_id:) = cancellations.start(order_id:)
```

A child that fails raises `Journeys::Journey::ChildFailed` in the stage that
excursed it. The error holds the `child` and its `reason`. Unrescued, it fails
the parent with that reason, which is all chapter 7 needed. Rescued, the
parent decides: here it hands over one more effect and then fails for the same
reason. A child's snag or wait is not a `ChildFailed` and does not reach the
`rescue`.

The cancellation finds the fulfillment over, leaves it, and goes on to refund.
The two ways into a `Cancellation`, the customer's button and a failed print,
run the same four stages.

```mermaid
stateDiagram-v2
    state "Fulfillment in flight" as in_flight
    state "Fulfillment failed: cancelled" as called_off
    state "Fulfillment failed: print_rejected or print_overdue" as print_failed
    state "Fulfillment failed: card_declined" as declined
    state "Fulfillment succeeded" as shipped
    state "Cancellation" as cancellation

    [*] --> in_flight
    in_flight --> shipped
    in_flight --> declined
    in_flight --> print_failed: PrintRun fails
    in_flight --> cancellation: customer cancels
    print_failed --> cancellation: start_cancellation
    cancellation --> called_off: end_fulfillment, if not over
    cancellation --> [*]: refund, void, close
```

## The specs

`cancel_order_spec.rb` is deleted with the service: 6 examples.

### The journey group

<!-- snippet: examples/smallpress/spec/journeys/cancellation_spec.rb @ refactor-08 -->
```ruby
RSpec.describe Cancellation, type: :journey do
  provide(:order) { create_order(total_cents: 1600) }
  given { { order_id: order.id } }

  let(:charge_id) { "ch_123" }
  let(:label) { ShippingCarrier::PurchasedLabel.new(id: "lbl_123", tracking_number: "1ZTRACK") }
  let(:cancelled_at) { Time.utc(2026, 3, 1, 10, 0) }

  travelog :default do
    traverse to: :refund
    provide charge_id:, refund_charge: :refunded
    traverse to: :void
    provide label:, void_label: :voided
    traverse to: :close
    provide time_cancelled: cancelled_at
    traverse
  end

  it "ends the order's fulfillment before it does anything else" do
    run = walk(:end_fulfillment, expect: :refund)

    expect(run).to have_enacted(:end_fulfillment).with(order_id: order.id)
    expect(run).not_to have_enacted(:refund_charge)
  end
```

The order of the stages is a rule of the business here, so an example states
it.

### A provision cannot answer nil

The examples for an order with no charge and no label are not written with
`provide(:charge_id) { nil }`. The bench takes a nil provision to mean that
nothing was provided, and goes on to the need's own block. Those examples open
the need and let the simulated gateway answer.

<!-- snippet: examples/smallpress/spec/journeys/cancellation_spec.rb @ refactor-08 -->
```ruby
  passthrough :charge_id do
    accompany(:gateway) { PaymentGateway }
    # ...
    it "refunds nothing when the gateway holds no charge for the order" do
      run = walk(:refund, expect: :void)

      expect(run).not_to have_enacted(:refund_charge)
    end
  end
```

### One journey's spec, another journey's row

The `end_fulfillment` action is checked against a stored `Fulfillment`.

<!-- snippet: examples/smallpress/spec/journeys/cancellation_spec.rb @ refactor-08 -->
```ruby
  passthrough :end_fulfillment do
    accompany(:orders) { Order }
    accompany(:fulfillments) { Fulfillment }

    it "ends a fulfillment that is in flight" do
      Fulfillment.new(order_id: order.id).launch

      walk(:end_fulfillment)

      expect(Fulfillment.for_order(order)).to be_failed
      expect(Fulfillment.for_order(order).error).to eq(:cancelled)
    end

    it "leaves alone a fulfillment that is over" do
      Fulfillment.new(order_id: order.id).tap(&:launch).abandon!(:print_rejected)

      walk(:end_fulfillment, expect: :refund)

      expect(Fulfillment.for_order(order).error).to eq(:print_rejected)
    end
  end
```

The fulfillment in these examples is launched and not driven. A journey group
answers the needs of the journey it describes; a second journey driven inside
it would find its needs unanswered.

The support file from chapter 4 gave a journey group a registry holding one
haven. It now lays the in-memory haven for the described journey over the
app's registry, so the other journey is found in its table.

<!-- snippet: examples/smallpress/spec/support/journey_bench.rb @ refactor-08 -->
```ruby
RSpec.configure do |config|
  config.around(type: :journey) do |example|
    in_memory = Journeys::Journey.havens.with(described_class.name => Journeys::Journey::MemoryHaven.new)
    Journeys::Journey.with_havens(in_memory) { example.run }
  end
end
```

### The crash after the label is void

<!-- snippet: examples/smallpress/spec/journeys/cancellation_spec.rb @ refactor-08 -->
```ruby
    it "takes a label that is already void as voided, when the process died after voiding it" do
      provide(label:)
      retrace(to: :void)

      resumed = crash_in(:void, after: :void_label).resume
      resumed.continue

      expect(resumed).to be_past_void
      expect(ShippingCarrier::Label.active.count).to eq(0)
    end
```

Without the `rescue` in `void_label!` the resumed run snags on `void` at every
retry.

### An enactment off the main route

`start_cancellation` is handed over only when a print run fails, so the
default travelog never reaches it. A `passthrough` group generates an example
that retraces the default travelog with the seam open and requires the seam to
be crossed; for this enactment that example cannot pass. One example carries
the `passthrough:` tag by itself.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ refactor-08 -->
```ruby
  it "launches a cancellation of the order when the print run fails", passthrough: :start_cancellation do
    accompany(:cancellations) { Cancellation }
    retrace(to: :print)
    provide(:submit_print_job) { raise PrintVendor::Rejected }

    continue(expect: be_failed)

    expect(Journeys::JourneyJob).to have_been_enqueued.with("Cancellation", Cancellation.for_order(order).id)
  end
```

### The model group

The examples that were `CancelOrder`'s are here, driven by jobs, with two that
the service could not pass.

<!-- snippet: examples/smallpress/spec/journeys/cancellation_spec.rb @ refactor-08 -->
```ruby
  it "cancels an order whose card has not been charged, and charges nothing afterwards" do
    order = create_order(card_token: "tok_flaky")
    Fulfillment.new(order_id: order.id).launch
    perform_enqueued_jobs
    expect(Fulfillment.for_order(order)).to be_snagged

    Cancellation.start(order_id: order.id)
    work_off_due_jobs
    expect(cancellation_of(order)).to be_succeeded
    expect(Fulfillment.for_order(order).error).to eq(:cancelled)

    travel 1.hour
    work_off_due_jobs
    expect(PaymentGateway::Charge.succeeded.count).to eq(0)
  end
  # ...
  context "when the print vendor rejects the job" do
    it "refunds the charge without being asked" do
      order = order_at_the_printer(zine: create_zine(title: "Misprint", page_count: 10))

      expect(Fulfillment.for_order(order).error).to eq(:print_rejected)
      expect(cancellation_of(order)).to be_succeeded
      expect(PaymentGateway::Charge.succeeded.sole.refunded_at).to be_present
    end
  end
```

In the first, the fulfillment is snagged on a gateway timeout with a retry
booked. The cancellation ends it. An hour later the retry runs, finds the run
over, and the card is never charged.

### The request spec

<!-- snippet: examples/smallpress/spec/requests/orders_spec.rb @ refactor-08 -->
```ruby
    it "cancels the order" do
      order = order_at_the_printer

      post cancel_order_path(order)
      follow_redirect!
      expect(response.body).to include("Your order is being cancelled.")
      expect(response.body).not_to include("Cancel order")

      work_off_due_jobs
      get order_path(order)
      expect(response.body).to include("This order was cancelled.")
    end
```

## State of the app

- Journeys: `Fulfillment` and `Cancellation`, durable; `PrintRun`, held by
  `Fulfillment`.
- Service objects: `PlaceOrder`, which builds an order and launches its
  fulfillment. `CancelOrder` is deleted.
- Jobs: none of the app's own.
- Tables: `cancellations` is new, one row for each cancelled order.
- An order can be cancelled from the moment it is placed until its fulfillment
  is over. A failed print is refunded.
- Specs: 157 examples. `cancellation_spec.rb` is new, with 35.
