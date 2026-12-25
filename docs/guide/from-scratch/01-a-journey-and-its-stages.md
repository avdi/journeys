# 1. A journey and its stages

This chapter adds the `journeys` gem and the first journey, `Fulfillment`. The
class lists the first two steps of the order process as stages: charge the
card, then confirm the order to the customer. The controller builds a run for
each new order and drives it. The chapter covers what a journey is, the three
methods that move a run, and the questions a run answers about where it
stands.

## Add the gem

<!-- snippet: examples/smallpress-greenfield/Gemfile @ scratch-01 -->
```ruby
gem "journeys", path: "../.."
```

An app outside this repository names the gem without a path. Rails loads the
gem through `Bundler.require`, and autoloads classes under `app/journeys/`
like any other directory under `app/`. No initializer is needed yet.

## A journey and its stages

A journey is a class that describes one process. An instance of the class is
one run of that process: this order's fulfilment, not fulfilment in general.

<!-- snippet: examples/smallpress-greenfield/app/journeys/fulfillment.rb @ scratch-01 -->
```ruby
class Fulfillment
  include Journeys::Journey

  def initialize(order)
    @order = order
  end

  private

  stage def charge
    charge_id = PaymentGateway.charge(amount_cents: @order.total_cents, card_token: @order.card_token)
    @order.record_payment(charge_id)
  end

  stage def confirm
    @order.record_printing
    OrderMailer.confirmation(@order).deliver_later
  end
end
```

`include Journeys::Journey` makes the class a journey. `stage def name`
defines an ordinary method and adds its name to the class's list of stages.
The stages run in the order they are declared.

The class is named for the process, as a noun: `Fulfillment`. It is not named
`FulfillmentJourney` or `FulfillOrder`.

The stage methods are private. Nothing outside the journey calls a stage:

```ruby
Fulfillment.new(order).charge
# NoMethodError: private method 'charge' called for an instance of Fulfillment
```

A caller moves a run with the driving methods below, and they run the stages
in order.

The list of stages, with a system stage at each end, is the run's itinerary:

```ruby
Fulfillment.new(order).itinerary
# => [:embark, :charge, :confirm, :arrive]
```

`embark` and `arrive` are empty methods that a journey may override. This one
does not.

```mermaid
flowchart LR
    embark([embark]) --> charge --> confirm --> arrive([arrive]) --> finished(((finished)))
```

<!-- diagram: route-map : A horizontal route line with five stops, left to right: embark (small hollow dot), charge (solid dot), confirm (solid dot), arrive (small hollow dot), finished (terminus bar). Under the charge stop, a spur to a box "PaymentGateway". Under the confirm stop, a spur to a box "OrderMailer". Thin spokes from both charge and confirm to a box "orders row", labelled "record_payment" and "record_printing". Beyond finished the line continues dashed and greyed to three ghost stops labelled print, ship, notify, captioned "later chapters". The stretch from embark to finished is solid and labelled "Fulfillment". -->

## Driving a run

The controller saves the order, then builds a run and drives it.

<!-- snippet: examples/smallpress-greenfield/app/controllers/orders_controller.rb @ scratch-01 -->
```ruby
    if @order.persisted?
      Fulfillment.new(@order).traverse!
      redirect_to @order
    else
```

Three methods move a run.

- `traverse` runs stages until the run finishes or a stage stops it. It
  returns the run. It does not raise when a stage raises.
- `traverse!` does the same, then raises the error that stopped the run, if
  one did.
- `continue` runs exactly one stage.

The controller uses `traverse!`, so an error in a stage reaches Rails as an
exception. Chapter 2 gives the controller something better to do with one.

`traverse` takes a stopping point. `to:` stops with the run standing on the
named stage, before it runs. `through:` stops after the named stage has run.
A console session:

```ruby
run = Fulfillment.new(order)
# => #<Fulfillment stage: :embark>
run.traverse(to: :confirm)
# => #<Fulfillment stage: :confirm>
order.paid_at.present?
# => true
run.continue
# => #<Fulfillment stage: :arrive>
run.traverse
# => #<Fulfillment stage: :finished>
```

Each of the three methods returns the run itself. There is no result object;
the caller asks the run what happened.

A finished run cannot be driven again. A second run of the process is a new
instance.

```ruby
run.traverse
# Journeys::Journey::StageError: journey already finished (Fulfillment)
```

`StageError` means the journey was used wrongly. It is a `ScriptError`, not a
`StandardError`, so a bare `rescue` does not catch it.

```mermaid
sequenceDiagram
    actor Customer
    participant C as OrdersController
    participant PO as PlaceOrder
    participant F as Fulfillment
    participant G as PaymentGateway
    participant O as orders row
    participant M as OrderMailer

    Customer->>C: POST /orders
    C->>PO: call
    PO->>O: insert
    PO-->>C: the order
    C->>F: new(order)
    C->>F: traverse!
    F->>F: embark
    F->>G: charge: charge
    G-->>F: ch_81b
    F->>O: charge: record_payment
    F->>O: confirm: record_printing
    F->>M: confirm: confirmation
    F->>F: arrive
    F-->>C: the run, finished
    C-->>Customer: redirect to the status page
```

