# 0. The app as it stands

This chapter changes no code. It reads Smallpress, a Rails app built from
ActiveRecord models, service objects and jobs, and finds the process that the
app carries out but does not write down. It lists six problems that follow
from that, with the code that causes each one. The rest of the track removes
them by moving the process into a journey.

The starting tree is `examples/smallpress-services/`. The same tree is tagged
`refactor-00` in `examples/smallpress/`, where the refactoring takes place.
Each later chapter ends at a tag, `refactor-01` to `refactor-09`.

## What Smallpress does

Smallpress sells zines printed on demand. A customer picks zines and pays. The
shop charges the card, sends the job to a print vendor, waits for the vendor
to finish, buys a shipping label, and emails the customer a tracking number.
An order can be cancelled until it ships.

The payment gateway, the print vendor and the shipping carrier are simulated
in `lib/`. Each keeps its records in a database table, so the app runs with no
network access, and a spec can count the charges and labels that were really
made.

```
app/
  controllers/orders_controller.rb
  models/        customer.rb  line_item.rb  order.rb  zine.rb
  services/      place_order.rb  charge_card.rb  submit_print_job.rb
                 check_print_job.rb  buy_shipping_label.rb  cancel_order.rb
  jobs/          submit_print_job_job.rb  poll_print_job_job.rb  ship_order_job.rb
  mailers/       order_mailer.rb
lib/
  payment_gateway.rb  print_vendor.rb  shipping_carrier.rb  simulated_outage.rb
```

The suite has 75 examples.

## Following one order

The controller hands the form to `PlaceOrder`.

<!-- snippet: examples/smallpress-services/app/services/place_order.rb -->
```ruby
  def call
    order = build_order
    return order unless order.save

    ChargeCard.new(order).call
    SubmitPrintJobJob.perform_later(order.id) if order.status == "paid"
    order
  end
```

`ChargeCard` calls the gateway and writes the result to the order.

<!-- snippet: examples/smallpress-services/app/services/charge_card.rb -->
```ruby
  def call
    return if order.payment_charge_id

    charge_id = PaymentGateway.charge(amount_cents: order.total_cents, card_token: order.card_token)
    order.update!(status: "paid", payment_charge_id: charge_id, paid_at: Time.current)
  rescue PaymentGateway::Error => error
    order.update!(status: "failed", failure_reason: error.message)
  end
```

`SubmitPrintJobJob` runs `SubmitPrintJob`, which sends the job to the vendor,
emails a confirmation, and schedules the first poll.

<!-- snippet: examples/smallpress-services/app/services/submit_print_job.rb -->
```ruby
  def call
    return unless order.status == "paid"

    job_id = PrintVendor.submit(order_reference: order.reference, items: print_items)
    order.update!(
      status: "printing",
      print_vendor: vendor_name,
      print_job_id: job_id,
      print_requested_at: Time.current,
      print_poll_attempts: 0
    )
    OrderMailer.confirmation(order).deliver_later
    PollPrintJobJob.set(wait: PollPrintJobJob::INTERVAL).perform_later(order.id)
  end
```

`PollPrintJobJob` runs `CheckPrintJob`. It asks the vendor for the job's
status. It either schedules another poll, or moves the order on and enqueues
`ShipOrderJob`, or fails the order.

<!-- snippet: examples/smallpress-services/app/services/check_print_job.rb -->
```ruby
  def call
    return unless order.status == "printing"

    case PrintVendor.status(order.print_job_id)
    when :done then finish_printing
    when :rejected then fail_order("The print vendor rejected the job")
    else keep_waiting
    end
  end
  # ...
  def finish_printing
    order.update!(status: "printed")
    ShipOrderJob.perform_later(order.id)
  end

  def keep_waiting
    return fail_order("Printing took too long") if order.print_poll_attempts >= MAX_POLL_ATTEMPTS

    order.increment!(:print_poll_attempts)
    PollPrintJobJob.set(wait: PollPrintJobJob::INTERVAL).perform_later(order.id)
  end
```

`ShipOrderJob` runs `BuyShippingLabel`, which buys the label, marks the order
shipped, and emails the customer.

<!-- snippet: examples/smallpress-services/app/services/buy_shipping_label.rb -->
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

Every job inherits one retry rule.

<!-- snippet: examples/smallpress-services/app/jobs/application_job.rb -->
```ruby
class ApplicationJob < ActiveJob::Base
  retry_on StandardError, attempts: 5, wait: :polynomially_longer
end
```

The whole exchange, for an order that goes well:

