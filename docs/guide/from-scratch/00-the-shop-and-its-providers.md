# 0. The shop and its providers

This chapter adds no process code. It reads the tree the track starts from: a
Rails app with models, an order form, a status page, a mailer, and three
simulated outside services. It then states what the shop must do with an
order, which the app does not yet do. The rest of the track writes that
process.

The app is `examples/smallpress-greenfield/`. The tree of this chapter is
tagged `scratch-00`. Each later chapter ends at a tag, `scratch-01` to
`scratch-10`.

## What Smallpress does

Smallpress sells zines printed on demand. A customer picks zines and pays.
The shop then has five things to do:

1. charge the card;
2. send the job to a print vendor;
3. wait for the vendor to finish;
4. buy a shipping label;
5. email the customer a tracking number.

An order can be cancelled until it ships. A cancelled order is refunded.

At `scratch-00` the app saves an order and shows it. None of the five steps
exists.

```
app/
  controllers/   orders_controller.rb
  models/        customer.rb  line_item.rb  order.rb  zine.rb
  services/      place_order.rb
  mailers/       order_mailer.rb
  views/         orders/new  orders/show  order_mailer/*
lib/
  payment_gateway.rb  print_vendor.rb  shipping_carrier.rb  simulated_outage.rb
spec/
  lib/  mailers/  models/  requests/  services/  support/factories.rb
```

Commands run from the app's directory, through the repository's wrapper:

    ../../script/exec bin/rails db:prepare
    ../../script/exec bundle exec rspec

The suite has 35 examples.

## The models

A `Customer` has an address. A `Zine` has a title, a price and a page count.
An `Order` belongs to a customer and has `LineItem`s, each a zine and a
quantity.

```mermaid
classDiagram
    class Customer {
        name
        email
        shipping_address()
    }
    class Order {
        card_token
        total_cents
        reference()
        print_items()
        weight_grams()
    }
    class LineItem {
        quantity
        unit_price_cents
    }
    class Zine {
        title
        price_cents
        page_count
    }
    Customer "1" --> "*" Order
    Order "1" *-- "*" LineItem
    LineItem "*" --> "1" Zine
```

`Order` answers the questions the process will ask of it, and has one method
for each fact the process will file on it.

<!-- snippet: examples/smallpress-greenfield/app/models/order.rb @ scratch-00 -->
```ruby
  def reference
    format("SP-%06d", id)
  end

  def record_payment(charge_id)
    update!(payment_charge_id: charge_id, paid_at: Time.current)
  end

  def record_printing
    update!(print_vendor: thick_zine? ? "perfect-bound-press" : "staple-and-fold")
  end

  def record_shipment(label_id:, tracking_number:, shipped_at:)
    update!(label_id:, tracking_number:, shipped_at:)
  end

  def record_cancellation(cancelled_at)
    update!(cancelled_at:)
  end

  def print_items
    line_items.map { |item| { title: item.zine.title, page_count: item.zine.page_count, quantity: item.quantity } }
  end

  def weight_grams
    line_items.sum(&:weight_grams)
  end
```

`reference` is the name the shop gives an order when it talks to an outside
service: `SP-000012` for order 12.

<!-- snippet: examples/smallpress-greenfield/spec/models/order_spec.rb @ scratch-00 -->
```ruby
  it "records a shipment" do
    order = create_order
    shipped_at = Time.utc(2026, 3, 1, 9, 30)

    order.record_shipment(label_id: "lbl_123", tracking_number: "1ZTRACK", shipped_at: shipped_at)

    expect(order.reload).to have_attributes(label_id: "lbl_123", tracking_number: "1ZTRACK", shipped_at: shipped_at)
  end
```

### Five columns to watch

The `orders` table was laid out the way a Rails app usually lays one out.

<!-- snippet: examples/smallpress-greenfield/db/migrate/20260101000001_create_shop.rb @ scratch-00 -->
```ruby
    create_table :orders do |t|
      t.references :customer, null: false, foreign_key: true
      t.string :status, null: false, default: "pending"
      t.string :card_token, null: false
      t.integer :total_cents, null: false, default: 0
      t.string :payment_charge_id
      t.string :print_job_id
      t.string :print_vendor
      t.datetime :print_requested_at
      t.integer :print_poll_attempts, null: false, default: 0
      t.string :label_id
      t.string :tracking_number
      t.string :failure_reason
      t.datetime :paid_at
      t.datetime :shipped_at
      t.datetime :cancelled_at
      t.timestamps
    end
```