## Asking where a run is

A run answers questions about its position by stage name.

```ruby
run = Fulfillment.new(order).traverse(to: :confirm)

run.past?(:charge)       # => true   charge has completed
run.at?(:confirm)        # => true   confirm runs next
run.ahead_of?(:confirm)  # => true   confirm has not completed
run.past_charge?         # => true   generated for every declared stage
run.at_confirm?          # => true
```

A name the journey does not declare raises, so a misspelled stage is not a
quiet `false`:

```ruby
run.past?(:ship)
# Journeys::Journey::StageError: unknown stage :ship for Fulfillment
```

A run also answers questions about its outcome.

| Predicate | True when |
|---|---|
| `started?` | a stage has completed, `embark` included |
| `finished?` | every stage has completed |
| `succeeded?` | finished, with no error |
| `error?` | a stage stopped the run with an error |
| `over?` | the run will not move again |

Chapter 2 adds the predicates that tell one kind of error from another.

<!-- diagram: traveler : A side view of a road running left to right with four signposts: embark, charge, confirm, arrive. A traveler figure stands at the confirm signpost, facing right. The stretch of road behind the traveler (embark, charge) is drawn solid and ticked; the stretch ahead is dashed. Above the traveler, three speech-bubble labels show what the run answers at this moment: "past?(:charge) true", "at?(:confirm) true", "finished? false". Caption: "A run after traverse(to: :confirm)". -->

## The specs

A journey is an object with a constructor and a few public methods, and a
plain RSpec group can drive one. The simulated gateway stands in for the real
one, so the spec stubs nothing.

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-01 -->
```ruby
RSpec.describe Fulfillment do
  let(:order) { create_order(total_cents: 1600) }

  it "lists its stages between embark and arrive" do
    expect(Fulfillment.new(order).itinerary).to eq(%i[embark charge confirm arrive])
  end

  it "charges the card, then confirms the order" do
    run = Fulfillment.new(order)

    expect { run.traverse }.to have_enqueued_mail(OrderMailer, :confirmation).with(order)

    expect(run).to be_succeeded
    charge = PaymentGateway::Charge.succeeded.sole
    expect(charge).to have_attributes(amount_cents: 1600, card_token: "tok_visa")
    expect(order.reload).to have_attributes(payment_charge_id: charge.reference, print_vendor: "staple-and-fold")
  end

  it "stops before a named stage" do
    run = Fulfillment.new(order)

    expect { run.traverse(to: :confirm) }.not_to have_enqueued_mail

    expect(run).to be_past_charge
    expect(run).to be_at_confirm
    expect(run).not_to be_finished
  end
```

The third example puts a run in a position between two steps, charged and
not yet confirmed, and looks at the world there. `traverse(to:)` does that
with no test double.

The other examples hold the rules stated above.

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-01 -->
```ruby
  it "runs one stage for each continue" do
    run = Fulfillment.new(order)

    expect(run.continue).to be_at_charge
    expect(run.continue).to be_at_confirm
    expect(PaymentGateway::Charge.count).to eq(1)
  end

  it "cannot be driven once it has finished" do
    run = Fulfillment.new(order).traverse

    expect { run.traverse }.to raise_error(Journeys::Journey::StageError, /already finished/)
  end

  it "keeps its stages to itself" do
    expect { Fulfillment.new(order).charge }.to raise_error(NoMethodError)
  end

  it "refuses a question about a stage it does not have" do
    expect { Fulfillment.new(order).past?(:ship) }.to raise_error(Journeys::Journey::StageError, /unknown stage/)
  end
```

The first `continue` runs `embark` and leaves the run at `charge`. The second
runs `charge`.

## The status page

The run lives in the web request and is gone when the response is sent. The
status page is another request, so it reads what the run left on the order.

<!-- snippet: examples/smallpress-greenfield/app/controllers/orders_controller.rb @ scratch-01 -->
```ruby
  def status_message(order)
    if order.paid_at then "Payment received. We are sending your zines to the printer."
    else "Payment has not been taken for this order."
    end
  end
```

<!-- snippet: examples/smallpress-greenfield/spec/requests/orders_spec.rb @ scratch-01 -->
```ruby
    it "places the order, charges the card, and shows the status page" do
      post orders_path, params: order_params

      order = Order.last
      expect(response).to redirect_to(order_path(order))
      follow_redirect!
      expect(response.body).to include("Payment received. We are sending your zines to the printer.")
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end
```

## What is not yet right

- A declined card raises `PaymentGateway::CardDeclined` out of `traverse!`,
  and the customer sees an error page. So does a gateway that times out once.
  Chapter 2 tells the two apart.
- The process ends at `confirm`. Printing, shipping and the tracking number
  come in chapters 6 and 7.
- The run exists for one request. If the server stops between `charge` and
  `confirm`, the card is charged and nothing knows that a confirmation is
  owed. Chapter 5 stores the run.

## State of the app

- Journeys: `Fulfillment`, in memory, with stages `charge` and `confirm`. The
  stages call the gateway, the order and the mailer directly.
- The controller drives a run inside the request, with `traverse!`.
- The status page reads `orders.paid_at`.
- Specs: 43 examples.