```mermaid
sequenceDiagram
    actor Customer
    participant C as OrdersController
    participant PO as PlaceOrder
    participant CC as ChargeCard
    participant Q as job queue
    participant SP as SubmitPrintJob
    participant CP as CheckPrintJob
    participant BL as BuyShippingLabel
    participant O as orders row

    Customer->>C: POST /orders
    C->>PO: call
    PO->>O: insert, status pending
    PO->>CC: call
    CC->>O: status paid, payment_charge_id
    PO->>Q: SubmitPrintJobJob
    C-->>Customer: redirect to the status page

    Q->>SP: call
    SP->>O: status printing, print_job_id, print_poll_attempts 0
    SP->>Q: PollPrintJobJob in 30 s

    loop until the vendor is done
        Q->>CP: call
        CP->>O: print_poll_attempts + 1
        CP->>Q: PollPrintJobJob in 30 s
    end

    Q->>CP: call
    CP->>O: status printed
    CP->>Q: ShipOrderJob
    Q->>BL: call
    BL->>O: status shipped, label_id, tracking_number
```

<!-- diagram: soup : A field of loose bubbles in no particular arrangement, one per class: OrdersController, PlaceOrder, ChargeCard, SubmitPrintJobJob, SubmitPrintJob, PollPrintJobJob, CheckPrintJob, ShipOrderJob, BuyShippingLabel, CancelOrder, OrderMailer, Order, Customer, LineItem, Zine, PaymentGateway, PrintVendor, ShippingCarrier. A single bold line threads through them in the order the process really runs: OrdersController, PlaceOrder, ChargeCard, PaymentGateway, Order, SubmitPrintJobJob, SubmitPrintJob, PrintVendor, Order, OrderMailer, PollPrintJobJob, CheckPrintJob, PrintVendor, Order, (a loop back to PollPrintJobJob), ShipOrderJob, BuyShippingLabel, ShippingCarrier, Order, OrderMailer. The line passes through the Order bubble four times. CancelOrder sits off the line with a dotted arrow to Order. Number the line's segments 1 to 5 and caption them charge, print, wait, ship, notify. -->

## The six problems

### 1. The process is written nowhere

The process is charge, print, wait, ship, notify. No file lists those five
steps. Each service does its own step and then names the next one, by
enqueueing a job. To learn the order of the steps, a reader opens one
controller, six services and three jobs, and follows the `perform_later`
calls.

The order of the steps is also not something a spec can assert. Each spec
checks that one class enqueues the next job.

### 2. Inter-step state lives in `orders` columns

The `orders` table carries what an order is, and also what the process needs
to remember between steps.

<!-- snippet: examples/smallpress-services/db/schema.rb -->
```ruby
  create_table "orders", force: :cascade do |t|
    t.integer "customer_id", null: false
    t.string "status", default: "pending", null: false
    t.string "card_token", null: false
    t.integer "total_cents", default: 0, null: false
    t.string "payment_charge_id"
    t.string "print_job_id"
    t.string "print_vendor"
    t.datetime "print_requested_at"
    t.integer "print_poll_attempts", default: 0, null: false
    t.string "label_id"
    t.string "tracking_number"
    t.string "failure_reason"
    t.datetime "paid_at"
    t.datetime "shipped_at"
    t.datetime "cancelled_at"
```

`customer_id`, `card_token`, `total_cents` and `tracking_number` describe the
order. `print_job_id`, `print_poll_attempts` and `print_requested_at` exist so
that `CheckPrintJob` can find what `SubmitPrintJob` did. `status` and
`failure_reason` record where the process stands. Five of the fifteen columns
belong to the process.

### 3. `status` is one word for many facts

`status` answers several questions with one string: was the card charged, was
the job sent, did the vendor finish, was a label bought, did something fail,
did the customer cancel.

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

Six classes write the column. Six read it and branch: each service begins by
checking that the status is the one it expects, `PlaceOrder` reads it to
decide whether to print, the controller turns it into a sentence, and
`Order#cancellable?` tests it against a list.

`failed` does not say which step failed. An order that was declined and an
order whose print job was rejected after the card was charged have the same
status. Only the second one holds the customer's money.

The diagram is drawn from the code. The model declares only the list of
values:

<!-- snippet: examples/smallpress-services/app/models/order.rb -->
```ruby
  STATUSES = %w[pending paid printing printed shipped failed cancelled].freeze
  CANCELLABLE_STATUSES = %w[pending paid printing printed].freeze
```

### 4. Crash windows

`BuyShippingLabel` buys the label, then records it. The guard at the top
reads what the `update!` wrote.

```ruby
return if order.label_id                             # reads the record of the purchase

label = ShippingCarrier.buy_label(...)               # the purchase
order.update!(status: "shipped", label_id: label.id, ...)   # the record of the purchase
```

If the process stops between the purchase and the record, the order has no
`label_id`, and the job's retry buys a second label. This spec passes:

