# 6. Succession

This chapter splits `Fulfillment` in two. A new journey, `Checkout`, charges
the card and confirms the order, then hands the order on to `Fulfillment`,
which prints and ships it. The handing on is first written by hand, as an
enactment that launches the second journey, and then as `relay`, which names
a successor and lets the drive that ran the first journey carry on into the
second.

## Where the app stands

`Fulfillment` does two kinds of work. Its first two stages take the money and
are over in a second. The rest waits on a printer for as long as the printer
takes.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ advanced-05 -->
```ruby
  stage def charge
    order = self.order
    charge_card(order_id:, amount_cents: order.total_cents, card_token: order.card_token, idempotency_key: order.reference)
    charge_id = need(:charge_id, order.reference) or error!(:charge_not_found)
    record_payment(order_id:, charge_id:)
  end

  stage def confirm
    send_confirmation(order_id:)
  end

  stage def print
    @print_runs ||= order.line_item_ids.map { |line_item_id| detach(PrintRun, line_item_id:, vendor: FIRST_VENDOR) }
```

The two halves share nothing but the order's id. The first uses the gateway
and never the print vendors; the second uses the vendors and the carrier and
never the gateway. A declined card and a rejected print job are both failures
of a `Fulfillment`, told apart by a reason. The class declares the members,
needs and companions of both halves in one list.

```mermaid
flowchart LR
    subgraph before [advanced-05]
        direction LR
        c1[charge] --> c2[confirm] --> p1[print] --> s1[ship] --> n1[send_shipping_notice]
    end
    subgraph after [advanced-06]
        direction LR
        subgraph Checkout
            direction LR
            c3[charge] --> c4[confirm] --> h[hand_over]
        end
        subgraph Fulfillment
            direction LR
            p2[print] --> s2[ship] --> n2[send_shipping_notice]
        end
        h -. relay .-> p2
    end
```

The split is a cut between `confirm` and `print`. The question of the chapter
is what goes in the cut.

## Handing on by hand

The app already has one journey that starts another. When both print vendors
reject a job, `Fulfillment` starts a `Cancellation` from an enactment, through
a companion (the second journey, in the
[refactoring track](../refactoring/08-cancellation.md) and the
[from-scratch track](../from-scratch/09-a-second-journey.md)). `Checkout` can
start `Fulfillment` the same way. Its last stage is an enactment:

```ruby
class Checkout
  include Smallpress::OrderJourney

  # ...

  stage def confirm
    send_confirmation(order_id:)
  end

  docket payload: -> { { order_id: } }, unique_by: :order_id
  stage enact def start_fulfillment!(order_id:) = fulfillments.start(order_id:)

  # ...

  companion(:fulfillments, commands: %i[start]) { Fulfillment }
end
```

and `Fulfillment` gains the class method the companion calls:

```ruby
class Fulfillment
  def self.start(order_id:)
    Record.exists?(order_id:) || new(order_id:).launch
  end
```

This works. With it in place the specs that take an order through its rows to
the printer, to the carrier and through a cancellation pass. Four things
about it are worth measuring.

**It takes two drives.** `launch` stores the new run and enqueues a job for
it. The job that charged the card ends with the checkout; a second job picks
the fulfillment up.

| After | `Checkout` | `Fulfillment` |
|-------|------------|---------------|
| launch | `embark` | no row |
| job 1 | finished | `embark`, not started |
| job 2 | finished | `print`, waiting |

**A drive in one process stops at the cut.** `bin/fulfill` drives the run it
is given to its end. Given the checkout, it charges the card and returns, with
the fulfillment at `embark`, a job enqueued for it, and no tracking number
to print.

**The checkout does not know what it started.** Its `journey_successor` is
`nil` and its `journey_last` is itself. A caller that holds the checkout and
wants to know whether the order shipped must find the other run by the order's
id.

**The fulfillment is started before the stage that starts it is over.** An
enactment acts when it is called. If the process dies after
`fulfillments.start` and before the stage commits, the row and the job of the
fulfillment exist while the checkout still stands at `start_fulfillment`. The
next drive runs the stage again. `Record.exists?` and `unique_by: :order_id`
are there to make that second call do nothing.

