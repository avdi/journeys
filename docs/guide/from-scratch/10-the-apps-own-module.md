# 10. The app's own module

This chapter finishes the app. The three journeys repeat some declarations;
those move into a module that belongs to Smallpress, and each journey includes
that module in place of the framework. The module calls `charter`, which makes
every declaration binding: a journey may read, hand over and call only what it
declares, and each companion lists the methods the journey uses. A stage that
finds a provider not ready says so with `error!`. The chapter ends with the
finished app.

## What the journeys repeat

At `scratch-09` each journey includes the framework, and the three of them
repeat some declarations.

<!-- snippet: examples/smallpress-greenfield/app/journeys/cancellation.rb @ scratch-09 -->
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

## The module

An application writes one module of its own, and its journeys include that
module and not the framework.

<!-- snippet: examples/smallpress-greenfield/app/journeys/smallpress/journeying.rb @ scratch-10 -->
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

The file is `app/journeys/smallpress/journeying.rb`. Rails makes the
`Smallpress` namespace from the directory.

The two durable journeys are both about one order. A second module composes
the first.

<!-- snippet: examples/smallpress-greenfield/app/journeys/smallpress/order_journey.rb @ scratch-10 -->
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

Each journey includes one thing.

<!-- snippet: examples/smallpress-greenfield/app/journeys/cancellation.rb @ scratch-10 -->
```ruby
class Cancellation
  include Smallpress::OrderJourney

  def self.start(order_id:)
```

<!-- snippet: examples/smallpress-greenfield/app/journeys/print_run.rb @ scratch-10 -->
```ruby
class PrintRun
  include Smallpress::Journeying
```

What goes in the module is what is the same for every journey and would be
wrong if two journeys disagreed. The gateway and the carrier are companions of
two journeys and stay in both, because each journey uses a different part of
them, as the charter below makes each one say.

A new app does well to write this module with its first journey. This track
wrote it last because, until there were three journeys, there was nothing to
put in it.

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
that a reader finds the same thing in the same place in each. This is the
whole of `Fulfillment`.

<!-- snippet: examples/smallpress-greenfield/app/journeys/fulfillment.rb @ scratch-10 -->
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

<!-- snippet: examples/smallpress-greenfield/app/journeys/fulfillment.rb @ scratch-10 -->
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

Only `Cancellation` can refund. The class says so, and a spec fails if it
stops being true.

The other two journeys list their companions the same way.

<!-- snippet: examples/smallpress-greenfield/app/journeys/cancellation.rb @ scratch-10 -->
```ruby
  companion(:fulfillments, queries: %i[for_order]) { Fulfillment }
  companion(:gateway, queries: %i[find_charge], transactions: %i[refund]) { PaymentGateway }
  companion(:carrier, queries: %i[find_label], transactions: %i[void_label]) { ShippingCarrier }
  companion(:mailer, commands: %i[cancelled]) { OrderMailer }
```

<!-- snippet: examples/smallpress-greenfield/app/journeys/print_run.rb @ scratch-10 -->
```ruby
  companion(:print_vendor, queries: %i[find_job status], transactions: %i[submit]) { PrintVendor }
```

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
reference. At `scratch-09` it files whatever comes back.

<!-- snippet: examples/smallpress-greenfield/app/journeys/fulfillment.rb @ scratch-09 -->
```ruby
    record_payment(order_id:, charge_id: need(:charge_id, order.reference))
```

If the gateway answered the charge and then, a moment later, showed no charge
under that key, the stage would file `nil` as the charge id and go on. `ship`
would raise `NoMethodError` on a missing label, which snags, with a message
about `nil`.

A stage that finds the world not ready says so with `error!`.

<!-- snippet: examples/smallpress-greenfield/app/journeys/fulfillment.rb @ scratch-10 -->
```ruby
    charge_id = need(:charge_id, order.reference) or error!(:charge_not_found)
    record_payment(order_id:, charge_id:)
```

`error!(value)` snags the run. The stage stops there, the run stays on the
stage with the value in `error`, and it can be driven again. A raised
`StandardError` does the same thing; `error!` is for the case with no
exception to raise. With it the track has three verbs for a run in trouble,
and they differ in what they claim.

| Verb | Claims | The run |
|---|---|---|
| `error!(value)`, or a raised error | this did not work now | snagged, on the stage, retryable |
| `fail!(reason)`, or `fail_on` | this will not work | failed, over |
| `abandon!(reason)` | this was called off | failed, over, ended from outside or in |

`ship` and `PrintRun#submit` have the same line for the label and the print
job. On the retry the `transact` is not handed over again, because its receipt
is in the ledger, and the read is asked again.

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-10 -->
```ruby
    it "snags, and files nothing, while the gateway does not show the charge" do
      PaymentGateway::Charge.delete_all
      provide charge_card: :charged

      run = walk(:charge, expect: be_snagged)

      expect(run.error).to eq(:charge_not_found)
      expect(run).not_to have_enacted(:record_payment)
    end
```

