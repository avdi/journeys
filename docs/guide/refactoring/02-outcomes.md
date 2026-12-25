# 2. Outcomes

This chapter makes the run know how the charge went. The `charge` stage calls
the gateway itself and lets its errors out. A declined card ends the run as a
failure with a reason. A gateway timeout leaves the run standing on `charge`,
and driving it again runs the charge again. The stage first sorts the two
errors itself, with `rescue` and `fail!`; the class then states the same rule
once, with `fail_on`. `ChargeCard` is deleted.

## What a stage can do

A stage ends in one of three ways.

- It **returns**. The stage is complete, and the run moves to the next one.
- It **snags**. The stage raised an error. The run stays on that stage and
  keeps the error. Driving the run again runs the same stage again.
- It **fails**. The run is over, with a reason. It cannot be driven again.

A raised `StandardError` is a snag. A stage fails the run by calling
`fail!(:reason)`.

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

## Let the errors out

`ChargeCard` caught every gateway error and turned it into a status.

<!-- snippet: examples/smallpress/app/services/charge_card.rb @ refactor-01 -->
```ruby
  def call
    return if order.payment_charge_id

    charge_id = PaymentGateway.charge(amount_cents: order.total_cents, card_token: order.card_token)
    order.update!(status: "paid", payment_charge_id: charge_id, paid_at: Time.current)
  rescue PaymentGateway::Error => error
    order.update!(status: "failed", failure_reason: error.message)
  end
```

The stage called it, and then the next stage read the status back.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ refactor-01 -->
```ruby
  stage def charge
    ChargeCard.new(@order).call
  end

  stage def send_to_printer
    SubmitPrintJobJob.perform_later(@order.id) if @order.status == "paid"
  end
```

The body of `ChargeCard#call` moves into the stage, without the `rescue`.

```ruby
stage def charge
  charge_id = PaymentGateway.charge(amount_cents: @order.total_cents, card_token: @order.card_token)
  @order.update!(status: "paid", payment_charge_id: charge_id, paid_at: Time.current)
end

stage def send_to_printer
  SubmitPrintJobJob.perform_later(@order.id)
end
```

`send_to_printer` has no condition. A run reaches it only when `charge`
returned, so the stage does not ask whether the order is paid.

Every gateway error is now a snag, the declined card included.

```ruby
run = Fulfillment.new(order_paid_with("tok_declined")).traverse
# => #<Fulfillment stage: :charge>
run.snagged?   # => true
run.over?      # => false
run.error      # => #<PaymentGateway::CardDeclined: The card was declined>
run.traverse   # asks the gateway again, and is declined again
# => #<Fulfillment stage: :charge>
```

A snag says the stage may be tried again. That is right for a timeout and
wrong for a declined card: the gateway has answered, and asking again gets the
same answer.

### The stage sorts its errors

The stage rescues the error that is an answer and ends the run.

```ruby
stage def charge
  charge_id = PaymentGateway.charge(amount_cents: @order.total_cents, card_token: @order.card_token)
  @order.update!(status: "paid", payment_charge_id: charge_id, paid_at: Time.current)
rescue PaymentGateway::CardDeclined
  fail!(:card_declined)
end
```

`fail!(reason)` ends the run as failed, from inside a stage. The reason is a
symbol the journey chooses. `PaymentGateway::Timeout` is not rescued, so it is
still a snag.

### The class states the rule

The `rescue` belongs to one stage. The rule it carries out belongs to the
journey: a declined card is an answer, whichever stage hears it. A second
stage that called the gateway would need the same three lines, and a stage
written without them would snag on a declined card and be retried.

`fail_on` states the rule once, for every stage.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ refactor-02 -->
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
    @order.update!(status: "paid", payment_charge_id: charge_id, paid_at: Time.current)
  end

  stage def send_to_printer
    SubmitPrintJobJob.perform_later(@order.id)
  end