## relay

`relay` names a journey to carry on with. The stage that calls it is the last
this journey runs.

<!-- snippet: examples/smallpress/app/journeys/checkout.rb @ advanced-06 -->
```ruby
  stage def confirm
    send_confirmation(order_id:)
  end

  stage def hand_over
    relay(Fulfillment, order_id:)
  end
```

`relay(Fulfillment, order_id:)` builds `Fulfillment.new(order_id:)` and
nominates it. Nothing else happens in the stage. The nomination is
provisional in the way a `stage :name` redirect is: it takes effect when the
stage commits, and a stage that snags or fails after calling `relay` leaves no
successor. When `hand_over` commits, the checkout arrives, and the drive that
was running it goes on with the fulfillment. No job is enqueued in between,
and the fulfillment's row is first written by that same drive.

```mermaid
sequenceDiagram
    participant Q as job queue
    participant J as JourneyJob
    participant C as Checkout
    participant F as Fulfillment
    Q->>J: perform Checkout, id
    J->>C: traverse, wait false
    Note over C: charge, confirm
    C->>C: hand_over calls relay
    Note over C: the stage commits, the checkout arrives
    C-->>F: the same drive carries on
    Note over F: print, the print runs are submitted
    F-->>J: waiting, wake in 30 s
    J->>Q: enqueue Fulfillment, id, in 30 s
```

The companion `fulfillments`, the enactment `start_fulfillment` and
`Fulfillment.start` are not needed. The whole of `Checkout`:

<!-- snippet: examples/smallpress/app/journeys/checkout.rb @ advanced-06 -->
```ruby
class Checkout
  include Smallpress::OrderJourney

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
    send_confirmation(order_id:)
  end

  stage def hand_over
    relay(Fulfillment, order_id:)
  end

  need(:charge_id) { |idempotency_key| gateway.find_charge(idempotency_key) }

  companion(:gateway, queries: %i[find_charge], transactions: %i[charge]) { PaymentGateway }
  companion(:mailer, commands: %i[confirmation]) { OrderMailer }

  docket unique_by: :order_id, to: Symbol
  transact def charge_card!(order_id:, amount_cents:, card_token:, idempotency_key:)
    gateway.charge(amount_cents:, card_token:, idempotency_key:).then { :charged }
  end

  enact def record_payment!(order_id:, charge_id:) = orders.find(order_id).record_payment(charge_id)

  docket unique_by: :order_id
  enact def send_confirmation!(order_id:) = mailer.confirmation(orders.find(order_id)).deliver_later
end
```

It is stored in a table of its own, registered beside the others, and
`PlaceOrder` starts it in place of the fulfillment.

<!-- snippet: examples/smallpress/db/migrate/20261001000001_create_checkouts.rb @ advanced-06 -->
```ruby
    create_table :checkouts do |t|
      t.references :order, null: false, foreign_key: true, index: { unique: true }
      Journeys::ActiveRecordHaven.columns(t)
      t.timestamps
    end
```

<!-- snippet: examples/smallpress/config/initializers/journeys.rb @ advanced-06 -->
```ruby
Journeys::Journey.havens.register "Checkout", Journeys::ActiveRecordHaven.new(record: "Checkout::Record")
```

<!-- snippet: examples/smallpress/app/services/place_order.rb @ advanced-06 -->
```ruby
    @start.call(Checkout.new(order_id: order.id))
```

`Fulfillment` loses the two stages, `fail_on PaymentGateway::CardDeclined`,
the need `charge_id`, the companion `gateway`, and three enactments. It begins
at `print`.

## One drive

The same measurements, with `relay`:

| After | `Checkout` | `Fulfillment` |
|-------|------------|---------------|
| launch | `embark` | no row |
| job 1 | finished | `print`, waiting |

