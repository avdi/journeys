# 6. Shipping

This chapter moves the last two steps into `Fulfillment`: buying the shipping
label and telling the customer. The label is bought by a `transact` that sends
an idempotency key, which closes the crash window that chapter 0 showed first.
The email starts as a stage that calls an `enact`, and ends as one
declaration that is both. With every step in the journey,
nothing reads `orders.status` to learn where the process stands, and the
column is dropped. The status page reads the run. `BuyShippingLabel`,
`ShipOrderJob` and `ApplicationJob`'s retry rule are deleted.

## What is replaced

<!-- snippet: examples/smallpress/app/services/buy_shipping_label.rb @ refactor-05 -->
```ruby
  def call
    return if order.label_id
    return unless order.status == "printed"

    label = ShippingCarrier.buy_label(to: order.customer.shipping_address, weight_grams: order.weight_grams)
    order.update!(
      status: "shipped",
      label_id: label.id,
      tracking_number: label.tracking_number,
      shipped_at: Time.current
    )
    OrderMailer.shipped(order).deliver_later
  end
```

The first line guards the purchase with a column that the `update!` below
writes. A process that stops between the purchase and the `update!` leaves no
`label_id`, and the job's retry buys a second label. This is problem 4 as
chapter 0 stated it.

## The stages

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ refactor-05 -->
```ruby
  stage def send_to_shipping
    record_printed(order_id:)
    request_shipping(order_id:)
  end
```

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ refactor-06 -->
```ruby
  stage def ship
    order = self.order
    buy_label(order_id:, to: order.customer.shipping_address, weight_grams: order.weight_grams, idempotency_key: order.reference)
    label = need(:label, order.reference)
    record_shipment(order_id:, label_id: label.id, tracking_number: label.tracking_number, shipped_at: time_shipped)
  end
  # ...
  need(:label) { |idempotency_key| carrier.find_label(idempotency_key) }
  # ...
  need(:time_shipped, default_of: :now)
  # ...
  companion(:carrier) { ShippingCarrier }
  # ...
  docket unique_by: :order_id, to: Symbol
  transact def buy_label!(order_id:, to:, weight_grams:, idempotency_key:)
    carrier.buy_label(to:, weight_grams:, idempotency_key:).then { :bought }
  end
  # ...
  enact def record_shipment!(order_id:, label_id:, tracking_number:, shipped_at:)
    orders.find(order_id).record_shipment(label_id:, tracking_number:, shipped_at:)
  end
```

`ship` is written with forms the earlier chapters built: a `transact` with a
key, a need asked by instance, a time read as a need, an `enact`.

The email to the customer is a stage after it. Its first form is a stage that
calls an effect, as every stage so far has:

```ruby
stage def notify
  send_shipping_notice(order_id:)
end

docket unique_by: :order_id
enact def send_shipping_notice!(order_id:) = mailer.shipped(orders.find(order_id)).deliver_later
```

The app runs in this form, from the form to the tracking number. The sections
after the next one change three things about these effects, and the last
change renames the stage.

At the end of the chapter the itinerary is the whole process.

```ruby
Fulfillment.new(order_id: 12).itinerary
# => [:embark, :charge, :send_to_printer, :await_print, :ship, :send_shipping_notice, :arrive]
```

```mermaid
flowchart LR
    embark([embark]) --> charge --> send_to_printer --> await_print --> ship --> send_shipping_notice --> arrive([arrive]) --> finished(((finished)))
    await_print -- "not done: wait 30 s" --> await_print
```

![Route map of Fulfillment after chapter 6, with its failure exits and its wait](../diagrams/route-refactor-06.svg)

## Buying the label once

`ship` is the third stage with the shape of chapter 4.

| | `charge` | `send_to_printer` | `ship` |
|---|---|---|---|
| `transact`, with the order's reference as key | `charge_card` | `submit_print_job` | `buy_label` |
| receipt | `:charged` | `:submitted` | `:bought` |
| the provider's answer, read as a need | `charge_id` | `print_job_id` | `label` |
| filed by an `enact` | `record_payment` | kept in `@print_job_id` | `record_shipment` |