The example is in the `passthrough :charge_id` group, for the reason chapter 9
gave: a provision cannot answer nil. The print run's example is the same.

<!-- snippet: examples/smallpress-greenfield/spec/journeys/print_run_spec.rb @ scratch-10 -->
```ruby
    it "snags while the vendor does not show the job" do
      PrintVendor::Job.delete_all
      provide submit_print_job: :submitted

      run = walk(:submit, expect: be_snagged)

      expect(run.error).to eq(:print_job_not_found)
    end
```

## What is not a journey

`PlaceOrder` is a plain object.

<!-- snippet: examples/smallpress-greenfield/app/services/place_order.rb @ scratch-10 -->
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

`ApplicationJob` is as Rails generated it, with no subclasses. The only job
that runs the process is the framework's `Journeys::JourneyJob`.

## The finished app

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

<!-- diagram: route-map : Two route lines drawn as a small network. Upper line "Fulfillment", left to right: embark (small hollow dot), charge, confirm, print, ship, send_shipping_notice (five solid dots), arrive (small hollow dot), terminus bar "finished". From the print stop a loop trail "PrintRun" drops down and returns to print, with stops embark, submit, await_print (with a clock and a self-loop labelled "wait 30 s"), arrive. Under the upper line a terminus bar "failed", reached by dashed branches from charge ("card_declined") and from print ("print_rejected, print_overdue, cancelled"). Lower line "Cancellation", left to right: embark (small hollow dot), end_fulfillment, refund, void, close (four solid dots), arrive (small hollow dot), terminus bar "finished". Two connectors between the lines: a dotted arrow from the upper line's print stop down to the lower line's embark, labelled "a failed print starts a cancellation"; a dotted arrow from the lower line's end_fulfillment stop up to the upper line's "failed" bar, labelled "abandon!(:cancelled)". A third entry into the lower line's embark from the left edge, labelled "the customer's Cancel order button". Small tags under the stops that pay a provider: charge "gateway.charge", submit "print_vendor.submit", ship "carrier.buy_label", refund "gateway.refund", void "carrier.void_label". -->

### Where each thing is

| The question | Where the answer is |
|---|---|
| What happens to an order, and in what order | the `stage def`s of `Fulfillment`, read top to bottom |
| How printing goes | `PrintRun` |
| How an order is called off | `Cancellation` |
| Where one order's process stands | its row in `fulfillments`: `stage`, `log`, `wake_at`, `failed`, `abandonment_reason` |
| What has been done for it | the `enacted` column: each handover, its time, its receipt |
| What the process is holding between steps | the snapshot member `print_run` |
| What is known about the order itself | `orders`: ten columns of order data |
| Which errors end a run, and why | `fail_on`, `fail!`, and the reasons they name |
| Which errors are retried | every other error; one `retry_on` in the initializer |
| Who may call what on a provider | the `companion` lists, held to by `charter` |

### What keeps a provider from being paid twice

| Interruption | What answers it |
|---|---|
| The job is delivered twice | the run's position: a completed stage is not run again |
| A later line of the stage raises, and the stage is retried | the ledger: a `transact` with a receipt is not handed over again |
| The process dies after the provider answered | the idempotency key: the provider answers the repeat with the first result |
| The provider's answer is not yet visible | `error!`: the stage snags and reads again on the retry |

Four examples kill the process after a provider answered and before anything
was written, with `crash_in`. They count one charge, one print job, one label,
and one void.

### The specs

| Specs | Examples | What they check |
|---|---|---|
| `spec/journeys`, `type: :journey` | 92 | each stage's decisions on the bench; each action against the real collaborator, in `passthrough` groups |
| `spec/journeys`, `type: :model` | 22 | runs through the table and the job queue: waits, retries, reloads, two journeys together |
| `spec/requests` | 12 | the pages, and one order from the form to the door |
| `spec/lib` | 18 | the simulated providers |
| `spec/models`, `spec/mailers`, `spec/services` | 16 | `Order`, `Customer`, `OrderMailer`, `PlaceOrder` |

There are 160 examples; chapter 0 had 35. No example builds a double or stubs
a method. No spec is for a job, because the app has no job of its own, and no
spec asserts that one class enqueues another.

### Running it

The README of the finished tree says how to walk an order through in a
browser.

<!-- snippet: examples/smallpress-greenfield/README.md @ scratch-10 -->
```
    ../../script/exec PRINT_TURNAROUND_SECONDS=10 bin/rails server
```

Pay with `tok_declined` to see a declined card, order "Misprint" to see a
rejected print and its refund, and press "Cancel order" while the zines print
to see a cancellation.

## State of the app

- Journeys: `Fulfillment` and `Cancellation`, which include
  `Smallpress::OrderJourney`; `PrintRun`, which includes
  `Smallpress::Journeying` and is held by `Fulfillment`. All three are
  chartered.
- Plain objects: `PlaceOrder`, which builds an order and launches its
  fulfillment.
- Jobs: none of the app's own.
- `orders` holds order data. `fulfillments` and `cancellations` hold the runs.
- Specs: 160 examples.