<!-- snippet: examples/smallpress/spec/journeys/checkout_spec.rb @ advanced-06 -->
```ruby
    it "stores no fulfillment until the checkout hands over" do
      launch

      expect(Fulfillment.for_order(order)).to be_nil
    end

    it "takes the fulfillment to the printer in the job that charged the card" do
      freeze_time do
        launch

        expect(perform_enqueued_jobs).to eq(1)

        expect(stored_run).to be_succeeded
        expect(Fulfillment.for_order(order)).to be_at_print.and be_waiting
        expect(Journeys::JourneyJob).to have_been_enqueued.once
        expect(Journeys::JourneyJob).to have_been_enqueued.with("Fulfillment", Fulfillment.for_order(order).id).at(30.seconds.from_now)
      end
    end
```

The job was enqueued for `"Checkout"`. The wake it books is for
`"Fulfillment"`: a job settles the run its drive ended on, under that run's
name. The drive also keeps its terms across the relay. `JourneyJob` drives
with `wait: false`, so the fulfillment parks at the printer and the job
returns; it does not sleep through the print run because the journey it was
given had no waits. The outfit in force for the drive holds for the successor
too, which is how `bin/fulfill` goes on working. Its one change is the name
of a block parameter.

<!-- snippet: examples/smallpress/bin/fulfill @ advanced-06 -->
```ruby
abreast = ->(checkout) { Journeys::Journey.outfitted(Journeys::Journey.fiber_outfit) { checkout.traverse } }
```

    $ PRINT_TURNAROUND_SECONDS=2 PRINT_POLL_SECONDS=3 bin/fulfill "Moss Atlas" "Misprint" "Tide Tables"
    SP-000015 finished after 6.6 s, tracking 1ZFAE1A817E157781A
      Moss Atlas: staple-and-fold
      Misprint: perfect-bound-press
      Tide Tables: staple-and-fold

`checkout.traverse` returns when the fulfillment has shipped the order. The
print runs are driven abreast on fibers, as in
[chapter 4](04-outfits-and-concurrency.md), under the outfit the checkout was
driven with.

### A nomination is not stored

The successor is an object the relaying run holds in memory. When
`hand_over` commits, the checkout's row is written with its cursor on
`arrive`, and the row has no place for the nomination. The fulfillment's row
is first written after the checkout has arrived and ended.

Between those two writes there is a hole. If the process dies after
`hand_over` has committed, or the store refuses the write that ends the
checkout, the next job loads a checkout that stands on `arrive` and has no
successor. It arrives and is finished. The order is paid and confirmed, no
row of `fulfillments` exists for it, and no job is booked. Nothing is raised.
[Chapter 11](11-faults-and-crashes-in-specs.md) shows it with a refused
ending.

The gem does not close this hole. The hand-written form of the last section
has none of it: its enactment launches the fulfillment, which stores the row
and enqueues the job, before the stage commits, and a stage that is run
again does it again. That is the price of the single drive.

An app that relays between durable journeys can look for the orders the hole
leaves. A checkout that ended without failing has handed over, so an order
with such a checkout and no fulfillment is stranded:

```ruby
handed_over = Checkout::Record.journey_ended.where(failed: false, ended_at: ...5.minutes.ago)
stranded = Order.where(id: handed_over.select(:order_id)).where.not(id: Fulfillment::Record.select(:order_id))
stranded.find_each { |order| Fulfillment.new(order_id: order.id).launch }
```

The five minutes keep the check off a checkout whose drive is between the
two writes. Run after a refused ending, the three lines launch the
fulfillment, and its job takes it to the printer. Smallpress does not have
this check; it is not in the app at any tag.

## Who answers for the order

A journey that relays is finished, and succeeded. What became of the work is
asked of the end of the chain. `journey_successor` is the next run,
`journey_last` the last, and `journey_predecessor` the link back.

<!-- snippet: examples/smallpress/spec/journeys/checkout_spec.rb @ advanced-06 -->
```ruby
    it "answers for the fulfillment when driven in one process" do
      checkout = Checkout.new(order_id: order.id)

      checkout.traverse(wait: false)

      expect(checkout).to be_succeeded
      expect(checkout.journey_last).to eq(Fulfillment.for_order(order)).and be_waiting
      expect(checkout.journey_last.journey_predecessor).to equal(checkout)
    end
```

`traverse!` raises on the error of `journey_last`, so a caller that drives a
checkout with `traverse!` hears of a rejected print job.