```ruby
it "buys a second label when the first purchase was not recorded" do
  order = create_order(status: "printed")
  order.define_singleton_method(:update!) { |*| raise ActiveRecord::ConnectionTimeoutError }

  expect { BuyShippingLabel.new(order).call }.to raise_error(ActiveRecord::ConnectionTimeoutError)
  BuyShippingLabel.new(Order.find(order.id)).call

  expect(ShippingCarrier::Label.count).to eq(2)
end
```

`ChargeCard` has the same shape, and the same spec written for it ends with
two succeeded charges on the customer's card.

```ruby
it "charges twice when the first charge was not recorded" do
  order = create_order
  order.define_singleton_method(:update!) { |*| raise ActiveRecord::ConnectionTimeoutError }

  expect { ChargeCard.new(order).call }.to raise_error(ActiveRecord::ConnectionTimeoutError)
  ChargeCard.new(Order.find(order.id)).call

  expect(PaymentGateway::Charge.succeeded.count).to eq(2)
end
```

The gateway, the print vendor and the carrier each accept an idempotency key,
which makes a repeated request answer with the first result. The app sends
none.

### 5. One retry rule for every error

`ApplicationJob` retries any `StandardError` five times. The rule does not
know which errors can go away.

A print vendor that rejects a job will reject it again. `PrintVendor::Rejected`
is raised when a zine's page count is not a multiple of four. The job is tried
five times, then discarded. The order stays `paid`: the card is charged, no
refund is made, and the status page says the zines are on their way to the
printer.

```ruby
it "retries a rejected print job, then leaves the order paid" do
  order = create_order(status: "paid", payment_charge_id: "ch_1", zine: create_zine(page_count: 10))
  SubmitPrintJobJob.perform_later(order.id)

  expect { 5.times { perform_enqueued_jobs } }.to raise_error(PrintVendor::Rejected)

  expect(order.reload.status).to eq("paid")
end
```

A gateway that times out may answer the next call. `ChargeCard` rescues
`PaymentGateway::Error`, the parent of both `CardDeclined` and `Timeout`, so a
timeout ends the order for good.

```ruby
it "fails an order for good when the gateway times out once" do
  order = PlaceOrder.new(customer: create_customer, card_token: "tok_flaky",
                         quantities: { create_zine.id.to_s => "1" }).call

  expect(order).to have_attributes(status: "failed", failure_reason: "The payment gateway did not respond")
end
```

The error that cannot go away is retried. The error that can is not.

### 6. The specs check calls, not results

Each service spec replaces the outside service with a stub and checks what the
service wrote. Each job spec replaces the service with a double and checks that
it was called.

<!-- snippet: examples/smallpress-services/spec/jobs/submit_print_job_job_spec.rb -->
```ruby
  let(:service) { instance_double(SubmitPrintJob, call: nil) }

  before { allow(SubmitPrintJob).to receive(:new).with(order).and_return(service) }

  it "runs SubmitPrintJob for the order" do
    SubmitPrintJobJob.perform_now(order.id)

    expect(service).to have_received(:call)
  end
```

No spec runs two steps in a row, so no spec notices when one step stops
leaving what the next step needs. Delete one line from `SubmitPrintJob#call`:

```diff
     order.update!(
       status: "printing",
       print_vendor: vendor_name,
-      print_job_id: job_id,
       print_requested_at: Time.current,
       print_poll_attempts: 0
     )
```

No order can now be printed, because `CheckPrintJob` asks the vendor about job
`nil`. The suite still reports 75 examples, 0 failures. `submit_print_job_spec.rb`
never looks at `print_job_id`, and `check_print_job_spec.rb` creates its order
with `print_job_id: "pj_123"` already set.

## What the refactoring does

The track introduces one class, `Fulfillment`, that states the process as a
list of stages, and moves the work of each service into it a step at a time.
The app works and its suite passes at every tag.

| Chapter | Change | Problems addressed |
|---|---|---|
| 1 | Name the process: `Fulfillment`, with two stages, driven by `PlaceOrder` | 1 |
| 2 | Outcomes: a declined card fails the run, a timeout leaves it retryable | 5 |
| 3 | Needs, companions, a `transact`, an `enact`; the specs move to the test bench | 6 |
| 4 | `Fulfillment` becomes durable and runs on the job queue | 4 |
| 5 | Printing and polling become stages | 1, 2, 5 |
| 6 | Shipping becomes a stage; `orders.status` is dropped | 2, 3, 4 |
| 7 | Printing is extracted as `PrintRun` | |
| 8 | Cancelling becomes a journey | 3 |
| 9 | The app's own journey module, and a charter | |

## State of the app

- Journeys: none.
- Service objects: `PlaceOrder`, `ChargeCard`, `SubmitPrintJob`,
  `CheckPrintJob`, `BuyShippingLabel`, `CancelOrder`.
- Jobs: `SubmitPrintJobJob`, `PollPrintJobJob`, `ShipOrderJob`.
- Specs: 75 examples.