`need(:label, order.reference)` answers a `ShippingCarrier::PurchasedLabel`,
which has the label's id and its tracking number. The stage uses it at once
and does not keep it.

The reproduction from chapter 0 was this spec, which passed:

```ruby
it "buys a second label when the first purchase was not recorded" do
  order = create_order(status: "printed")
  order.define_singleton_method(:update!) { |*| raise ActiveRecord::ConnectionTimeoutError }

  expect { BuyShippingLabel.new(order).call }.to raise_error(ActiveRecord::ConnectionTimeoutError)
  BuyShippingLabel.new(Order.find(order.id)).call

  expect(ShippingCarrier::Label.count).to eq(2)
end
```

The same two interruptions are in the journey's suite, and each ends with one
label.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ refactor-06 -->
```ruby
  passthrough :buy_label do
    accompany(:carrier) { ShippingCarrier }
    # ...
    it "buys one label when recording the shipment raises" do
      provide label: purchased_label, time_shipped: shipped_at
      retrace(to: :ship)
      fail_at(:record_shipment, with: ActiveRecord::ConnectionTimeoutError, once: true)

      continue(expect: be_snagged)
      run = continue(expect: :send_shipping_notice)

      expect(run).to have_enacted(:buy_label).once
      expect(ShippingCarrier::Label.count).to eq(1)
    end

    it "buys one label when the process dies before the stage ends" do
      provide label: purchased_label, time_shipped: shipped_at
      retrace(to: :ship)

      resumed = crash_in(:ship, after: :buy_label).resume
      resumed.continue

      expect(resumed).to have_enacted(:buy_label).exactly(2).times
      expect(ShippingCarrier::Label.count).to eq(1)
    end
  end
```

In the first, the record of the shipment fails, the stage snags, and the
ledger answers the retry: `buy_label` is handed over once. In the second, the
process dies before the ledger is written, `buy_label` is handed over twice,
and the carrier answers the repeated key with the first label.

```mermaid
sequenceDiagram
    participant J1 as JourneyJob, first process
    participant J2 as JourneyJob, second process
    participant R as fulfillments row
    participant C as ShippingCarrier

    J1->>R: find: stage ship, ledger has no buy_label
    J1->>C: buy_label, key SP-000012
    C-->>J1: lbl_41, 1Z55AF
    Note over J1: the process dies here
    J2->>R: find: stage ship, ledger has no buy_label
    J2->>C: buy_label, key SP-000012
    C-->>J2: lbl_41, 1Z55AF, the first label
    J2->>C: find_label(SP-000012)
    C-->>J2: lbl_41, 1Z55AF
    J2->>R: boundary: ledger has buy_label, record_shipment
```

`ShippingCarrier::RateLimited` is not declared, so a rate limit snags the run
on `ship` and the job is retried.

## More about `enact`

Shipping uses three options of an effect's `docket` that the earlier chapters
did not need. Each replaces code that could be written by hand.

### `given:`

`record_shipment` takes a time. Nothing stops a stage from handing it a
string, and the model would write the string to the column. The action can
check:

```ruby
enact def record_shipment!(order_id:, label_id:, tracking_number:, shipped_at:)
  raise ArgumentError, "shipped_at is #{shipped_at.class}, not a Time" unless shipped_at.is_a?(Time)
  orders.find(order_id).record_shipment(label_id:, tracking_number:, shipped_at:)
end
```

The check runs where the action runs. The bench does not run actions, so this
example passes, with a string for the time:

```ruby
it "records the shipment" do
  provide buy_label: :bought, label: purchased_label, time_shipped: "2026-03-01 09:30"

  run = walk(:ship, expect: :notify)

  expect(run).to have_enacted(:record_shipment)
end
```

The check belongs to the handover, not to the action. `given:` puts it there.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ refactor-06 -->
```ruby
  docket given: { label_id: String, tracking_number: String, shipped_at: Time }
  enact def record_shipment!(order_id:, label_id:, tracking_number:, shipped_at:)
    orders.find(order_id).record_shipment(label_id:, tracking_number:, shipped_at:)
  end
```

`given:` names the type of a payload keyword. A handover whose payload does
not fit is refused before the action runs, on the bench as in production. The
example above now fails:

```
Journeys::Journey::StageError:
  enact :record_shipment for Fulfillment: payload :shipped_at is String, which Time does not admit
```

The value of each key is anything that answers `===`: a class, a range, a
regular expression.

### `guaranteed:`

A run that finishes without sending the notice has done something wrong. A
later edit could make the notice conditional, or empty the stage. The journey
can check at its end. `arrive` is the last stage of every itinerary, and a
journey may define it:

```ruby
stage def notify
  send_shipping_notice(order_id:)
end

def arrive
  raise "the shipping notice was not sent" unless enacted?(:send_shipping_notice, order_id:)
end
```

With the body of `notify` deleted, the run stops short of finishing:

```ruby
run.traverse(wait: false)
# => #<Fulfillment id: 1, stage: :arrive>
run.snagged?   # => true
run.error      # => #<RuntimeError: the shipping notice was not sent>
```

The check names the effect a second time, a long way from its declaration,
and each effect that must not be skipped adds a line to `arrive`.
`guaranteed: true` states the same rule on the declaration.

```ruby
docket unique_by: :order_id, guaranteed: true
enact def send_shipping_notice!(order_id:) = mailer.shipped(orders.find(order_id)).deliver_later
```

A run that reaches the end of its itinerary without having handed the effect
over raises, and `arrive` is not defined:

```
Journeys::Journey::UnfulfilledEnactment:
  Fulfillment finished without enacting :send_shipping_notice, which its declaration guarantees
```

Every spec that walks the journey to its end fails with it.

### A stage that is one effect

`notify` does one thing: it hands over `send_shipping_notice` with the run's
order id. The step has two names, one in the itinerary and one in the ledger,
and two definitions that say nothing apart. A stage whose whole body is one
handover can be declared as the effect itself.

```ruby
stage enact def send_shipping_notice!(order_id:) = mailer.shipped(orders.find(order_id)).deliver_later
```

`stage enact def` declares the effect `send_shipping_notice` and a stage of
the same name whose body is the handover. Written like this it is refused
when the stage runs:

```
Journeys::Journey::StageError:
  enact :send_shipping_notice for Fulfillment: payload is missing required keyword(s) [:order_id]
```

`notify` passed `order_id:` to the effect. A stage takes no arguments, so
nothing passes it now. `payload:` supplies the keywords: a lambda, run on the
journey, that returns them.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ refactor-06 -->
```ruby
  docket payload: -> { { order_id: } }, unique_by: :order_id, guaranteed: true
  stage enact def send_shipping_notice!(order_id:) = mailer.shipped(orders.find(order_id)).deliver_later
```

The one declaration stands for the stage `notify` and the `enact def` it
called. It sits with the other stages, in its place in the itinerary, and the
stage is named `send_shipping_notice` from here on.

### What an action may do

Every action in `Fulfillment` is one statement. That is a rule, and it has
reasons.

- An action calls one collaborator, once. A loop over effects belongs in the
  stage, around a one-line effect.
- An action writes nothing on the journey: no instance variable, no member.
  The bench does not run actions, and a `unique_by:` effect skips its action
  on a repeat, so a value set in an action is absent on both paths.
- An action has no `rescue`. An error leaves the handover unrecorded and goes
  to the stage, where `fail_on` or the stage itself deals with it.
- An action does not end the run. Only a stage calls `fail!`.
- An `enact` returns `nil`. If the journey needs anything back, the effect is
  a `transact`, or the answer is read as a need.

### The ledger

Each handover is entered in the run's ledger, the `enacted` column. The ledger
of a finished run:

```json
{
  "charge_card": { "12": ["2026-03-01T09:00:00Z", "charged"] },
  "record_payment": "2026-03-01T09:00:00Z",
  "submit_print_job": { "12": ["2026-03-01T09:00:00Z", "submitted"] },
  "record_printing": "2026-03-01T09:00:00Z",
  "send_confirmation": { "12": "2026-03-01T09:00:00Z" },
  "buy_label": { "12": ["2026-03-01T09:21:00Z", "bought"] },
  "record_shipment": "2026-03-01T09:21:00Z",
  "send_shipping_notice": { "12": "2026-03-01T09:21:00Z" }
}
```

