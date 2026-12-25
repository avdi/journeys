# 7. Shipping

This chapter finishes the process. `Fulfillment` gains a `ship` stage, which
buys a shipping label once and files it on the order, and a
`send_shipping_notice` stage, which is declared as one effect. The dockets use
three options that the earlier chapters did not need: `given:`, `guaranteed:`
and `payload:`. The status page gains its last sentence, and the last unused
column of `orders` is dropped. A request spec follows one order from the form
to the carrier.

## The stages

<!-- snippet: examples/smallpress-greenfield/app/journeys/fulfillment.rb @ scratch-07 -->
```ruby
  stage def ship
    order = self.order
    buy_label(order_id:, to: order.customer.shipping_address, weight_grams: order.weight_grams, idempotency_key: order.reference)
    label = need(:label, order.reference)
    record_shipment(order_id:, label_id: label.id, tracking_number: label.tracking_number, shipped_at: time_shipped)
  end

  docket payload: -> { { order_id: } }, unique_by: :order_id, guaranteed: true
  stage enact def send_shipping_notice!(order_id:) = mailer.shipped(orders.find(order_id)).deliver_later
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
  docket given: { label_id: String, tracking_number: String, shipped_at: Time }
  enact def record_shipment!(order_id:, label_id:, tracking_number:, shipped_at:)
    orders.find(order_id).record_shipment(label_id:, tracking_number:, shipped_at:)
  end
```

The itinerary is the whole process.

```
>> Fulfillment.new(order_id: 1).itinerary
=> [:embark, :charge, :confirm, :send_to_printer, :await_print, :ship, :send_shipping_notice, :arrive]
```

```mermaid
flowchart LR
    embark([embark]) --> charge --> confirm --> send_to_printer --> await_print --> ship --> send_shipping_notice --> arrive([arrive]) --> finished(((finished)))
    await_print -- "not done: wait 30 s" --> await_print
    charge -. CardDeclined .-> failed(((failed)))
    send_to_printer -. Rejected .-> failed
    await_print -. "rejected, overdue" .-> failed
```

<!-- diagram: route-map : A horizontal route line with nine stops, left to right: embark (small hollow dot), charge, confirm, send_to_printer, await_print, ship, send_shipping_notice (six solid dots), arrive (small hollow dot), and a terminus bar "finished". A loop of track leaves await_print and returns to it, labelled "not done: wait 30 s"; a small clock sits on the await_print stop. Three dashed branch lines drop from the main line to a second terminus bar below it labelled "failed": one from charge labelled "card_declined", one from send_to_printer labelled "print_rejected", one from await_print labelled "print_rejected, print_overdue". Under charge, send_to_printer and ship, a small tag each: "charge_card", "submit_print_job", "buy_label", with the caption "transact, keyed by the order's reference". -->

## Buying the label once

`ship` is the third stage with the same shape.

| | `charge` | `send_to_printer` | `ship` |
|---|---|---|---|
| `transact`, with the order's reference as key | `charge_card` | `submit_print_job` | `buy_label` |
| receipt | `:charged` | `:submitted` | `:bought` |
| the provider's answer, read as a need | `charge_id` | `print_job_id` | `label` |
| what the stage does with it | files it with `record_payment` | keeps it in `@print_job_id` | files it with `record_shipment` |

`need(:label, order.reference)` answers a `ShippingCarrier::PurchasedLabel`,
which has the label's id and its tracking number. The stage uses it at once
and does not keep it, so it is a local variable and not a snapshot member.

A label costs money, and the stage can be interrupted in two places after the
carrier has sold one. The suite has both, and each ends with one label.

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-07 -->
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
    J1->>C: buy_label, key SP-000001
    C-->>J1: lbl_5ebe517e025e
    Note over J1: the process dies here
    J2->>R: find: stage ship, ledger has no buy_label
    J2->>C: buy_label, key SP-000001
    C-->>J2: lbl_5ebe517e025e, the first label
    J2->>C: find_label(SP-000001)
    C-->>J2: lbl_5ebe517e025e
    J2->>R: boundary: ledger has buy_label, record_shipment
```

`ShippingCarrier::RateLimited` is not declared, so a rate limit snags the run
on `ship` and the job is retried.

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-07 -->
```ruby
  context "when the carrier limits its rate" do
    it "snags on ship, is retried, and buys one label" do
      launch
      work_off_due_jobs
      travel PrintVendor.turnaround + 1.minute
      ShippingCarrier.simulate_rate_limit(calls: 1)

      perform_enqueued_jobs(at: Time.current)
      expect(stored_run).to be_snagged
      expect(stored_run).to be_at_ship

      perform_enqueued_jobs
      expect(stored_run).to be_succeeded
      expect(ShippingCarrier::Label.count).to eq(1)
    end
  end
```

## Three more docket options

### `given:`

`given:` names the type of a payload keyword.

```ruby
docket given: { label_id: String, tracking_number: String, shipped_at: Time }
```

A handover whose payload does not fit is refused before the action runs, on
the bench as in production:

```
Journeys::Journey::StageError:
  enact :record_shipment for Fulfillment: payload :shipped_at is String, which Time does not admit
