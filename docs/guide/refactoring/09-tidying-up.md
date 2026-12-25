# 9. Tidying up

This chapter changes no behaviour of the process. It gives Smallpress a module
of its own that every journey includes, fixes the order in which a journey's
declarations are written, holds each journey to its declarations with a
charter, makes three stages say so when a provider does not yet show what it
was paid for, and deletes what is dead. It ends with the app as it stands,
set beside chapter 0.

## The app's own module

At `refactor-08` each journey includes the framework, and the three of them
repeat some declarations.

<!-- snippet: examples/smallpress/app/journeys/cancellation.rb @ refactor-08 -->
```ruby
class Cancellation
  include Journeys::Journey::Durable

  field :order_id, required: true

  def self.for_order(order)
    record = Record.find_by(order_id: order.id)
    record && find(record.id)
  end
  # ...
  need(:order) { orders.find(order_id) }
  # ...
  need(:now) { Time.current }
  # ...
  companion(:orders) { Order }
```

`Fulfillment` has the same lines. `PrintRun` has the last two.

An application writes one module of its own, and its journeys include that
module and not the framework.

<!-- snippet: examples/smallpress/app/journeys/smallpress/journeying.rb @ refactor-09 -->
```ruby
module Smallpress::Journeying
  extend ActiveSupport::Concern

  included do
    include Journeys::Journey

    need(:now) { Time.current }
    companion(:orders, queries: %i[find]) { Order }

    charter
  end
end
```

The `included` block runs in the class that includes the module. It includes
the framework there, then declares what every journey of the app shares. The
framework has to go into the class: `Journeys::Journey` extends whatever
includes it with `stage`, `need` and the rest, and a module that included it
in its own body would receive those macros itself.

The framework ships no standard needs and no standard companions. `:now` is
Smallpress's own, and this is the one place that says what the app means by
it.

The two durable journeys are both about one order. A second module composes
the first.

<!-- snippet: examples/smallpress/app/journeys/smallpress/order_journey.rb @ refactor-09 -->
```ruby
module Smallpress::OrderJourney
  extend ActiveSupport::Concern

  included do
    include Journeys::Journey::Durable
    include Smallpress::Journeying

    field :order_id, required: true

    need(:order) { orders.find(order_id) }
  end

  class_methods do
    def for_order(order)
      record = self::Record.find_by(order_id: order.id)
      record && find(record.id)
    end
  end
end
```

Each journey now includes one thing.

<!-- snippet: examples/smallpress/app/journeys/cancellation.rb @ refactor-09 -->
```ruby
class Cancellation
  include Smallpress::OrderJourney

  def self.start(order_id:)
```

<!-- snippet: examples/smallpress/app/journeys/print_run.rb @ refactor-09 -->
```ruby
class PrintRun
  include Smallpress::Journeying
```

What goes in the module is what is the same for every journey and would be
wrong if two journeys disagreed. The gateway and the carrier are companions of
two journeys and stay in both, because each journey uses a different part of
them, as the charter below makes each one say.

```mermaid
classDiagram
    class Journeys_Journey["Journeys::Journey"]
    class Journeys_Durable["Journeys::Journey::Durable"]
    class Journeying["Smallpress::Journeying"] {
        need now
        companion orders
        charter
    }
    class OrderJourney["Smallpress::OrderJourney"] {
        field order_id
        need order
        for_order(order)
    }
    class Fulfillment
    class Cancellation
    class PrintRun

    Journeying ..> Journeys_Journey : includes into the class
    OrderJourney ..> Journeys_Durable : includes into the class
    OrderJourney ..> Journeying : includes into the class
    Fulfillment ..|> OrderJourney
    Cancellation ..|> OrderJourney
    PrintRun ..|> Journeying
    Fulfillment *-- PrintRun : snapshot print_run
    Fulfillment ..> Cancellation : start_cancellation
    Cancellation ..> Fulfillment : end_fulfillment
```

## The order of declarations

