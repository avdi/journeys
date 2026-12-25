# 2. Outcomes

This chapter makes a run know how it ended. A stage that raises does not
finish the run and does not lose it: the run keeps the error and stays where
it is. A gateway timeout leaves the run standing on `charge`, and driving it
again runs the charge again. A declined card is an answer, and the stage ends
the run on it as a failure with a reason. The journey then states that once,
for every stage, with `fail_on`. The controller reads the outcome and tells
the customer.

## What a stage can do

A stage ends in one of three ways.

- It **returns**. The stage is complete, and the run moves to the next one.
- It **snags**. The stage raised an error. The run stays on that stage and
  keeps the error. Driving the run again runs the same stage again.
- It **fails**. The run is over, with a reason. It cannot be driven again.

A raised `StandardError` is a snag. A run fails only when the journey says
so.

```mermaid
stateDiagram-v2
    [*] --> in_flight: new
    in_flight --> in_flight: a stage returns
    in_flight --> snagged: a stage raises
    snagged --> in_flight: driven again, and the stage returns
    snagged --> snagged: driven again, and the stage raises
    in_flight --> failed: a stage fails the run
    snagged --> failed: driven again, and the stage fails
    in_flight --> finished: the last stage returns
    finished --> [*]
    failed --> [*]

    note right of snagged
        error holds the exception
        snagged? is true, over? is false
    end note
    note right of failed
        error holds the reason
        failed? and over? are true
    end note
```

## A timeout snags the run

The gateway raises two errors, and chapter 0 said how they differ: a timeout
may not happen again, and a declined card will be declined again. The
`Fulfillment` of chapter 1 handles neither, so each is a snag. For the timeout
that is the right outcome.

```ruby
run = Fulfillment.new(order_paid_with("tok_flaky")).traverse
# => #<Fulfillment stage: :charge>
run.snagged?   # => true
run.failed?    # => false
run.over?      # => false
run.error      # => #<PaymentGateway::Timeout: The payment gateway did not respond>

run.traverse   # the gateway times out a flaky token twice
# => #<Fulfillment stage: :charge>
run.traverse
# => #<Fulfillment stage: :finished>
run.error      # => nil
```

A snagged run is not over. It stands on the stage that raised, and `traverse`
or `continue` runs that stage again from its first line. When the stage
returns, the error is cleared.

## A declined card

The same class, unchanged, treats a declined card the same way.

```ruby
run = Fulfillment.new(order_paid_with("tok_declined")).traverse
# => #<Fulfillment stage: :charge>
run.snagged?   # => true
run.over?      # => false
run.error      # => #<PaymentGateway::CardDeclined: The card was declined>

run.traverse   # asks the gateway again, and is declined again
# => #<Fulfillment stage: :charge>
run.error      # => #<PaymentGateway::CardDeclined: The card was declined>
```

The run is not over, and no number of drives will finish it. The stage knows
better: this error is the gateway's answer. It rescues the error and fails the
run.

```ruby
stage def charge
  charge_id = PaymentGateway.charge(amount_cents: @order.total_cents, card_token: @order.card_token)
  @order.record_payment(charge_id)
rescue PaymentGateway::CardDeclined
  fail!(:card_declined)
end
```

`fail!(reason)` ends the stage at that line. The run is failed and over, with
that reason.

```ruby
run = Fulfillment.new(order_paid_with("tok_declined")).traverse
# => #<Fulfillment stage: :charge>
run.failed?    # => true
run.over?      # => true
run.error      # => :card_declined
run.finished?  # => false
run.traverse
# Journeys::Journey::StageError: journey already failed (Fulfillment)
```

A failed run holds its reason in `error`. The reason is the symbol the stage
gave, not the exception and not its message. Code that reads the outcome
compares a symbol that is written in one place.

The run stays on the stage that failed. `at_charge?` is true, and the
itinerary beyond it is never run.

`fail!` does not need an error to rescue. A stage calls it on a condition the
stage computes.