An effect with `unique_by:` has an entry for each value of its key. A
`transact` has its receipt beside the time. The ledger holds names, keys,
times and receipts, and no payloads. It outlives the run's members: it is
still in the row after the run has finished.

A run answers questions about its ledger.

```ruby
run = Fulfillment.for_order(order)
run.enacted?(:buy_label)                              # => true
run.enacted?(:send_shipping_notice, order_id: 12)     # => true
run.enacted_at(:record_shipment)                      # => "2026-03-01T09:21:00Z"
```

The ledger records that the journey handed something over, and when. It does
not record what the world did with it. An entry for `send_shipping_notice`
means the mail was given to the mail queue.

## `orders.status` is dropped

The services used `status` for three things: to pass control from one step to
the next, to guard each step against running twice or out of turn, and to
tell the customer what was happening. The itinerary does the first. The run's
position and ledger do the second. The third is the only reader left.

### The status page reads the run

<!-- snippet: examples/smallpress/app/controllers/orders_controller.rb @ refactor-05 -->
```ruby
  def status_message(order, fulfillment)
    return "Something went wrong with your order: #{FAILURES.fetch(fulfillment.error)}" if fulfillment&.failed?

    case order.status
    when "pending" then "We are processing your payment."
    when "paid" then "Payment received. We are sending your zines to the printer."
    when "printing" then "Your zines are being printed."
    when "printed" then "Your zines are printed and waiting for a shipping label."
    when "shipped" then "Your order is on its way. Tracking number: #{order.tracking_number}"
    when "cancelled" then "This order was cancelled."
    end
  end
```

<!-- snippet: examples/smallpress/app/controllers/orders_controller.rb @ refactor-06 -->
```ruby
  def show
    @order = Order.find(params[:id])
    @fulfillment = Fulfillment.for_order(@order)
    @status_message = status_message(@order, @fulfillment)
  end
  # ...
  def status_message(order, fulfillment)
    if fulfillment.failed? then failure_message(fulfillment.error)
    elsif fulfillment.succeeded? then "Your order is on its way. Tracking number: #{order.tracking_number}"
    elsif fulfillment.past?(:await_print) then "Your zines are printed and waiting for a shipping label."
    elsif fulfillment.past?(:send_to_printer) then "Your zines are being printed."
    elsif fulfillment.past?(:charge) then "Payment received. We are sending your zines to the printer."
    else "We are processing your payment."
    end
  end

  def failure_message(reason)
    return "This order was cancelled." if reason == :cancelled

    "Something went wrong with your order: #{FAILURES.fetch(reason)}"
  end
```

The page asks two kinds of question. `failed?` and `succeeded?` ask how the
run ended. `past?(:stage)` asks how far it has got. The tracking number is
still read from the order, because it is a fact about the order.

Each sentence is tied to a stage by name. `past?(:send_to_printer)` is true
while the run waits on `await_print`, while it snags there, and at every
later stage. A stage name that the journey does not declare raises, so a
renamed stage breaks the page's spec and not the page.

### The two models

In chapter 0 the state of an order's process was one column with seven values,
written by six classes.

```mermaid
stateDiagram-v2
    [*] --> pending: PlaceOrder
    pending --> paid: ChargeCard
    pending --> failed: ChargeCard
    paid --> printing: SubmitPrintJob
    printing --> printed: CheckPrintJob
    printing --> failed: CheckPrintJob
    printed --> shipped: BuyShippingLabel
    pending --> cancelled: CancelOrder
    paid --> cancelled: CancelOrder
    printing --> cancelled: CancelOrder
    printed --> cancelled: CancelOrder
    shipped --> [*]
    failed --> [*]
    cancelled --> [*]
```

The run separates what the column mixed. A run has a position, which is a
stage of the itinerary, and an outcome, which is one of five.

```mermaid
stateDiagram-v2
    [*] --> in_flight: launch
    in_flight --> in_flight: a stage returns
    in_flight --> waiting: wait, not due
    waiting --> in_flight: driven when the wait is due
    in_flight --> snagged: a stage raises
    snagged --> in_flight: driven again
    in_flight --> failed: fail_on, fail!
    in_flight --> finished: arrive returns
    in_flight --> failed: abandon!
    waiting --> failed: abandon!
    snagged --> failed: abandon!
    finished --> [*]
    failed --> [*]

    note right of failed
        error holds the reason:
        card_declined, print_rejected,
        print_overdue, cancelled
    end note
    note left of in_flight
        position: embark, charge,
        send_to_printer, await_print,
        ship, send_shipping_notice, arrive
    end note
```

