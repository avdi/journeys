# 9. A second journey

This chapter lets a customer cancel an order. Cancelling is a process of its
own: end the fulfillment, refund the charge, void the label, record the
cancellation, tell the customer. It is written as a second durable journey,
`Cancellation`. The chapter adds one verb, `abandon!`, which ends a run from
outside it, and one error, `ChildFailed`, which a parent rescues to act when
its child fails. A failed print starts a cancellation, so the customer's money
is returned. Every other declaration in the chapter is one an earlier chapter
taught.

## Why cancelling is a journey

Cancelling an order has five effects, on four collaborators.

1. The order's `Fulfillment` must stop, wherever it stands.
2. The gateway must refund the charge, if there is one.
3. The carrier must void the label, if there is one.
4. The order must record that it was cancelled.
5. The customer must be told.

Two of them call providers that time out. If the five ran in a web request,
a timeout on the refund would leave the fulfillment ended, the money kept, and
an error page, with no record of which effects had happened. That is the
problem chapter 5 solved for charging. The answer is the same: stages, a row,
a ledger and a job.

## The journey

<!-- snippet: examples/smallpress-greenfield/app/journeys/cancellation.rb @ scratch-09 -->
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

Its itinerary is `embark`, `end_fulfillment`, `refund`, `void`, `close`,
`arrive`. One of its companions is another journey's class: `fulfillments` is
`Fulfillment`.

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

<!-- snippet: examples/smallpress-greenfield/db/migrate/20260601000001_create_cancellations.rb @ scratch-09 -->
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

<!-- snippet: examples/smallpress-greenfield/app/journeys/cancellation/record.rb @ scratch-09 -->
```ruby
class Cancellation::Record < ApplicationRecord
  include Journeys::ActiveRecordHaven::Record

  self.table_name = "cancellations"
  persists "Cancellation"
end
```

<!-- snippet: examples/smallpress-greenfield/config/initializers/journeys.rb @ scratch-09 -->
```ruby
Journeys::Journey.havens.register "Fulfillment", Journeys::ActiveRecordHaven.new(record: "Fulfillment::Record")
Journeys::Journey.havens.register "Cancellation", Journeys::ActiveRecordHaven.new(record: "Cancellation::Record")
```

`JourneyJob` drives it, with the retry rule of chapter 5. The job takes the
journey's class name and the run's id, so one job class serves both journeys.
A refund that times out is a snag; the job is retried; the stages that
completed are not run again.

`Cancellation` has no snapshot member. Nothing one stage learns is kept for
another: each stage asks the provider what it needs to know.

## Ending a run from outside

A stage ends its own run with `fail!`. Nothing is running a `Fulfillment` that
waits for the printer, and it is that run a cancellation must end.
`abandon!(reason)` ends a run that nobody is stepping.

<!-- snippet: examples/smallpress-greenfield/app/journeys/fulfillment.rb @ scratch-09 -->
```ruby
  def cancellable? = !over?

  def cancel
    abandon!(:cancelled) unless over?
  end
```

These two are public methods of `Fulfillment`, above `private`. A journey's
public methods are the driving verbs, the predicates, and readers and commands
such as these, which speak of the run in the app's terms.

`abandon!` writes the row at once. This is the row of a fulfillment that was
waiting for the printer when it was abandoned:

| Column | Before | After |
|---|---|---|
| `stage` | `print` | `print` |
| `log` | `["embark", "charge", "confirm"]` | `["embark", "charge", "confirm"]` |
| `failed` | `false` | `true` |
| `abandonment_reason` | `NULL` | `cancelled` |
| `wake_at` | `2026-03-01 09:00:30` | `NULL` |
| `print_run` | the child, on `await_print` | `NULL` |

- `failed?` and `over?` are true, and `error` is the reason given.
- The stage and the log are as they were, so the row still says how far the
  run got.
- The wait is gone, and the snapshot members are cleared: the run cannot be
  resumed, so it keeps nothing to resume with.
- The `JourneyJob` booked for the next poll still runs. It finds a run that is
  over and does nothing.

The reason is required. It is the value the status page and an operator read,
and it is a symbol the app chose, as with `fail!`. The word differs because
the claim differs: `fail!` says the business of the run failed; `abandon!`
says the run was called off.

`abandon!` on a run that is over raises a `StageError`, "journey already
failed", so `cancel` asks first. A fulfillment that has already failed needs
no ending, and its reason stands.

For `Cancellation`, ending the fulfillment is an effect on the world outside
it, so it is an enactment. `stage enact def`, from chapter 7, makes it a stage
of its own.

### When the run moves at the same moment

Every write of a run's row carries the version the run was read at. If a job
moved the fulfillment after `for_order` read it, `abandon!` is refused.

<!-- snippet: examples/smallpress-greenfield/spec/journeys/cancellation_spec.rb @ scratch-09 -->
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
    C->>G: find_charge("SP-000001")
    G-->>C: ch_84e6e0020e51
    C->>G: refund(ch_84e6e0020e51)
    C->>S: find_label("SP-000001")
    S-->>C: none
    C->>M: close: cancelled(order)
    Note over F: the JourneyJob booked for the next poll finds the run over