```ruby
stage def charge
  fail!(:nothing_to_charge) if @order.total_cents.zero?
  # ...
end
```

`Fulfillment` has no such condition yet. Chapter 6 has the first: a print
vendor that reports a job as rejected.

## Declaring a failure

The `rescue` belongs to one stage. A declined card means the same thing in
whichever stage the gateway is called, and each stage that calls it would
carry the same two lines. `fail_on` states the rule once, for the class.

<!-- snippet: examples/smallpress-greenfield/app/journeys/fulfillment.rb @ scratch-02 -->
```ruby
class Fulfillment
  include Journeys::Journey

  fail_on PaymentGateway::CardDeclined, reason: :card_declined

  def initialize(order)
    @order = order
  end

  private

  stage def charge
    charge_id = PaymentGateway.charge(amount_cents: @order.total_cents, card_token: @order.card_token)
    @order.record_payment(charge_id)
  end
```

`fail_on PaymentGateway::CardDeclined, reason: :card_declined` is the `rescue`
and the `fail!`, applied to every stage. When any stage raises the error, the
run fails with the reason `:card_declined`. The stage has no `rescue` of its
own, and the run behaves as it did above. The declaration is at the top of the
class, with the other facts that hold for the whole journey.

`PaymentGateway::Timeout` is not declared, so it is still a snag.

`confirm` has no condition. A run reaches `confirm` only when `charge`
returned, so `confirm` does not ask whether the order is paid.

`reason:` is required. `fail_on` takes one or more matchers: a class, a
module, or anything that answers `===`.

## Reading the outcome

`traverse!` is `traverse` followed by a raise of the run's error, so it raises
on a snag and on a failure. For a snag it raises the exception the stage
raised. For a failure it raises `Journeys::Journey::JourneyError`, which names
the reason. `traverse` raises on neither; the caller reads the predicates.

| Predicate | Declined card | Timeout | Charged |
|---|---|---|---|
| `error?` | true | true | false |
| `snagged?` | false | true | false |
| `failed?` | true | false | false |
| `over?` | true | false | true |
| `succeeded?` | false | false | true |

One kind of error is neither a snag nor a failure. `StageError`, from chapter
1, means the journey was used wrongly: a finished run driven again, a stage
name that does not exist. It is raised to the caller and is never recorded on
the run.

Two more verbs end a stage or a run. `error!` snags a run when there is no
exception to raise; chapter 10 uses it. `abandon!` ends a run from outside
it; chapter 9 uses it to cancel an order.

## The specs

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-02 -->
```ruby
  context "when the card is declined" do
    let(:order) { create_order(card_token: "tok_declined") }

    it "fails, for the reason the journey declares" do
      run = Fulfillment.new(order).traverse

      expect(run).to be_failed
      expect(run).to be_over
      expect(run).not_to be_finished
      expect(run.error).to eq(:card_declined)
    end

    it "stays on the stage that failed, and confirms nothing" do
      run = Fulfillment.new(order)

      expect { run.traverse }.not_to have_enqueued_mail

      expect(run).to be_at_charge
      expect(order.reload.paid_at).to be_nil
    end

    it "cannot be driven again" do
      run = Fulfillment.new(order).traverse

      expect { run.traverse }.to raise_error(Journeys::Journey::StageError, /already failed/)
    end
    # ...
  end

  context "when the gateway times out" do
    let(:order) { create_order(card_token: "tok_flaky") }

    it "snags on the charge" do
      run = Fulfillment.new(order).traverse

      expect(run).to be_snagged
      expect(run).not_to be_failed
      expect(run).not_to be_over
      expect(run).to be_at_charge
      expect(run.error).to be_a(PaymentGateway::Timeout)
    end
    # ...
    it "runs the charge again when driven again, until the gateway answers" do
      run = Fulfillment.new(order).traverse

      expect(run.traverse).to be_snagged
      expect(run.traverse).to be_succeeded

      expect(run.error).to be_nil
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
      expect(order.reload.paid_at).to be_present
    end
  end
```