```

The value of each key is anything that answers `===`: a class, a range, a
regular expression. A keyword the docket does not name is not checked;
`order_id` is one.

On the bench the action does not run, so nothing downstream would complain
about a time passed as text. The docket does.

### `guaranteed:`

`guaranteed: true` says that a run must not finish without this effect. A
run that reaches the end of its itinerary without having handed it over raises
`Journeys::Journey::UnfulfilledEnactment`. A later edit that makes the notice
conditional, or removes the stage and forgets the declaration, fails every
spec that walks the journey to its end.

### `payload:` and a stage that is one effect

`send_shipping_notice` does one thing. A stage whose whole body is one
handover can be declared as the effect itself:

```ruby
docket payload: -> { { order_id: } }, unique_by: :order_id, guaranteed: true
stage enact def send_shipping_notice!(order_id:) = mailer.shipped(orders.find(order_id)).deliver_later
```

`stage enact def` declares the effect `send_shipping_notice` and a stage of the
same name that hands it over. A stage takes no arguments, so `payload:`
supplies them: a lambda, run on the journey, that returns the keywords. The
declaration sits with the other stages, in its place in the itinerary.

The long form of the same stage is two declarations:

```ruby
stage def send_shipping_notice
  send_shipping_notice_mail(order_id:)
end

docket unique_by: :order_id, guaranteed: true
enact def send_shipping_notice_mail!(order_id:) = mailer.shipped(orders.find(order_id)).deliver_later
```

`confirm` hands over two effects, so it stays a `stage def`.

## The ledger of a finished run

Each handover is entered in the run's ledger, the `enacted` column. This is
the ledger of a run that was launched at 09:00 and shipped at 09:20:

```json
{
  "charge_card": { "1": ["2026-03-01T09:00:00Z", "charged"] },
  "record_payment": "2026-03-01T09:00:00Z",
  "record_printing": "2026-03-01T09:00:00Z",
  "send_confirmation": { "1": "2026-03-01T09:00:00Z" },
  "submit_print_job": { "1": ["2026-03-01T09:00:00Z", "submitted"] },
  "buy_label": { "1": ["2026-03-01T09:20:00Z", "bought"] },
  "record_shipment": "2026-03-01T09:20:00Z",
  "send_shipping_notice": { "1": "2026-03-01T09:20:00Z" }
}
```

An effect with `unique_by:` has an entry for each value of its key; `"1"` is
the order's id. A `transact` has its receipt beside the time. The ledger holds
names, keys, times and receipts, and no payloads. It outlives the run's
members: it is still in the row after the run has finished.

```
>> run = Fulfillment.for_order(order)
>> run.enacted?(:buy_label)
=> true
>> run.enacted?(:send_shipping_notice, order_id: 1)
=> true
>> run.enacted_at(:record_shipment)
=> "2026-03-01T09:20:00Z"
```

The ledger records that the journey handed something over, and when. It does
not record what the world did with it. An entry for `send_shipping_notice`
means the mail was given to the mail queue.

## The order holds facts

`record_shipment` files three facts on the order. The model has one such
method for each thing the process learns.

<!-- snippet: examples/smallpress-greenfield/app/models/order.rb @ scratch-07 -->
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

No method writes where the process stands. The run knows that. The last of the
five columns that chapter 0 set aside is `status`, and nothing reads it.

<!-- snippet: examples/smallpress-greenfield/db/migrate/20260401000001_drop_order_status.rb @ scratch-07 -->
```ruby
class DropOrderStatus < ActiveRecord::Migration[8.1]
  def change
    remove_index :orders, :status
    remove_column :orders, :status, :string, null: false, default: "pending"
  end
end
```

<!-- snippet: examples/smallpress-greenfield/db/schema.rb @ scratch-07 -->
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

Every column describes the order: who bought it, what was paid, which vendor
printed it, which label carries it, and when.

## Position and outcome

A status column would have one value for each state of the process, and every
step would write it. A run separates two things that such a column mixes. A
run has a position, which is a stage of the itinerary, and an outcome, which
is one of five.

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
    finished --> [*]
    failed --> [*]

    note right of failed
        error holds the reason:
        card_declined, print_rejected,
        print_overdue
    end note

    note left of in_flight
        position: embark, charge, confirm,
        send_to_printer, await_print,
        ship, send_shipping_notice, arrive
    end note
```

| What the customer would call it | What the run says |
|---|---|
| placed | in flight, not past `charge` |
| paid | past `charge`, not past `send_to_printer` |
| printing | past `send_to_printer`, not past `await_print`; usually waiting |
| printed | past `await_print`, not finished |
| shipped | finished |
| failed | failed, with a reason that says which step |
| held up | snagged, at any stage, with the error's class name |

The reason of a failed run also says whether the customer's money is held. A
run that failed as `card_declined` never charged, and its ledger has no
`charge_card`. A run that failed as `print_rejected` did.