A journey class is read from the top. The three journeys keep one order, so
that a reader finds the same thing in the same place in each.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ refactor-09 -->
```ruby
class Fulfillment
  include Smallpress::OrderJourney

  snapshot print_run: PrintRun

  fail_on PaymentGateway::CardDeclined, reason: :card_declined

  def cancellable? = !over?

  def cancel
    abandon!(:cancelled) unless over?
  end

  private

  stage def charge
    order = self.order
    charge_card(order_id:, amount_cents: order.total_cents, card_token: order.card_token, idempotency_key: order.reference)
    charge_id = need(:charge_id, order.reference) or error!(:charge_not_found)
    record_payment(order_id:, charge_id:)
  end

  stage def confirm
    record_printing(order_id:)
    send_confirmation(order_id:)
  end

  stage def print
    excurse(@print_run ||= PrintRun.new(order_id:))
  rescue Journeys::Journey::ChildFailed => failure
    start_cancellation(order_id:)
    fail!(failure.reason)
  end

  stage def ship
    order = self.order
    buy_label(order_id:, to: order.customer.shipping_address, weight_grams: order.weight_grams, idempotency_key: order.reference)
    label = need(:label, order.reference) or error!(:label_not_found)
    record_shipment(order_id:, label_id: label.id, tracking_number: label.tracking_number, shipped_at: time_shipped)
  end

  docket payload: -> { { order_id: } }, unique_by: :order_id, guaranteed: true
  stage enact def send_shipping_notice!(order_id:) = mailer.shipped(orders.find(order_id)).deliver_later

  need(:charge_id) { |idempotency_key| gateway.find_charge(idempotency_key) }
  need(:label) { |idempotency_key| carrier.find_label(idempotency_key) }

  need(:time_shipped, default_of: :now)

  companion(:gateway, queries: %i[find_charge], transactions: %i[charge]) { PaymentGateway }
  companion(:carrier, queries: %i[find_label], transactions: %i[buy_label]) { ShippingCarrier }
  companion(:mailer, commands: %i[confirmation shipped]) { OrderMailer }
  companion(:cancellations, commands: %i[start]) { Cancellation }

  docket unique_by: :order_id, to: Symbol
  transact def charge_card!(order_id:, amount_cents:, card_token:, idempotency_key:)
    gateway.charge(amount_cents:, card_token:, idempotency_key:).then { :charged }
  end

  docket unique_by: :order_id, to: Symbol
  transact def buy_label!(order_id:, to:, weight_grams:, idempotency_key:)
    carrier.buy_label(to:, weight_grams:, idempotency_key:).then { :bought }
  end

  enact def record_payment!(order_id:, charge_id:) = orders.find(order_id).record_payment(charge_id)
  enact def record_printing!(order_id:) = orders.find(order_id).record_printing

  docket given: { label_id: String, tracking_number: String, shipped_at: Time }
  enact def record_shipment!(order_id:, label_id:, tracking_number:, shipped_at:)
    orders.find(order_id).record_shipment(label_id:, tracking_number:, shipped_at:)
  end

  docket unique_by: :order_id
  enact def start_cancellation!(order_id:) = cancellations.start(order_id:)

  docket unique_by: :order_id
  enact def send_confirmation!(order_id:) = mailer.confirmation(orders.find(order_id)).deliver_later
end
```

| Order | What | Why there |
|---|---|---|
| 1 | the include | what kind of journey this is |
| 2 | `field`, `snapshot` | what a run is given and what it keeps |
| 3 | `fail_on` | which errors are answers |
| 4 | public methods | what the rest of the app may ask of a run |
| 5 | `private`, then the stages, in itinerary order | the process |
| 6 | needs | what the stages read |
| 7 | companions | who answers the needs and takes the effects |
| 8 | `transact` and `enact` actions | what the stages change |

Only the stages depend on their order. The rest is convention. The stages come
before the declarations they use because the process is what a reader came
for; a stage body calls `charge_card` and `need(:charge_id, ...)` by name, and
Ruby looks the names up when the stage runs.

## A charter

A declaration by itself is advisory. `need(:label) { ... }` at the class level
says that `Fulfillment` reads a label; it does not say that the label and the
others listed are all that `Fulfillment` reads. A stage may still write
`need(:packing_slip) { ... }` inline, and a need block may call any method of
a companion.

`charter` says that the declarations are complete. A chartered journey refuses
what it did not declare. `Smallpress::Journeying` calls it, so every journey
of the app is chartered. A bare `charter` covers three things; `charter
:enactments`, `charter :needs` or `charter :companions` takes them one at a
time.

**Needs.** An inline need that no class-level `need` declares is refused when
it is asked, in every kind of spec and in production.