Ten of these columns describe an order: who bought it, what was paid, which
vendor printed it, which label carries it, and when. Five describe the
progress of a process: `status`, `print_job_id`, `print_requested_at`,
`print_poll_attempts` and `failure_reason`. This track writes none of the
five. A journey keeps its own progress, and chapters 6 and 7 drop the columns
when the journey holds what they were meant to hold.

## The three providers

The payment gateway, the print vendor and the shipping carrier are simulated
in `lib/`. Each keeps its records in a database table of its own, so the app
runs with no network access, and a spec can count the charges, print jobs and
labels that were really made. Each can be made to misbehave.

### The payment gateway

<!-- snippet: examples/smallpress-greenfield/lib/payment_gateway.rb @ scratch-00 -->
```ruby
    def charge(amount_cents:, card_token:, idempotency_key: nil)
      raise CardDeclined, "The card was declined" if card_token == DECLINED_TOKEN

      earlier = idempotency_key && find_charge(idempotency_key)
      return earlier if earlier

      attempt = Charge.new(reference: "ch_#{SecureRandom.hex(6)}", amount_cents: amount_cents, card_token: card_token)
      if timing_out?(card_token)
        attempt.update!(outcome: "timed_out")
        raise Timeout, "The payment gateway did not respond"
      end
      attempt.update!(outcome: "succeeded", idempotency_key: idempotency_key)
      attempt.reference
    end

    def find_charge(idempotency_key)
      Charge.succeeded.find_by(idempotency_key: idempotency_key)&.reference
    end

    def refund(charge_id)
      Charge.succeeded.find_by!(reference: charge_id).update!(refunded_at: Time.current)
    end
```

`charge` answers the id of the charge, a string such as `ch_81b0c2a94e17`.
Three card tokens matter.

| Card token | The gateway |
|---|---|
| `tok_visa`, or any other | charges the card |
| `tok_declined` | raises `PaymentGateway::CardDeclined`, every time |
| a token that starts with `tok_flaky` | raises `PaymentGateway::Timeout` for the first two charges, then charges |

The two errors are different in kind. A declined card will be declined again.
A timeout may not happen again.

An **idempotency key** is a name the caller gives a request. A request sent
again under a key the gateway has seen answers with the first result and takes
no more money. `find_charge` reads a charge back by its key.

<!-- snippet: examples/smallpress-greenfield/spec/lib/payment_gateway_spec.rb @ scratch-00 -->
```ruby
    it "answers a repeated idempotency key with the first charge" do
      first, second = Array.new(2) { PaymentGateway.charge(amount_cents: 1600, card_token: "tok_visa", idempotency_key: "SP-000001") }

      expect(second).to eq(first)
      expect(PaymentGateway.find_charge("SP-000001")).to eq(first)
      expect(PaymentGateway.find_charge("SP-000002")).to be_nil
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end
    # ...
    it "times out the first calls for a flaky token, then succeeds" do
      PaymentGateway::FLAKY_TIMEOUTS.times do
        expect { PaymentGateway.charge(amount_cents: 1600, card_token: "tok_flaky") }
          .to raise_error(PaymentGateway::Timeout)
      end

      expect(PaymentGateway.charge(amount_cents: 1600, card_token: "tok_flaky")).to start_with("ch_")
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end
```

### The print vendor

<!-- snippet: examples/smallpress-greenfield/lib/print_vendor.rb @ scratch-00 -->
```ruby
    def submit(order_reference:, items:, idempotency_key: nil)
      check_availability
      raise Rejected, "Page counts must be multiples of #{PAGES_PER_SHEET}" unless items.all? { |item| printable?(item) }

      earlier = idempotency_key && find_job(idempotency_key)
      return earlier if earlier

      Job.create!(
        reference: "pj_#{SecureRandom.hex(6)}", order_reference: order_reference, idempotency_key: idempotency_key
      ).reference
    end

    def find_job(idempotency_key)
      Job.find_by(idempotency_key: idempotency_key)&.reference
    end

    def status(job_id)
      check_availability
      job = Job.find_by!(reference: job_id)
      return :rejected if job.rejected?

      progress(Time.current - job.created_at)
    end
```

`submit` answers a job id and returns at once. Printing takes time: `status`
answers `:queued`, then `:printing`, then `:done` once the vendor's turnaround
has passed. The shop has to ask until the answer is `:done`.