| Chapter 0 | Now |
|---|---|
| `pending` | in flight, not past `charge` |
| `paid` | past `charge`, not past `send_to_printer` |
| `printing` | past `send_to_printer`, not past `await_print`; usually waiting |
| `printed` | past `await_print`, not finished |
| `shipped` | finished |
| `failed` | failed, with a reason that says which step: `card_declined`, `print_rejected`, `print_overdue` |
| `cancelled` | failed, with the reason `cancelled` |
| no value | snagged, at any stage, with the error's class name |

`failed` in chapter 0 did not say whether the customer's money was held. The
reason does: a run that failed as `card_declined` never charged, and its
ledger has no `charge_card`.

The run's model is the same for every journey. Nothing in `Fulfillment`
declares it, and nothing in the app writes it.

### The column

<!-- snippet: examples/smallpress/db/migrate/20260401000001_drop_order_status.rb @ refactor-06 -->
```ruby
class DropOrderStatus < ActiveRecord::Migration[8.1]
  def change
    remove_index :orders, :status
    remove_column :orders, :status, :string, null: false, default: "pending"
  end
end
```

<!-- snippet: examples/smallpress/db/schema.rb @ refactor-06 -->
```ruby
  create_table "orders", force: :cascade do |t|
    t.integer "customer_id", null: false
    t.string "card_token", null: false
    t.integer "total_cents", default: 0, null: false
    t.string "payment_charge_id"
    t.string "print_vendor"
    t.string "label_id"
    t.string "tracking_number"
    t.datetime "paid_at"
    t.datetime "shipped_at"
    t.datetime "cancelled_at"
```

Every remaining column describes the order: who bought it, what was paid,
which vendor printed it, which label carries it, and when. The five columns
that chapter 0 assigned to the process are gone.

`Order` loses `STATUSES`, `CANCELLABLE_STATUSES`, the validation and
`cancellable?`. Its `record_` methods write facts and no status.

<!-- snippet: examples/smallpress/app/models/order.rb @ refactor-06 -->
```ruby
  def record_payment(charge_id)
    update!(payment_charge_id: charge_id, paid_at: Time.current)
  end

  def record_printing
    update!(print_vendor: thick_zine? ? "perfect-bound-press" : "staple-and-fold")
  end

  def record_shipment(label_id:, tracking_number:, shipped_at:)
    update!(label_id:, tracking_number:, shipped_at:)
  end
```

Whether an order can be cancelled was a list of statuses. It is a question
about the run, so the run answers it.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ refactor-06 -->
```ruby
  def cancellable? = past_charge? && !over?
```

A journey's public methods are the driving verbs, the predicates, and readers
such as this one, which say something about the run in the app's terms. The
view and `CancelOrder` ask it.

<!-- snippet: examples/smallpress/app/services/cancel_order.rb @ refactor-06 -->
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

## The retry rule

<!-- snippet: examples/smallpress/app/jobs/application_job.rb @ refactor-05 -->
```ruby
class ApplicationJob < ActiveJob::Base
  retry_on StandardError, attempts: 5, wait: :polynomially_longer
end
```

<!-- snippet: examples/smallpress/app/jobs/application_job.rb @ refactor-06 -->
```ruby
class ApplicationJob < ActiveJob::Base
end
```

`ShipOrderJob` was the last job under the rule. The app has no job class of
its own. The process runs on `Journeys::JourneyJob`, whose retry rule is in
the initializer and applies only to snags.

## The specs

`buy_shipping_label_spec.rb` and `ship_order_job_spec.rb` are deleted: seven
examples, each with a stubbed carrier or a doubled service.