This is the difference from an excursion (the
[refactoring track](../refactoring/07-excursions.md), the
[from-scratch track](../from-scratch/08-excursions.md)). A parent that
excurses waits for its child and goes on afterwards, with the child's outcome
in hand. A journey that relays has nothing left to do, and nobody waits.

![Timeline: an excursing Fulfillment waits for LabelPurchase and goes on; a Checkout that relays ends, and Fulfillment carries on in the same drive](../diagrams/timeline-advanced-06-relay.svg)

## A fresh log

The successor starts with an empty log. Each run's log holds the stages that
run completed.

<!-- snippet: examples/smallpress/spec/journeys/checkout_spec.rb @ advanced-06 -->
```ruby
      expect(order.reload.tracking_number).to be_present
      expect(Checkout::Record.find_by!(order_id: order.id).log).to eq(%w[embark charge confirm hand_over arrive])
      expect(Fulfillment::Record.find_by!(order_id: order.id).log).to eq(%w[embark print ship send_shipping_notice arrive])
```

`fulfillment.past?(:charge)` is `false`, and always was a question about the
checkout. The status page used to ask one run all of its questions:

<!-- snippet: examples/smallpress/app/controllers/orders_controller.rb @ advanced-05 -->
```ruby
    elsif fulfillment.succeeded? then "Your order is on its way. Tracking number: #{order.tracking_number}"
    elsif fulfillment.at?(:print) then "Your zines are being printed. #{order.titles_printed} of #{order.line_items.size} titles are done."
    elsif fulfillment.past?(:print) then "Your zines are printed and waiting for a shipping label."
    elsif fulfillment.past?(:confirm) then "Your zines are being printed."
    elsif fulfillment.past?(:charge) then "Payment received. We are sending your zines to the printer."
    else "We are processing your payment."
```

It now asks each run about its own stages.

<!-- snippet: examples/smallpress/app/controllers/orders_controller.rb @ advanced-06 -->
```ruby
  def checkout_message(checkout)
    checkout.past?(:charge) ? "Payment received. We are sending your zines to the printer." : "We are processing your payment."
  end

  def fulfillment_message(order, fulfillment)
    if fulfillment.succeeded? then "Your order is on its way. Tracking number: #{order.tracking_number}"
    elsif fulfillment.at?(:print) then "Your zines are being printed. #{order.titles_printed} of #{order.line_items.size} titles are done."
    else "Your zines are printed and waiting for a shipping label."
    end
  end
```

## A linked ledger, while both are in hand

The ledger of enactments is not copied to the successor. It is reached
through the link: `enacted?` on a successor looks in its own ledger and then
in its predecessor's. The link is an object reference. It exists in the
process that made the relay and is not stored.

<!-- snippet: examples/smallpress/spec/journeys/checkout_spec.rb @ advanced-06 -->
```ruby
    it "lets the fulfillment see the checkout's charge while both are in hand, and not once loaded afresh" do
      checkout = Checkout.new(order_id: order.id)
      checkout.traverse(wait: false)

      expect(checkout.journey_last.enacted?(:charge_card, order_id: order.id)).to be(true)

      loaded = Fulfillment.for_order(order)
      expect(loaded.journey_predecessor).to be_nil
      expect(loaded.enacted?(:charge_card, order_id: order.id)).to be(false)
    end
```

A fulfillment spends nearly all of its life in a row, woken by jobs, so for
this app the linked ledger answers `true` only in the drive that made the
relay. A stage of `Fulfillment` that had to know the card was charged would
read the order, which has `paid_at`, and not ask `enacted?`. None does. The
enactments keyed by `unique_by` in the two journeys do not overlap, so the
lost link costs Smallpress nothing; in an app where the successor repeats an
effect of its predecessor it would.

## Two runs for one order

The split has a price, and `relay` does not pay it. One order now has two
rows, in two tables, joined by nothing but `order_id`.

The status page and the cancel button look for the fulfillment and fall back
to the checkout. Between `launch` and the commit of `hand_over` there is no
fulfillment to find.