```
Journeys::Journey::UndeclaredNeed:
  Fulfillment resolved need :packing_slip, which its charter does not declare
```

**Enactments.** The same for an effect handed over under a name that no
`enact` or `transact` declares: `Journeys::Journey::UndeclaredEnactment`.

**Companions.** A chartered journey must say what it uses of each companion.
The companion lists the methods the journey calls on it, by kind.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ refactor-09 -->
```ruby
  companion(:gateway, queries: %i[find_charge], transactions: %i[charge]) { PaymentGateway }
  companion(:carrier, queries: %i[find_label], transactions: %i[buy_label]) { ShippingCarrier }
  companion(:mailer, commands: %i[confirmation shipped]) { OrderMailer }
  companion(:cancellations, commands: %i[start]) { Cancellation }
```

| List | A method that | Is called from |
|---|---|---|
| `queries:` | reads | a need's block |
| `commands:` | changes something and answers nothing the journey uses | an `enact` action |
| `transactions:` | changes something and answers | a `transact` action |

The lists declare no needs and no enactments. Each method still has its `need`,
`enact` or `transact`. A companion with no list is open: any method may be
called on it. Under a charter an open companion is refused when the class is
loaded.

```
ArgumentError:
  Fulfillment charters its companions, so companion :mailer must declare queries:/commands:/transactions: (ADR-0044)
```

The lists are checked on the bench, in the examples where the real companion
is in place. A need block in `Fulfillment` that called
`carrier.simulate_rate_limit` fails the `passthrough :label` examples:

```
Journeys::Journey::UndeclaredCompanionUse:
  companion :carrier: :simulate_rate_limit is in none of its queries:/commands:/transactions: lists; file it under the kind of thing it does, or give the companion a named method that does the one thing wanted (ADR-0044)
```

Read across the three journeys, the lists say who does what to each provider.

| Companion | `Fulfillment` | `PrintRun` | `Cancellation` |
|---|---|---|---|
| `gateway` | `find_charge`, `charge` | | `find_charge`, `refund` |
| `carrier` | `find_label`, `buy_label` | | `find_label`, `void_label` |
| `print_vendor` | | `find_job`, `status`, `submit` | |
| `mailer` | `confirmation`, `shipped` | | `cancelled` |
| `orders` | `find` | `find` | `find` |
| `cancellations` | `start` | | |
| `fulfillments` | | | `for_order` |

Only `Cancellation` can refund. That was true before; now the class says so
and a spec fails if it stops being true.

### An optional companion

Every companion of Smallpress has a block, so each is always present. A
companion declared without a block is answered by whoever sets the run up, and
a run that reads it with nobody answering raises `UnmetCompanion`.
`optional: true` allows it to be absent, and adds a predicate.

```ruby
companion(:gift_wrapper, optional: true, commands: %i[wrap])

stage def pack
  wrap_parcel(order_id:) if gift_wrapper?
end
```

Smallpress has no collaborator that may be missing, so it declares none.

## A provider that does not show what it was paid for

`charge` pays the gateway and then reads the charge back by the order's
reference. At `refactor-08` it filed whatever came back.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ refactor-08 -->
```ruby
    record_payment(order_id:, charge_id: need(:charge_id, order.reference))
```

If the gateway answered the charge and then, a moment later, showed no charge
under that key, the stage filed `nil` as the charge id and went on. `ship`
would raise `NoMethodError` on a missing label, which snags, with a message
about `nil`.

A stage that finds the world not ready says so with `error!`.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ refactor-09 -->
```ruby
    charge_id = need(:charge_id, order.reference) or error!(:charge_not_found)
    record_payment(order_id:, charge_id:)
```

`error!(value)` snags the run. The stage stops there, the run stays on the
stage with the value in `error`, and it can be driven again. A raised
`StandardError` does the same thing; `error!` is for the case with no
exception to raise. Chapter 2's two verbs are now three, and they differ in
what they claim.

| Verb | Claims | The run |
|---|---|---|
| `error!(value)`, or a raised error | this did not work now | snagged, on the stage, retryable |
| `fail!(reason)`, or `fail_on` | this will not work | failed, over |
| `abandon!(reason)` | this was called off | failed, over, ended from outside or in |