end
```

`fail_on PaymentGateway::CardDeclined, reason: :card_declined` is the `rescue`
and the `fail!` of the stage above, applied to every stage of the class. When
any stage raises the error, the run fails with the reason `:card_declined`.
The declaration is at the top of the class, with the other facts that hold
for the whole journey. The stage has no `rescue`.

`reason:` is required. `fail_on` takes one or more matchers: a class, a
module, or anything that answers `===`.

`fail!` remains the way to fail a run on a condition the stage computes, where
no error was raised. `Fulfillment` has no such condition yet.

`app/services/charge_card.rb` and its spec are deleted. Nothing calls them.

## A declined card fails the run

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

A failed run holds its reason in `error`. The reason is the symbol the journey
declared, not the exception and not its message. Code that reads the outcome
compares a symbol that is written in one place.

The run with `rescue` and `fail!` in the stage answers the same, line for
line.

## A timeout snags the run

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

`traverse!` is `traverse` followed by a raise of the run's error, so it raises
on a snag and on a failure. `traverse` raises on neither; the caller reads the
predicates.

| Predicate | Declined card | Timeout | Charged |
|---|---|---|---|
| `error?` | true | true | false |
| `snagged?` | false | true | false |
| `failed?` | true | false | false |
| `over?` | true | false | true |
| `succeeded?` | false | false | true |

One kind of error is neither a snag nor a failure. `Journeys::Journey::StageError`
means the journey was used wrongly: a finished run driven again, a stage name
that does not exist. It is raised to the caller and is never recorded on the
run.

## Driving the retry

The run is an object in the web request's memory. If something is to drive it
again, it must do so before the request ends. `PlaceOrder` does.

<!-- snippet: examples/smallpress/app/services/place_order.rb @ refactor-01 -->
```ruby
  def call
    order = build_order
    return order unless order.save

    Fulfillment.new(order).traverse!
    order
  end
```

<!-- snippet: examples/smallpress/app/services/place_order.rb @ refactor-02 -->
```ruby
class PlaceOrder
  CHARGE_ATTEMPTS = 3
  FAILURE_REASONS = { card_declined: "The card was declined" }.freeze
  # ...
  def call
    order = build_order
    return order unless order.save

    run = drive(Fulfillment.new(order))
    order.update!(status: "failed", failure_reason: failure_reason(run)) if run.at_charge?
    order
  end
  # ...
  def drive(run)
    CHARGE_ATTEMPTS.times { break unless run.traverse.snagged? }
    run
  end

  def failure_reason(run)
    run.failed? ? FAILURE_REASONS.fetch(run.error) : run.error.message
  end
```

`drive` calls `traverse` up to three times and stops as soon as the run is not
snagged. A finished run and a failed run both end the loop on the first pass.

After the loop, a run that still stands on `charge` did not charge the card:
it failed, or it snagged three times. `PlaceOrder` writes that to the order,
because the status page reads the order. The sentence for a declined card
comes from `FAILURE_REASONS`, keyed by the run's reason. The sentence for a
snag is the exception's message.

```mermaid
sequenceDiagram
    participant PO as PlaceOrder
    participant F as Fulfillment
    participant G as PaymentGateway
    participant O as orders row

    PO->>F: traverse
    F->>G: charge
    G--xF: Timeout
    Note over F: snagged at charge
    F-->>PO: the run
    PO->>F: traverse
    F->>G: charge
    G--xF: Timeout
    F-->>PO: the run
    PO->>F: traverse
    F->>G: charge
    G-->>F: ch_123
    F->>O: status paid, payment_charge_id
    Note over F: send_to_printer, arrive
    F-->>PO: the run, finished
```

An order paid with a flaky card is now charged on the third attempt. In
chapter 0 it failed for good.

<!-- snippet: examples/smallpress/spec/requests/orders_spec.rb @ refactor-02 -->
```ruby
    it "charges a card whose first two attempts time out" do
      post orders_path, params: order_params(card_token: "tok_flaky")

      expect(Order.last.status).to eq("paid")
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end
```

## The specs

`charge_card_spec.rb` had two examples about errors. Both asserted the same
thing, a failed order.

<!-- snippet: examples/smallpress/spec/services/charge_card_spec.rb @ refactor-01 -->
```ruby
  it "fails the order when the card is declined" do
    allow(PaymentGateway).to receive(:charge).and_raise(PaymentGateway::CardDeclined, "The card was declined")

    ChargeCard.new(order).call

    expect(order.reload).to have_attributes(status: "failed", failure_reason: "The card was declined")
  end

  it "fails the order when the gateway times out" do
    allow(PaymentGateway).to receive(:charge).and_raise(PaymentGateway::Timeout, "The payment gateway did not respond")

    ChargeCard.new(order).call

    expect(order.reload.status).to eq("failed")
  end