| To see | Do this |
|---|---|
| A job the vendor will not take | order "Misprint", a seeded zine of 10 pages; a page count must be a multiple of 4, and `submit` raises `PrintVendor::Rejected` |
| A job rejected after the vendor took it | `PrintVendor.reject(job_id)`; `status` then answers `:rejected` |
| An outage | `PrintVendor.simulate_outage(calls: 3)`; the next three calls raise `PrintVendor::Unavailable` |
| A slow or fast printer | the turnaround is 20 minutes; in development `PRINT_TURNAROUND_SECONDS` sets it |

<!-- snippet: examples/smallpress-greenfield/spec/lib/print_vendor_spec.rb @ scratch-00 -->
```ruby
    it "moves from queued through printing to done over the turnaround time" do
      freeze_time
      expect(PrintVendor.status(job_id)).to eq(:queued)

      travel PrintVendor.turnaround / 2
      expect(PrintVendor.status(job_id)).to eq(:printing)

      travel PrintVendor.turnaround / 2
      expect(PrintVendor.status(job_id)).to eq(:done)
    end
```

### The shipping carrier

<!-- snippet: examples/smallpress-greenfield/lib/shipping_carrier.rb @ scratch-00 -->
```ruby
  PurchasedLabel = Data.define(:id, :tracking_number)
  # ...
    def buy_label(to:, weight_grams:, idempotency_key: nil)
      raise RateLimited, "Too many requests to the carrier" if SimulatedOutage.strikes?("shipping_carrier")

      earlier = idempotency_key && find_label(idempotency_key)
      return earlier if earlier

      purchased Label.create!(
        reference: "lbl_#{SecureRandom.hex(6)}",
        tracking_number: "1Z#{SecureRandom.hex(8).upcase}",
        recipient: to,
        weight_grams: weight_grams,
        idempotency_key: idempotency_key
      )
    end

    def find_label(idempotency_key)
      Label.find_by(idempotency_key: idempotency_key)&.then { |label| purchased(label) }
    end

    def void_label(id)
      Label.active.find_by!(reference: id).update!(voided_at: Time.current)
    end
```

Every label bought is paid for. A call with no key buys a new label each
time.

<!-- snippet: examples/smallpress-greenfield/spec/lib/shipping_carrier_spec.rb @ scratch-00 -->
```ruby
    it "buys a new label on every call" do
      2.times { ShippingCarrier.buy_label(to: "Robin Okafor\nPortland", weight_grams: 96) }

      expect(ShippingCarrier::Label.count).to eq(2)
    end
```

`ShippingCarrier.simulate_rate_limit(calls: 2)` makes the next two purchases
raise `ShippingCarrier::RateLimited`. `void_label` raises
`ActiveRecord::RecordNotFound` for a label that is already void.

### What the three have in common

| | Gateway | Print vendor | Carrier |
|---|---|---|---|
| The call that costs something | `charge` | `submit` | `buy_label` |
| It answers | a charge id | a job id | a label with a tracking number |
| Read back by key | `find_charge` | `find_job` | `find_label` |
| An error that is an answer | `CardDeclined` | `Rejected` | |
| An error that may pass | `Timeout` | `Unavailable` | `RateLimited` |
| Undone by | `refund` | | `void_label` |

The bottom half of the table is most of what makes the order process hard.
Chapter 2 separates the two kinds of error. Chapter 4 uses the keys.

## The mailer

`OrderMailer` has three messages: `confirmation`, `shipped` and `cancelled`.
Each takes an order.

<!-- snippet: examples/smallpress-greenfield/app/mailers/order_mailer.rb @ scratch-00 -->
```ruby
  def shipped(order)
    @order = order
    mail to: order.customer.email, subject: "Your order #{order.reference} is on its way"
  end
```

## The form and the status page

`OrdersController#create` hands the form to `PlaceOrder`, a plain object that
builds an order with its line items and saves it.

<!-- snippet: examples/smallpress-greenfield/app/services/place_order.rb @ scratch-00 -->
```ruby
  def call
    order = build_order
    return order unless order.save

    order
  end
```

<!-- snippet: examples/smallpress-greenfield/app/controllers/orders_controller.rb @ scratch-00 -->
```ruby
    if @order.persisted?
      redirect_to @order
    else
      load_form_options
      render :new, status: :unprocessable_content
    end
  end

  def show
    @order = Order.find(params[:id])
    @status_message = "We have your order."
  end
```