The travelog gains its last stretch.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ refactor-06 -->
```ruby
  let(:purchased_label) { ShippingCarrier::PurchasedLabel.new(id: "lbl_123", tracking_number: "1ZTRACK") }
  let(:shipped_at) { Time.utc(2026, 3, 1, 9, 30) }

  travelog :default do
    # ...
    provide print_status: :done
    traverse to: :ship
    provide buy_label: :bought, label: purchased_label, time_shipped: shipped_at
    traverse
  end
```

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ refactor-06 -->
```ruby
  it "files the label and its tracking number on the order" do
    provide buy_label: :bought, label: purchased_label, time_shipped: shipped_at

    run = walk(:ship, expect: :send_shipping_notice)

    expect(run).to have_enacted(:record_shipment)
      .with(order_id: order.id, label_id: "lbl_123", tracking_number: "1ZTRACK", shipped_at: shipped_at)
  end
  # ...
  it "tells the customer once the order has shipped" do
    run = retrace

    expect(run).to be_succeeded
    expect(run).to have_enacted(:send_shipping_notice).with(order_id: order.id)
  end

  it "has told the customer nothing before the label is bought" do
    run = retrace(to: :ship)

    expect(run).to have_enacted(:send_confirmation)
    expect(run).not_to have_enacted(:send_shipping_notice)
  end
```

`shipped_at` was a call to `Time.current` inside the service, and its spec
froze the clock to check it. Here the time is a need, the spec provides it,
and the assertion names the value.

The specs that set `status:` on an order to put it somewhere in the process
now put it there by running the process. Two helpers do it.

<!-- snippet: examples/smallpress/spec/support/factories.rb @ refactor-06 -->
```ruby
  def order_at_the_printer(**attributes)
    create_order(**attributes).tap do |order|
      Fulfillment.new(order_id: order.id).launch
      work_off_due_jobs
    end.reload
  end

  def shipped_order
    order_at_the_printer.tap do
      travel PrintVendor.turnaround + 1.minute
      work_off_due_jobs
    end.reload
  end
```

<!-- snippet: examples/smallpress/spec/requests/orders_spec.rb @ refactor-05 -->
```ruby
    it "offers to cancel only while the order can be cancelled" do
      get order_path(create_order(status: "paid"))
      expect(response.body).to include("Cancel order")

      get order_path(create_order(status: "shipped"))
      expect(response.body).not_to include("Cancel order")
    end
```

<!-- snippet: examples/smallpress/spec/requests/orders_spec.rb @ refactor-06 -->
```ruby
    it "offers to cancel only while the order can be cancelled" do
      get order_path(order_at_the_printer)
      expect(response.body).to include("Cancel order")

      get order_path(shipped_order)
      expect(response.body).not_to include("Cancel order")
    end
```

An order made with `status: "shipped"` had no label, no tracking number and no
charge. An order made by `shipped_order` has all three, because the process
that ships an order made it.

`cancel_order_spec.rb` stubbed the gateway and the carrier and set a status
for each case. It now uses the same helpers and the simulated providers, and
has no stub. The request spec for cancelling doubled `CancelOrder`; it posts
to a real order.

The model group drives the whole journey through the job.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ refactor-06 -->
```ruby
  it "ships a printed order and tells the customer" do
    launch
    work_off_due_jobs
    travel PrintVendor.turnaround + 1.minute

    work_off_due_jobs

    label = ShippingCarrier::Label.sole
    expect(order.reload).to have_attributes(label_id: label.reference, tracking_number: label.tracking_number)
    expect(ActionMailer::Base.deliveries.last.subject).to eq("Your order #{order.reference} is on its way")
    expect(stored_run.enacted?(:send_shipping_notice, order_id: order.id)).to be(true)
  end
```

## State of the app

- Journeys: `Fulfillment` carries the whole process. Stages `charge`,
  `send_to_printer`, `await_print`, `ship`, `send_shipping_notice`. Three
  `transact`s, each with an idempotency key; five `enact`s.
- Service objects: `PlaceOrder`, `CancelOrder`. `BuyShippingLabel` is deleted.
- Jobs: none of the app's own. `ShipOrderJob` is deleted, and `ApplicationJob`
  has no retry rule.
- `orders`: ten columns of order data. `status` is dropped.
- The status page and the cancel button read the run.
- A failed print is not refunded, and an order cannot be cancelled before its
  card is charged. Chapter 8 deals with both.
- Specs: 117 examples.