The two contexts differ by a card token. The simulated gateway does the rest.

## Driving the retry

A snagged run is worth driving again, and the run is an object in the web
request's memory. If something is to drive it again, it must do so before the
request ends. The controller does.

<!-- snippet: examples/smallpress-greenfield/app/controllers/orders_controller.rb @ scratch-02 -->
```ruby
class OrdersController < ApplicationController
  CHARGE_ATTEMPTS = 3
  FAILURES = { card_declined: "The card was declined" }.freeze
  # ...
    if @order.persisted?
      fulfillment = drive(Fulfillment.new(@order))
      redirect_to @order, alert: trouble_with(fulfillment)
    else
  # ...
  def drive(run)
    CHARGE_ATTEMPTS.times { break unless run.traverse.snagged? }
    run
  end

  def trouble_with(fulfillment)
    if fulfillment.failed? then FAILURES.fetch(fulfillment.error)
    elsif fulfillment.snagged? then fulfillment.error.message
    end
  end
```

`drive` calls `traverse` up to three times and stops as soon as the run is not
snagged. A finished run and a failed run both end the loop on the first pass.

`trouble_with` turns the outcome into a sentence for the page. The sentence
for a failure comes from `FAILURES`, keyed by the run's reason. The sentence
for a run that is still snagged is the exception's message. A run that
finished has no trouble, and the redirect carries no alert.

```mermaid
sequenceDiagram
    participant C as OrdersController
    participant F as Fulfillment
    participant G as PaymentGateway
    participant O as orders row

    C->>F: traverse
    F->>G: charge
    G--xF: Timeout
    Note over F: snagged at charge
    F-->>C: the run
    C->>F: traverse
    F->>G: charge
    G--xF: Timeout
    F-->>C: the run
    C->>F: traverse
    F->>G: charge
    G-->>F: ch_123
    F->>O: record_payment
    Note over F: confirm, arrive
    F-->>C: the run, finished
```

<!-- snippet: examples/smallpress-greenfield/spec/requests/orders_spec.rb @ scratch-02 -->
```ruby
    it "says so when the card is declined" do
      post orders_path, params: order_params(card_token: "tok_declined")
      follow_redirect!

      expect(response.body).to include("The card was declined")
      expect(response.body).to include("Payment has not been taken for this order.")
    end

    it "charges a card whose first two attempts time out" do
      post orders_path, params: order_params(card_token: "tok_flaky")
      follow_redirect!

      expect(response.body).to include("Payment received.")
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end

    it "gives up on a gateway that times out three times" do
      stub_const("PaymentGateway::FLAKY_TIMEOUTS", 3)

      post orders_path, params: order_params(card_token: "tok_flaky")
      follow_redirect!

      expect(response.body).to include("The payment gateway did not respond")
      expect(PaymentGateway::Charge.succeeded.count).to eq(0)
    end
```

## What is still missing

The retry in the controller works only while the request lasts.

- The three attempts run back to back, inside the request. The customer waits
  for all of them, and a gateway that is down for a minute is down for all
  three.
- A run that is still snagged after the third attempt is thrown away with the
  request. Nothing will ever drive it again.
- The reason for a failure is shown once, in the alert. The next visit to the
  status page says only that payment has not been taken.
- If `record_payment` raises after the gateway has charged, the stage snags,
  and the next attempt charges the card a second time.

The first three need the run to outlive the request. Chapter 5 stores the run
in the database and drives it from a job. The fourth needs the journey to
remember what it has done to the world; chapter 4 gives it that. Chapter 3
first makes the journey's dealings with the world explicit, so that the
journey can be tested apart from them.

## State of the app

- Journeys: `Fulfillment`, in memory, with stages `charge` and `confirm`. A
  declined card fails the run as `card_declined`; any other error snags it.
- The controller drives a run up to three times while it is snagged, and
  shows a failure or a lasting snag as an alert.
- Specs: 53 examples.