`ship` and `PrintRun#submit` have the same line for the label and the print
job. On the retry the `transact` is not handed over again, because its receipt
is in the ledger, and the read is asked again.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ refactor-09 -->
```ruby
    it "snags, and files nothing, while the gateway does not show the charge" do
      PaymentGateway::Charge.delete_all
      provide charge_card: :charged

      run = walk(:charge, expect: be_snagged)

      expect(run.error).to eq(:charge_not_found)
      expect(run).not_to have_enacted(:record_payment)
    end
```

The example is in the `passthrough :charge_id` group, for the reason chapter 8
gave: a provision cannot answer nil.

## What is deleted, and what stays

At `refactor-08` `Order` carries two lists that nothing reads.

<!-- snippet: examples/smallpress/app/models/order.rb @ refactor-08 -->
```ruby
class Order < ApplicationRecord
  STATUSES = %w[pending paid printing printed shipped cancelled].freeze
  SADDLE_STITCH_PAGE_LIMIT = 48
  CANCELLABLE_STATUSES = %w[paid printing printed].freeze
```

<!-- snippet: examples/smallpress/app/models/order.rb @ refactor-09 -->
```ruby
class Order < ApplicationRecord
  SADDLE_STITCH_PAGE_LIMIT = 48
```

`PlaceOrder` stays, and stays a service object.

<!-- snippet: examples/smallpress/app/services/place_order.rb @ refactor-09 -->
```ruby
  def call
    order = build_order
    return order unless order.save

    Fulfillment.new(order_id: order.id).launch
    order
  end
```

It builds one record from a form and saves it in one transaction. It calls no
outside service, waits for nothing, and has no step that can succeed while a
later one fails. It has nothing to resume and so nothing a journey would give
it. Its last act is to launch the journey that does have those things.

That is the test this track has applied throughout. A process with more than
one effect on the world outside the database, or with a wait in it, is a
journey. A computation, a query, or one write is a plain object.

`ApplicationJob` stays as Rails generated it, with no subclasses. The only job
that runs the process is the framework's `Journeys::JourneyJob`.

## Before and after

```mermaid
flowchart LR
    subgraph web [web request]
        C[OrdersController] --> P[PlaceOrder]
        C -- cancel --> CS["Cancellation.start"]
    end
    P -- launch --> F
    subgraph jobs [Journeys::JourneyJob]
        F["Fulfillment<br/>charge, confirm, print, ship, send_shipping_notice"]
        PR["PrintRun<br/>submit, await_print"]
        X["Cancellation<br/>end_fulfillment, refund, void, close"]
        F -- excurse --> PR
        F -- "a failed print: start_cancellation" --> X
        X -- "abandon!" --> F
    end
    CS -- launch --> X
    F --> G[(PaymentGateway)]
    F --> S[(ShippingCarrier)]
    PR --> V[(PrintVendor)]
    X --> G
    X --> S
    F --> O[(orders)]
    X --> O
```

<!-- diagram: soup : The same field as chapter 0's soup, drawn beside it for comparison, now with far fewer bubbles: OrdersController, PlaceOrder, Fulfillment, PrintRun, Cancellation, OrderMailer, Order, Customer, LineItem, Zine, PaymentGateway, PrintVendor, ShippingCarrier. The bubbles ChargeCard, SubmitPrintJobJob, SubmitPrintJob, PollPrintJobJob, CheckPrintJob, ShipOrderJob, BuyShippingLabel and CancelOrder are shown as faint dotted outlines where they stood, each struck through. The bold line does not thread between bubbles: it runs OrdersController, PlaceOrder, then enters the Fulfillment bubble and continues inside it as a straight route line with five stops labelled charge, confirm, print, ship, send_shipping_notice. From the print stop a short branch loops into the PrintRun bubble (stops submit, await_print) and back. Thin spokes leave the stops to the providers: charge to PaymentGateway, the PrintRun stops to PrintVendor, ship to ShippingCarrier, confirm and send_shipping_notice to OrderMailer. The line passes through the Order bubble zero times; three thin spokes labelled record_payment, record_printing, record_shipment reach Order from the charge, confirm and ship stops. The Cancellation bubble sits below with its own short route line inside (end_fulfillment, refund, void, close), a red arrow from its first stop to the Fulfillment bubble labelled abandon!, and spokes to PaymentGateway, ShippingCarrier and OrderMailer. Caption: "the process is inside three classes; nothing else knows its order". -->