This model is the same for every journey. Nothing in `Fulfillment` declares
it, and nothing in the app writes it.

## The status page

<!-- snippet: examples/smallpress-greenfield/app/controllers/orders_controller.rb @ scratch-07 -->
```ruby
  def show
    @order = Order.find(params[:id])
    @status_message = status_message(@order, Fulfillment.for_order(@order))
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
```

The page asks two kinds of question. `failed?` and `succeeded?` ask how the
run ended. `past?(:stage)` asks how far it has got. The tracking number is
read from the order, because it is a fact about the order.

Each sentence is tied to a stage by name. `past?(:send_to_printer)` is true
while the run waits on `await_print`, while it snags there, and at every
later stage. A stage name that the journey does not declare raises, so a
renamed stage breaks the page's spec and not the page.

## The specs

The travelog gains its last leg.

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-07 -->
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

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-07 -->
```ruby
  it "buys a label addressed to the customer, under the order's reference" do
    provide buy_label: :bought, label: purchased_label, time_shipped: shipped_at

    run = walk(:ship, expect: :send_shipping_notice)

    expect(run).to have_enacted(:buy_label).with(
      order_id: order.id, to: order.customer.shipping_address, weight_grams: 96, idempotency_key: order.reference
    )
  end

  it "files the label and its tracking number on the order" do
    provide buy_label: :bought, label: purchased_label, time_shipped: shipped_at

    run = walk(:ship, expect: :send_shipping_notice)

    expect(run).to have_enacted(:record_shipment)
      .with(order_id: order.id, label_id: "lbl_123", tracking_number: "1ZTRACK", shipped_at: shipped_at)
  end

  it "snags when the carrier limits its rate, and has bought nothing" do
    provide(:buy_label) { raise ShippingCarrier::RateLimited }

    run = walk(:ship, expect: be_snagged)

    expect(run).not_to have_enacted(:record_shipment)
  end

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

The time of shipping is a need. The spec provides it, and the assertion names
the value. No example freezes a clock to learn what `shipped_at` should be.

The provided label is a `PurchasedLabel`, the class the carrier returns. A
provision is the answer the default would give, in the same form.

A stage declared with `stage enact def` is walked like any other.

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-07 -->
```ruby
  passthrough :send_shipping_notice do
    accompany(:orders) { Order }
    accompany(:mailer) { OrderMailer }

    it "emails the shipping notice" do
      expect { walk(:send_shipping_notice) }.to have_enqueued_mail(OrderMailer, :shipped).with(order)
    end
  end
```

The model group drives the whole journey through the job.

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-07 -->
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

### Orders at a known place

A spec outside the journey's own often needs an order that is part-way through
its process. Two helpers make one by running the process that far.

<!-- snippet: examples/smallpress-greenfield/spec/support/factories.rb @ scratch-07 -->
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

An order made by `shipped_order` has a charge, a print job, a label and a
tracking number, because the process that ships an order made it. No helper
sets columns to imitate a shipped order.

<!-- snippet: examples/smallpress-greenfield/spec/requests/orders_spec.rb @ scratch-07 -->
```ruby
  describe "GET /orders/:id" do
    it "describes where the fulfillment stands" do
      order = order_at_the_printer
      get order_path(order)
      expect(response.body).to include("Your zines are being printed.")

      travel PrintVendor.turnaround + 1.minute
      work_off_due_jobs
      get order_path(order)
      expect(response.body).to include("Tracking number: #{order.reload.tracking_number}")
    end
  end
```

### From the form to the carrier

<!-- snippet: examples/smallpress-greenfield/spec/requests/fulfilling_an_order_spec.rb @ scratch-07 -->
```ruby
RSpec.describe "Fulfilling an order" do
  let(:customer) { create_customer }
  let(:zine) { create_zine }

  it "takes a placed order to the customer's door" do
    post orders_path, params: { order: { customer_id: customer.id, card_token: "tok_visa", quantities: { zine.id => 2 } } }
    order = Order.last

    work_off_due_jobs
    get order_path(order)
    expect(response.body).to include("Your zines are being printed.")

    travel PrintVendor.turnaround + 1.second
    work_off_due_jobs
    get order_path(order)

    label = ShippingCarrier::Label.sole
    expect(response.body).to include("Your order is on its way. Tracking number: #{label.tracking_number}")
  end
end
```

This is the one example that goes through every layer: the controller,
`PlaceOrder`, the job queue, the journey's table and the three simulated
providers. It has no stand-in. The journey group covers each stage's branches;
this example shows that the parts are joined.

## State of the app

- Journeys: `Fulfillment` carries the whole process. Stages `charge`,
  `confirm`, `send_to_printer`, `await_print`, `ship`,
  `send_shipping_notice`. Three `transact`s, each with an idempotency key;
  five `enact`s.
- Jobs: none of the app's own. The process runs on `Journeys::JourneyJob`.
- `orders`: ten columns of order data. `status` is dropped.
- A failed print is not refunded, and an order cannot be cancelled.
- Specs: 109 examples.