The status page shows one sentence and the order's lines. The sentence is the
part of the page this track rewrites, as the app learns more about where an
order stands.

<!-- snippet: examples/smallpress-greenfield/spec/requests/orders_spec.rb @ scratch-00 -->
```ruby
    it "places the order and shows its status page" do
      post orders_path, params: order_params

      order = Order.last
      expect(response).to redirect_to(order_path(order))
      follow_redirect!
      expect(response.body).to include("We have your order.")
    end
```

## What the shop must do

The exchange for one order that goes well:

```mermaid
sequenceDiagram
    actor Customer
    participant S as Smallpress
    participant G as PaymentGateway
    participant V as PrintVendor
    participant C as ShippingCarrier
    participant M as OrderMailer

    Customer->>S: POST /orders
    S->>G: charge
    G-->>S: ch_81b
    S->>M: confirmation
    S->>V: submit
    V-->>S: pj_7c1
    loop every 30 seconds, until done
        S->>V: status(pj_7c1)
        V-->>S: queued, printing, done
    end
    S->>C: buy_label
    C-->>S: lbl_41, 1Z55AF
    S->>M: shipped
    M-->>Customer: tracking number 1Z55AF
```

It is a process: several steps, in an order, over twenty minutes or more, each
of which changes something outside the app. What can happen at each step:

```mermaid
flowchart LR
    order([order placed]) --> charge
    charge --> print
    print --> wait[wait for the vendor]
    wait --> ship
    ship --> notify
    notify --> done(((shipped)))

    charge -. card declined .-> failed(((failed)))
    charge -. "gateway timeout: try again" .-> charge
    print -. "job rejected" .-> refund
    print -. "vendor unavailable: try again" .-> print
    wait -. "rejected, or overdue" .-> refund
    wait -. "not done: ask again in 30 s" .-> wait
    ship -. "carrier rate limited: try again" .-> ship
    refund --> failed
    order -. "customer cancels, any time before shipped" .-> refund
```

<!-- diagram: route-map : A horizontal route line with seven stops, left to right: "order placed" (small hollow dot), charge, print, wait, ship, notify (five solid dots), and a terminus bar "shipped". Under charge, a spur to a box "PaymentGateway"; under print and wait, spurs joining at a box "PrintVendor"; under ship, a spur to a box "ShippingCarrier"; under notify, a spur to a box "OrderMailer". A camp symbol (a tent) beside the wait stop, labelled "20 minutes or more". Three dead-end sidings drop from the line to buffer stops: from charge labelled "card declined", from print labelled "job rejected", from wait labelled "rejected, overdue". The whole line is drawn dashed, with the caption "the process Smallpress has to carry out; at scratch-00 none of it is written". -->

Four questions follow from the picture, and the app must be able to answer
each one at any moment.

- Where does this order stand?
- If a step raises, is the order finished with, or should the step be tried
  again?
- If the server stops between two steps, or in the middle of one, what
  happens when it starts again? Is the card charged twice?
- What holds the print job's id for the twenty minutes between submitting the
  job and buying the label?

The `journeys` gem gives a process a class of its own. The class lists the
steps, and each run of it knows where it stands, how it ended, what it has
done to the world, and what it is waiting for.

## What the track builds

| Chapter | Adds | Tag |
|---|---|---|
| 1 | `Fulfillment`, a journey with two stages; driving a run; asking where it is | `scratch-01` |
| 2 | Outcomes: a declined card fails the run, a timeout leaves it retryable | `scratch-02` |
| 3 | Needs and companions; the first spec on the test bench | `scratch-03` |
| 4 | Enactments and transacts; charging a card once | `scratch-04` |
| 5 | Durable runs: a table, a job, the status page | `scratch-05` |
| 6 | Waiting for the printer; snapshot members | `scratch-06` |
| 7 | Shipping; the remaining options of an enactment | `scratch-07` |
| 8 | Excursions: `PrintRun` as a child journey | `scratch-08` |
| 9 | A second journey, `Cancellation`; ending a run from outside | `scratch-09` |
| 10 | The app's own module; a charter | `scratch-10` |

## State of the app

- Journeys: none.
- Models: `Customer`, `Zine`, `Order`, `LineItem`. Plain objects:
  `PlaceOrder`.
- Providers, simulated: `PaymentGateway`, `PrintVendor`, `ShippingCarrier`.
- An order is saved and shown. Nothing charges, prints or ships it.
- Specs: 35 examples.