<!-- diagram: route-map : The finished network. Main line "Fulfillment", left to right: embark (hollow dot), charge, confirm, print, ship, send_shipping_notice (solid dots), arrive (hollow dot), terminus bar "finished". Branch line "PrintRun" in a second colour leaving and rejoining the main line at print, with stops submit and await_print and a small loop at await_print labelled "wait 30 s". Buffer stops: beside charge "failed: card_declined"; beside print "failed: print_rejected / print_overdue". A second, separate line "Cancellation" in a third colour drawn below, left to right: embark (hollow dot), end_fulfillment, refund, void, close (solid dots), arrive (hollow dot), terminus bar "finished". Two connections between the lines: a dashed arrow from the main line's print buffer stop down to Cancellation's embark, labelled "start_cancellation"; and a red signal arrow from Cancellation's end_fulfillment stop up to a red stop-signal drawn across the main line, labelled "abandon!(:cancelled): wherever the run stands". Station symbols for the providers along the bottom edge, with thin spokes: PaymentGateway (from charge and from refund), PrintVendor (from submit and await_print), ShippingCarrier (from ship and from void), OrderMailer (from confirm, send_shipping_notice and close). -->

### The six problems

**1. The process is written nowhere.** It is written in `Fulfillment`: five
`stage def`s, in order, above. A spec asserts the order: `walk(:charge,
expect: :confirm)`, and the generated example that retraces the whole
itinerary. No class names the next class.

**2. Inter-step state lives in `orders` columns.** `orders` had fifteen
columns besides its id and timestamps, five of them the process's. It has ten,
and each describes the order.

<!-- snippet: examples/smallpress/db/schema.rb @ refactor-09 -->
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

What a run must remember between steps is in its own row: the stage, the log,
the ledger and the wait in `fulfillments` and `cancellations`, and the print
job's id and request time inside `fulfillments.print_run`. A run that ends
clears what it kept.

**3. `status` is one word for many facts.** The column is gone. Each fact has
its own question: `past?(:charge)`, `waiting?`, `succeeded?`, `failed?` with
`error`, and whether a `Cancellation` exists and has finished. A declined card
and a rejected print are different reasons, and the second one starts a
refund.

**4. Crash windows.** Each provider call carries the order's reference as an
idempotency key and is a `transact` with a receipt. The answer is read back
through a need. Three examples kill the process after the provider answered
and before anything was written, and count one charge, one label, one print
job. `Cancellation` adds a fourth for a voided label.

**5. One retry rule for every error.** Errors that are answers are declared:
`fail_on PaymentGateway::CardDeclined`, `fail_on PrintVendor::Rejected`. They
end the run at once, with a reason. Everything else snags, and the one retry
rule, on `JourneyJob`, retries only snags. Waiting for the printer is not a
retry and has its own interval and its own limit.

**6. The specs check calls, not results.** The suite at `refactor-00` had 29
lines that built a double or stubbed a method. It has none. Chapter 0 deleted
the line that kept the print job's id, and 75 examples passed. The same
deletion now, of the line in `PrintRun#submit`, fails 56 examples.

### The specs

| Specs | Examples | What they check |
|---|---|---|
| `spec/journeys`, `type: :journey` | 92 | each stage's decisions on the bench; each action against the real collaborator, in `passthrough` groups |
| `spec/journeys`, `type: :model` | 22 | runs through the table and the job queue: waits, retries, reloads, two journeys together |
| `spec/requests` | 12 | the pages, and one order from the form to the door |
| `spec/lib` | 18 | the simulated providers |
| `spec/models`, `spec/mailers`, `spec/services` | 16 | `Order`, `Customer`, `OrderMailer`, `PlaceOrder` |

There are 160 examples; chapter 0 had 75. No spec for a job remains, because
the app has no job of its own. No spec asserts that one class enqueues
another.

## State of the app

- Journeys: `Fulfillment` and `Cancellation`, which include
  `Smallpress::OrderJourney`; `PrintRun`, which includes
  `Smallpress::Journeying` and is held by `Fulfillment`. All three are
  chartered.
- Service objects: `PlaceOrder`. It builds an order and launches its
  fulfillment.
- Jobs: none of the app's own.
- `orders` holds order data. `fulfillments` and `cancellations` hold the runs.
- Specs: 160 examples.