```

<!-- diagram: timeline : A horizontal time axis from 09:00:00 to 09:05:30 with two lanes. Top lane "Fulfillment": at 09:00:00 a short solid block labelled "charge, confirm, print: submit"; from 09:00:00 a hatched stretch labelled "waiting on the printer" broken into 30 second pieces with a small dot at each wake_at; at 09:05:00 the hatching stops at a vertical bar labelled "abandon!(:cancelled)"; after it a flat grey line labelled "failed, over, still on print". At 09:05:30 a small hollow dot on the grey line labelled "booked JourneyJob runs, finds the run over". Bottom lane "Cancellation": empty until 09:05:00, where a marker above the lane reads "customer clicks Cancel order"; then four short solid blocks in a row labelled end_fulfillment, refund, void, close, and a terminus bar "finished". A vertical arrow from the end_fulfillment block up to the abandon! bar in the top lane. Under the refund block a tag "refund ch_84e6e0020e51"; under the void block a tag "no label, nothing to void"; under the close block a tag "cancelled_at 09:05:00, email". -->

## What there is to undo

The order has a `payment_charge_id` column. `Cancellation` does not read it.
It asks the gateway.

<!-- snippet: examples/smallpress-greenfield/app/journeys/cancellation.rb @ scratch-09 -->
```ruby
  stage def refund
    charge_id = need(:charge_id, order.reference)
    refund_charge(order_id:, charge_id:) if charge_id
  end
```

The need is the one `Fulfillment` declares: the charge the gateway holds under
the order's idempotency key. The column is written a moment after the gateway
takes the money, by a later line of `charge`. The gateway answers correctly in
three cases, and the column in two.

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
interval chapter 5 described remains: the process can die after the provider
acted and before the receipt is written, and the resumed stage calls again.

The gateway refunds a charge once however often it is asked. The carrier is
stricter: `void_label` finds no active label the second time and raises. The
action takes that answer for what it means.

<!-- snippet: examples/smallpress-greenfield/app/journeys/cancellation.rb @ scratch-09 -->
```ruby
  docket unique_by: :order_id, to: Symbol
  transact def void_label!(order_id:, label_id:)
    carrier.void_label(label_id).then { :voided }
  rescue ActiveRecord::RecordNotFound
    :already_void
  end
```

Chapter 4 gave the rule that an action has no `rescue`. The rule keeps an
action from hiding an error that the stage should see. This `rescue` hides
nothing. The label id came from the carrier a moment before, so "no active
label of that id" says the label is void. The purpose of the handover is met,
and the receipt records which way.

## Starting a cancellation

<!-- snippet: examples/smallpress-greenfield/app/journeys/cancellation.rb @ scratch-09 -->
```ruby
  def self.start(order_id:)
    Record.exists?(order_id:) || new(order_id:).launch
  end
```

An order has at most one cancellation. `start` launches one unless the order
has one, and the unique index on `cancellations.order_id` refuses a second row
if two requests arrive together.

<!-- snippet: examples/smallpress-greenfield/config/routes.rb @ scratch-09 -->
```ruby
  resources :orders, only: %i[new create show] do
    post :cancel, on: :member
  end
```

<!-- snippet: examples/smallpress-greenfield/app/controllers/orders_controller.rb @ scratch-09 -->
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

<!-- snippet: examples/smallpress-greenfield/app/controllers/orders_controller.rb @ scratch-09 -->
```ruby
  def show
    @order = Order.find(params[:id])
    @fulfillment = Fulfillment.for_order(@order)
    @cancellation = Cancellation.for_order(@order)
    @status_message = status_message(@order, @fulfillment, @cancellation)
  end
  # ...
  def status_message(order, fulfillment, cancellation)
    if FAILURES.key?(fulfillment.error) then failure_message(fulfillment.error, refunded: cancellation&.succeeded?)
    elsif cancellation then cancellation_message(cancellation)
    elsif fulfillment.succeeded? then "Your order is on its way. Tracking number: #{order.tracking_number}"
    elsif fulfillment.past?(:print) then "Your zines are printed and waiting for a shipping label."
    elsif fulfillment.past?(:confirm) then "Your zines are being printed."
    elsif fulfillment.past?(:charge) then "Payment received. We are sending your zines to the printer."
    else "We are processing your payment."
    end
  end

  def cancellation_message(cancellation)
    cancellation.succeeded? ? "This order was cancelled." : "Your order is being cancelled."
  end

  def failure_message(reason, refunded:)
    "Something went wrong with your order: #{FAILURES.fetch(reason)}.#{" We have refunded your card." if refunded}"
  end
```

A fulfillment that failed as `:cancelled` is not in `FAILURES`, so the page
goes on to the cancellation and reports that.

The button is offered while the fulfillment is not over and no cancellation
has been started.

<!-- snippet: examples/smallpress-greenfield/app/views/orders/show.html.erb @ scratch-09 -->
```erb
<% if @fulfillment.cancellable? && !@cancellation %>
  <%= button_to "Cancel order", cancel_order_path(@order) %>