```

The journey's spec states the two outcomes as different outcomes.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ refactor-02 -->
```ruby
  context "when the card is declined" do
    before { allow(PaymentGateway).to receive(:charge).and_raise(PaymentGateway::CardDeclined) }

    it "fails, for the reason the journey declares" do
      run = Fulfillment.new(order).traverse

      expect(run).to be_failed
      expect(run).to be_over
      expect(run.error).to eq(:card_declined)
    end
    # ...
  end

  context "when the gateway times out" do
    before { allow(PaymentGateway).to receive(:charge).and_raise(PaymentGateway::Timeout) }

    it "snags on the charge" do
      run = Fulfillment.new(order).traverse

      expect(run).to be_snagged
      expect(run).not_to be_over
      expect(run).to be_at_charge
      expect(run.error).to be_a(PaymentGateway::Timeout)
      expect(SubmitPrintJobJob).not_to have_been_enqueued
    end

    it "runs the charge again when driven again" do
      run = Fulfillment.new(order).traverse
      allow(PaymentGateway).to receive(:charge).and_return("ch_123")

      run.traverse

      expect(run).to be_succeeded
      expect(run.error).to be_nil
      expect(order.reload.status).to eq("paid")
    end
```

`place_order_spec.rb` does not double `Fulfillment`. A double would have to
answer `traverse`, `snagged?`, `at_charge?`, `failed?` and `error`
consistently, which is the journey's job. The spec stubs the gateway and lets a
real run happen.

<!-- snippet: examples/smallpress/spec/services/place_order_spec.rb @ refactor-02 -->
```ruby
  let(:charged) { ->(**) { "ch_123" } }
  let(:timed_out) { ->(**) { raise PaymentGateway::Timeout, "The payment gateway did not respond" } }

  before { allow(PaymentGateway).to receive(:charge).and_invoke(charged) }
  # ...
  it "tries the charge again when the gateway times out" do
    allow(PaymentGateway).to receive(:charge).and_invoke(timed_out, timed_out, charged)

    order = place_order

    expect(order).to have_attributes(status: "paid", payment_charge_id: "ch_123")
    expect(SubmitPrintJobJob).to have_been_enqueued.with(order.id)
  end

  it "fails the order after three timeouts" do
    allow(PaymentGateway).to receive(:charge).and_invoke(timed_out)

    order = place_order

    expect(PaymentGateway).to have_received(:charge).exactly(3).times
    expect(order).to have_attributes(status: "failed", failure_reason: "The payment gateway did not respond")
    expect(SubmitPrintJobJob).not_to have_been_enqueued
  end
```

## What is still missing

The retry in `PlaceOrder` works only while the request lasts.

- The three attempts run back to back, inside the request. The customer waits
  for all of them, and a gateway that is down for a minute is down for all
  three.
- A run that is still snagged after the third attempt is thrown away with the
  request. `PlaceOrder` marks the order failed because nothing will ever drive
  that run again.
- A run that snags on `send_to_printer` three times leaves an order that is
  paid and will never be printed. `PlaceOrder` does not mark it failed, since
  the card was charged, and has nothing else to do with it.
- If the web process stops during the request, the run is gone. The order row
  shows `pending` or `paid` and nothing says which stage was running.
- The crash window in the charge is still open. If `@order.update!` raises
  after the gateway has charged, the stage snags, and the next attempt charges
  again.

Each of these needs the run to outlive the request. Chapter 4 stores the run
in the database and drives it from a job. Chapter 3 first makes the journey's
dealings with the outside world explicit, so that the journey can be tested
without stubs.

The other half of problem 5, the rejected print job that is retried five
times, is in `SubmitPrintJobJob`. Chapter 5 removes it the same way, with a
second `fail_on`.

## State of the app

- Journeys: `Fulfillment`, in memory, with stages `charge` and
  `send_to_printer`. `charge` calls the gateway and updates the order.
  A declined card fails the run; any other error snags it.
- Service objects: `PlaceOrder` (builds the order, drives the run up to three
  times, records a failed charge), `SubmitPrintJob`, `CheckPrintJob`,
  `BuyShippingLabel`, `CancelOrder`. `ChargeCard` is deleted.
- Jobs: `SubmitPrintJobJob`, `PollPrintJobJob`, `ShipOrderJob`.
- Specs: 82 examples.