<!-- snippet: examples/smallpress/app/controllers/orders_controller.rb @ advanced-06 -->
```ruby
  def run_for(order)
    Fulfillment.for_order(order) || Checkout.for_order(order)
  end

  def status_message(order, run, cancellation)
    if FAILURES.key?(run.error) then failure_message(run.error, refunded: cancellation&.succeeded?)
    elsif cancellation then cancellation_message(cancellation)
    elsif run.is_a?(Checkout) then checkout_message(run)
    else fulfillment_message(order, run)
    end
  end
```

A cancellation must end whichever run is in flight. It ends the checkout
first: a checkout ended before `hand_over` commits never relays, and one that
has relayed is over and is left alone.

<!-- snippet: examples/smallpress/app/journeys/cancellation.rb @ advanced-06 -->
```ruby
  docket payload: -> { { order_id: } }, unique_by: :order_id
  stage enact def end_checkout!(order_id:) = checkouts.for_order(orders.find(order_id))&.cancel

  docket payload: -> { { order_id: } }, unique_by: :order_id
  stage enact def end_fulfillment!(order_id:) = fulfillments.for_order(orders.find(order_id))&.cancel
```

<!-- snippet: examples/smallpress/spec/journeys/cancellation_spec.rb @ advanced-06 -->
```ruby
  it "cancels an order whose card has not been charged, and charges nothing afterwards" do
    order = create_order(card_token: "tok_flaky")
    Checkout.new(order_id: order.id).launch
    perform_enqueued_jobs
    expect(Checkout.for_order(order)).to be_snagged

    Cancellation.start(order_id: order.id)
    work_off_due_jobs
    expect(cancellation_of(order)).to be_succeeded
    expect(Checkout.for_order(order).error).to eq(:cancelled)
    expect(Fulfillment.for_order(order)).to be_nil
```

```mermaid
stateDiagram-v2
    state "Checkout in flight, no Fulfillment" as A
    state "Checkout finished, Fulfillment in flight" as B
    state "both over" as C
    [*] --> A: PlaceOrder launches the checkout
    A --> B: hand_over commits
    B --> C: the order ships, or printing fails
    A --> C: the card is declined
    A --> C: end_checkout
    B --> C: end_fulfillment
    C --> [*]
```

## On the bench

The bench drives the journey under test and no other. Walking `hand_over`
makes the nomination, which can be read; the successor is not driven.

<!-- snippet: examples/smallpress/spec/journeys/checkout_spec.rb @ advanced-06 -->
```ruby
  it "names a fulfillment of the same order as its successor, and drives none of it" do
    run = walk(:hand_over, expect: :arrive)

    expect(run.journey_successor).to have_attributes(class: Fulfillment, order_id: order.id)
    expect(run.journey_successor).not_to be_started

    expect(continue).to be_succeeded
  end
```

The examples about charging and confirming moved, unchanged but for the class
they describe, from `fulfillment_spec.rb` to `checkout_spec.rb`. The
fulfillment's travelog starts at its new first stage.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ advanced-06 -->
```ruby
  travelog :default do
    traverse to: :print
    provide submit_print_job: :submitted, print_job_id: job_id, time_print_requested: requested_at
    continue
    checkpoint :waiting_for_the_printer
```

The specs that take a fulfillment through its row launch a `Fulfillment`
directly. It needs no checkout before it; the relay is tested where it is
made.

## State of the app

- Journeys: `Checkout` is new, with the stages `charge`, `confirm` and
  `hand_over`, the need `charge_id`, the companions `gateway` and `mailer`,
  the transact `charge_card` and the enactments `record_payment` and
  `send_confirmation`. All but `hand_over` left `Fulfillment`, whose stages
  are now `print`, `ship` and `send_shipping_notice`. `Cancellation` has a new
  first stage, `end_checkout`, and the companion `checkouts`.
- `PlaceOrder` launches a `Checkout`. A `Fulfillment` exists for an order
  only once its checkout has handed over.
- A checkout whose process dies, or whose ending is refused, after
  `hand_over` commits finishes with no fulfillment. Nothing in the app
  finds such an order.
- Tables: `checkouts` is new.
- The status page and the cancel button use the fulfillment if there is one,
  and the checkout if not.
- Specs: 241 examples. `checkout_spec.rb` is new.