<% end %>
```

`cancellable?` is `!over?`. An order can be cancelled from the moment it is
placed, before its card is charged, and while a charge is snagged on a
timeout.

## A failed print starts one

A print run that fails ends the fulfillment, as chapter 8 showed. The customer
has paid by then. `Fulfillment` starts a cancellation before it fails.

<!-- snippet: examples/smallpress-greenfield/app/journeys/fulfillment.rb @ scratch-09 -->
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
the parent with that reason, which is all chapter 8 needed. Rescued, the
parent decides: here it hands over one more effect and then fails for the same
reason. A child's snag or wait is not a `ChildFailed` and does not reach the
`rescue`.

The cancellation finds the fulfillment over, leaves it, and goes on to refund.
The two ways into a `Cancellation`, the customer's button and a failed print,
run the same four stages.

Each journey is a companion of the other: `Cancellation` ends a `Fulfillment`,
and `Fulfillment` starts a `Cancellation`. Neither drives the other. Each acts
on the other through one public method, in an enactment, and the two runs have
separate rows and separate jobs. `PrintRun` is a different relation: it is a
child, driven inside its parent's stage and stored in its parent's row.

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

### The journey group

<!-- snippet: examples/smallpress-greenfield/spec/journeys/cancellation_spec.rb @ scratch-09 -->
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

<!-- snippet: examples/smallpress-greenfield/spec/journeys/cancellation_spec.rb @ scratch-09 -->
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

<!-- snippet: examples/smallpress-greenfield/spec/journeys/cancellation_spec.rb @ scratch-09 -->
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

The support file of chapter 5 lays an in-memory haven for the described
journey over the app's registry. The other journey is found in its table.

<!-- snippet: examples/smallpress-greenfield/spec/support/journey_bench.rb @ scratch-09 -->
```ruby
RSpec.configure do |config|
  config.around(type: :journey) do |example|
    in_memory = Journeys::Journey.havens.with(described_class.name => Journeys::Journey::MemoryHaven.new)
    Journeys::Journey.with_havens(in_memory) { example.run }
  end
end
```

### The crash after the label is void

<!-- snippet: examples/smallpress-greenfield/spec/journeys/cancellation_spec.rb @ scratch-09 -->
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

The parent's journey group states that a failed print run hands over
`start_cancellation`.

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-09 -->
```ruby
    it "starts a cancellation of the order when the print run fails" do
      retrace(to: :print)
      provide(:submit_print_job) { raise PrintVendor::Rejected }

      run = continue(expect: be_failed)

      expect(run).to have_enacted(:start_cancellation).with(order_id: order.id)
    end
```

The real action needs an example too. `start_cancellation` is handed over only
when a print run fails, so the default travelog never reaches it. A
`passthrough` group generates an example that retraces the default travelog
with the seam open and requires the seam to be crossed; for this enactment
that example cannot pass. One example carries the `passthrough:` tag by
itself.

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-09 -->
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

<!-- snippet: examples/smallpress-greenfield/spec/journeys/cancellation_spec.rb @ scratch-09 -->
```ruby
  it "is started once for an order, however often it is asked for" do
    order = order_at_the_printer

    2.times { Cancellation.start(order_id: order.id) }

    expect(Cancellation::Record.where(order_id: order.id).count).to eq(1)
    expect(Journeys::JourneyJob).to have_been_enqueued.with("Cancellation", cancellation_of(order).id).once
  end

  it "ends the order's fulfillment, so that nothing is shipped" do
    order = order_at_the_printer

    Cancellation.start(order_id: order.id)
    work_off_due_jobs
    travel PrintVendor.turnaround + 1.minute
    work_off_due_jobs

    expect(Fulfillment.for_order(order).error).to eq(:cancelled)
    expect(ShippingCarrier::Label.count).to eq(0)
  end
  # ...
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

In the third, the fulfillment is snagged on a gateway timeout with a retry
booked. The cancellation ends it. An hour later the retry runs, finds the run
over, and the card is never charged.

The last needs no cancelling step of its own. `order_at_the_printer` works off
the due jobs, and the cancellation that the failed print started is one of
them.

### The request spec

<!-- snippet: examples/smallpress-greenfield/spec/requests/orders_spec.rb @ scratch-09 -->
```ruby
    it "offers to cancel only while the order can be cancelled" do
      get order_path(order_at_the_printer)
      expect(response.body).to include("Cancel order")

      get order_path(shipped_order)
      expect(response.body).not_to include("Cancel order")
    end
  end

  describe "POST /orders/:id/cancel" do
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
- Tables: `cancellations` is new, one row for each cancelled order.
- An order can be cancelled from the moment it is placed until its fulfillment
  is over. A failed print is refunded.
- The status page reads two runs.
- Specs: 157 examples. `cancellation_spec.rb` is new, with 35.
