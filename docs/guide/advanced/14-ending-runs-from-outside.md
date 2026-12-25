# 14. Ending runs from outside

A run ends itself by arriving or by failing. `abandon!` ends a run that
nobody is stepping, and the from-scratch track used it once: a customer
cancels an order, and `Cancellation` ends that order's fulfillment
([from-scratch chapter 9](../from-scratch/09-a-second-journey.md)).

This chapter ends runs many at a time. The shop closes a customer's account
and every run of that customer's orders has to stop. It then takes up what
a stopped run leaves behind it, and what to do with the rows of runs that
ended long ago. It is the last chapter of the guide, and it closes with a
list of what the finished app contains.

```mermaid
stateDiagram-v2
    [*] --> in_flight: launch
    in_flight --> ended: arrive
    in_flight --> ended: fail!
    in_flight --> ended: abandon!, from outside
    ended --> [*]: the archive sweep deletes the row
    note right of in_flight
        Record.journey_in_flight
    end note
    note right of ended
        Record.journey_ended
        ended_at is set
    end note
```

## One run

A fulfillment of two titles, waiting for the printer, is loaded and
abandoned:

```ruby
Fulfillment.for_order(order).abandon!(:account_closed)
```

Its row before and after:

| Column | Before | After |
|---|---|---|
| `stage` | `print` | `print` |
| `log` | `["embark"]` | `["embark"]` |
| `failed` | `false` | `true` |
| `abandonment_reason` | `NULL` | `account_closed` |
| `ended_at` | `NULL` | `2026-03-01 09:00:00` |
| `wake_key`, `wake_at` | `after 30s`, `09:00:30` | `NULL`, `NULL` |
| `print_runs`, `print_tally` | two runs and a tally | `NULL`, `NULL` |
| `enacted` | `{}` | `{}` |

The stage and the log stay, so the row says how far the run got. The wait
and the members go: the run cannot be resumed and keeps nothing to resume
with. `ended_at` is what the scopes of the record class read.
`Fulfillment::Record.journey_in_flight` no longer finds the row and
`journey_ended` does.

A second `abandon!` is refused:

```
Journeys::Journey::StageError: journey already failed (Fulfillment)
```

## Many runs

### By hand

A customer has three orders. One has shipped and two are at the printer. A
fourth order, at the printer, is another customer's.

```ruby
Fulfillment::Record.journey_in_flight.where(order_id: customer.order_ids).find_each do |row|
  Fulfillment.find(row.id).abandon!(:account_closed)
end
```

The four rows of `fulfillments`, before the loop and after it:

| `order_id` | `stage` | `failed`, before | `failed`, after | `abandonment_reason`, after |
|---|---|---|---|---|
| 1 | `finished` | `false` | `false` | `NULL` |
| 2 | `print` | `false` | `true` | `account_closed` |
| 3 | `print` | `false` | `true` | `account_closed` |
| 4 | `print` | `false` | `false` | `NULL` |

The scope does two of the loop's jobs. `journey_in_flight` leaves out the
run that is over, which `abandon!` would refuse. The `where` is on a field
of the journey, `order_id`, which has a column of its own.

`abandon!` is called on a run, and a run is loaded one at a time. No
`update_all` ends a run. The members are cleared and the listeners are
told by the run, and a row whose `failed` column was set by hand would
keep its wait and its children.

The loop has to be written again for `Checkout`: an order whose card has
not yet gone through has a checkout in flight and no fulfillment.

### A row that will not load

The `print_runs` column of the first of two rows is damaged, and the loop
is run:

```
Journeys::Journey::FaultyRecordError: Fulfillment 1 could not be restored: JSON::ParserError
```

Neither run is ended. The loop stopped at the first row and never came to
the second. A `FaultyRecordError` is about one row. The row is as it was,
and the others can be ended, so a loop over many rows rescues it, reports
the row, and goes on. The journey below does.

A plain `StoreError` is not about one row. It says the store is refusing,
and the loop should stop.

A row that will not load is usually a row an earlier version of the class
wrote (chapter 12). It is ended after the class can read it.

### A run that moves

A job may be driving a run when the loop comes to it. Every write of a row
carries the version it was read at, and the later of the two writes is
refused with a `StaleStoreError`
([from-scratch chapter 9](../from-scratch/09-a-second-journey.md)). The
loop above finds and abandons in one line, so the window is short. It is
not closed. A loop that is run again ends what it missed, because the scope
asks again which runs are in flight.

## What an abandoned run leaves behind

The fulfillment of "One run" was waiting when it was ended. Four things
were in motion on its behalf.

```mermaid
sequenceDiagram
    participant Q as job queue
    participant F as Fulfillment
    participant V as PrintVendor
    participant G as PaymentGateway
    Note over G: the order is paid
    F->>V: submit, one job a title
    F->>Q: book JourneyJob, 30 seconds on
    Note over F: abandon!(:account_closed)
    Q->>F: JourneyJob, 30 seconds on
    Note over F: over: nothing is done, nothing is written
    Note over V: the titles are printed
    Note over G: the charge stands
```

**A booked job.** The job for the next poll is still in the queue.
`abandon!` does not reach into the queue. The job runs, finds the run over,
and does nothing.

<!-- snippet: examples/smallpress/spec/journeys/account_closure_spec.rb @ advanced-14 -->
```ruby
    it "leaves the job booked for the next poll, which finds the run over and writes nothing" do
      expect(enqueued_jobs.map { |job| job["arguments"] }).to eq([ [ "Fulfillment", row.id ] ])

      travel 31.seconds

      expect { work_off_due_jobs }.not_to(change { row.reload.updated_at })
      expect(enqueued_jobs).to be_empty
    end
```

**A detached child's work.** The print runs were children held by value.
They went with the members, and nothing polls the vendor for them. The
vendor was not told. Its jobs are printed.

<!-- snippet: examples/smallpress/spec/journeys/account_closure_spec.rb @ advanced-14 -->
```ruby
    it "leaves the print job at the vendor, which is printed with nobody to ask after it" do
      travel PrintVendor.turnaround + 1.minute
      work_off_due_jobs

      expect(PrintVendor.status(PrintVendor::Job.sole.reference)).to eq(:done)
      expect(order.line_items.sole.reload.print_vendor).to be_nil
    end
```

A run with a row of its own is not ended either. Abandoning a
`Fulfillment` does nothing to a `Cancellation` it started.

**Mail.** Smallpress's letters are posted and claimed inside one job
(chapter 5), so a stored run that is abandoned has none in flight. A run
abandoned in the process that holds its handle may have. Its letters stay
with the courier, a letter posted to it afterwards is taken and held, and
each is announced to the listeners as `mail_unclaimed`.

<!-- snippet: examples/smallpress/spec/journeys/mail_spec.rb @ advanced-14 -->
```ruby
    it "leaves its letters with the courier, and each is announced as unclaimed" do
      waiter.traverse(wait: false)
      courier.post(:hello, to: waiter.journey_handle)

      unclaimed = hearing(:mail_unclaimed) do
        waiter.abandon!(:called_off)
        sender.new(to: waiter.journey_handle).traverse
      end

      expect(unclaimed).to eq([ Symbol, Symbol ])
      expect(courier.held_for(waiter.journey_handle)).to eq(%i[hello too_late])
    end
```

The sender is not told. `post` answers `nil` to a handle that is closed as
it does to one that is open.

**What the run did.** Both orders of the loop above were paid, and after
the loop the gateway holds two charges and no refund. `abandon!` ends a run
and undoes nothing the run did. Undoing is a process with effects of its
own, and Smallpress has it: `Cancellation` asks the gateway and the carrier
what there is to undo.

## Closing an account

Closing an account is a record on the customer, a loop over two kinds of
run, and a cancellation for each order the loop stopped. It can stop
half way and has to go on from there, so it is a journey
([chapter 13](13-decomposition.md#what-stays-a-plain-object)).

<!-- snippet: examples/smallpress/app/journeys/account_closure.rb @ advanced-14 -->
```ruby
class AccountClosure
  include Journeys::Journey::Durable
  include Smallpress::Journeying

  REASON = :account_closed

  field :customer_id, required: true

  def self.start(customer_id:)
    Record.exists?(customer_id:) || new(customer_id:).launch
  end

  private

  docket payload: -> { { customer_id:, closed_at: time_closed } }, given: { closed_at: Time }, unique_by: :customer_id
  stage enact def close!(customer_id:, closed_at:) = customers.find(customer_id).close(closed_at)

  stage def end_runs
    order_ids_in_flight.each do |order_id|
      end_checkout(order_id:)
      end_fulfillment(order_id:)
    rescue FaultyRecordError
      emit("account_closure.run_unloadable", order_id:)
    end
  end

  stage def cancel_orders
    order_ids_ended.each { |order_id| start_cancellation(order_id:) }
  end
```

```mermaid
flowchart TD
    S[AccountClosure.start] --> C[close: the customer is marked closed]
    C --> E[end_runs: each order with a run in flight]
    E --> E1["end_checkout, end_fulfillment: abandon!(:account_closed)"]
    E1 -- "a row will not load" --> E2[emit account_closure.run_unloadable, go on]
    E1 --> X[cancel_orders: each order with a run ended for account_closed]
    E2 --> X
    X --> X1[start_cancellation: refund, void, record, notice]
```

`close` comes first. An `Order` of a closed account is not valid, so no
order is placed while the loop runs.

<!-- snippet: examples/smallpress/app/models/order.rb @ advanced-14 -->
```ruby
  validate(on: :create) { errors.add(:base, "This account is closed.") if customer&.closed_at }
```

### The loop is in the stage

**The code.** The first version ended both of an order's runs in one
effect:

```ruby
  enact def end_runs_of!(order_id:)
    order = orders.find(order_id)
    run_families.each { |runs| runs.for_order(order)&.cancel(REASON) }
  end
```

The specs passed. If the fulfillment's row refuses the write, the checkout
has been ended and the effect as a whole raises; the ledger and the bench
have one name for two things that happened apart.

**The guardrail fires.**

```
app/journeys/account_closure.rb:52:5: C: Journey/EnactmentAction: Statements: an action is one handover, in at most 1 statement; this one has more. A stage that does more is a stage def calling an enact def, and argument shaping belongs in the docket's payload:.
    run_families.each { |runs| runs.for_order(order)&.cancel(REASON) }
    ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
app/journeys/account_closure.rb:52:18: C: Journey/EnactmentAction: Loops: each loops in an action. A loop over effects lives in a stage, which hands each item to a one-line enactment, or one call hands the whole set over in one round trip.
    run_families.each { |runs| runs.for_order(order)&.cancel(REASON) }
                 ^^^^
```

**Why.** An effect is the unit the gem counts by. `have_enacted`, `fail_at`
and a crash point each name one, and the cop of chapter 8 holds an effect
to one call so that the name means one thing done.

**The rewrite.** The loop is in `end_runs`, and each run is ended by an
effect of its own.

<!-- snippet: examples/smallpress/app/journeys/account_closure.rb @ advanced-14 -->
```ruby
  enact def end_checkout!(order_id:) = checkouts.for_order(orders.find(order_id))&.cancel(REASON)

  enact def end_fulfillment!(order_id:) = fulfillments.for_order(orders.find(order_id))&.cancel(REASON)
```

`cancel` is the method `Cancellation` calls, and it takes the reason.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ advanced-14 -->
```ruby
  def cancel(reason = :cancelled)
    abandon!(reason) unless over?
  end
```

### Which runs

The two lists are needs, read through the record classes' scopes.

<!-- snippet: examples/smallpress/app/journeys/account_closure.rb @ advanced-14 -->
```ruby
  need(:order_ids_in_flight) do
    order_ids = customer_order_ids
    run_families.flat_map { |runs| runs.order_ids_in_flight(order_ids) }.uniq
  end

  need(:order_ids_ended) do
    order_ids = customer_order_ids
    run_families.flat_map { |runs| runs.order_ids_abandoned(order_ids, REASON) }.uniq
  end
```

<!-- snippet: examples/smallpress/app/journeys/smallpress/order_journey.rb @ advanced-14 -->
```ruby
    def order_ids_in_flight(order_ids) = self::Record.journey_in_flight.where(order_id: order_ids).pluck(:order_id)

    def order_ids_abandoned(order_ids, reason) = self::Record.where(order_id: order_ids, abandonment_reason: reason).pluck(:order_id)
```

`end_runs` may be entered twice: a job retried, or a process that died half
way through the loop. The second time, the list of runs in flight is
shorter, and the stage ends what is left. Nothing in the closure's own row
says which orders it stopped.

The rows of the runs say it. `cancel_orders` asks for the orders that have
a run abandoned for `account_closed`, and that answer is the same however
many times `end_runs` was entered. The reason given to `abandon!` is data,
and here it is the only record that the order was stopped by the closure
and not by its customer.

### The three refusals

- **A run that is over** is left out by the scope, and `cancel` asks
  `over?` again.
- **A run that moves.** A `StaleStoreError` from `cancel` leaves the stage
  without a snag. The closure's row stays on `end_runs` with no error, the
  job is retried as a `StoreError` (chapter 11), and the stage reads the
  list again.
- **A run that will not load** is rescued in the loop and reported with
  `emit`. The closure goes on and finishes. The order is not in the second
  list, no cancellation is started for it, and its run is still in flight.

<!-- snippet: examples/smallpress/spec/journeys/account_closure_spec.rb @ advanced-14 -->
```ruby
  context "when one order's run cannot be loaded" do
    it "ends the others, reports the one, and leaves it in flight" do
      broken = order_at_the_printer(customer:)
      sound = order_at_the_printer(customer:, zine: create_zine(title: "Night Bus"))
      Fulfillment::Record.find_by!(order_id: broken.id).update_columns(print_runs: "not json")

      emitted = hearing_telemetry { close_account }

      expect(emitted.map { |event| [ event.name, event.attributes[:order_id] ] }).to include([ "account_closure.run_unloadable", broken.id ])
      expect(Fulfillment.for_order(sound).error).to eq(:account_closed)
      expect(Fulfillment::Record.journey_in_flight.pluck(:order_id)).to eq([ broken.id ])
      expect(AccountClosure::Record.sole.stage).to eq("finished")
    end
  end
```

The bench cannot script this fault. `fail_at(:end_fulfillment, with:
Journeys::Journey::FaultyRecordError.new(...))` is refused:

```
ArgumentError:
  fail_at with: takes a StandardError class or instance, since a stage rescues only StandardError
```

A `StoreError` is a `ScriptError`. The example above damages a real row
instead.

### What the closure leaves

<!-- snippet: examples/smallpress/spec/journeys/account_closure_spec.rb @ advanced-14 -->
```ruby
  it "refunds each order it ended, and tells the customer" do
    order = order_at_the_printer(customer:)

    close_account

    expect(Cancellation.for_order(order)).to be_succeeded
    expect(PaymentGateway::Charge.succeeded.sole.refunded_at).to be_present
    expect(ActionMailer::Base.deliveries.last.subject).to eq("Your order #{order.reference} was cancelled")
  end
```

Of the four things an abandoned run leaves, the closure answers one, the
money. The booked jobs run and do nothing. The vendor prints the titles,
and Smallpress has no way to recall a job. That is a decision about the
shop, written nowhere but here; a shop that could recall a job would do it
from `Cancellation`, which is where what was done is undone.

## An archive sweep

A run that is over is not loaded by any job. Its row is still read: the
order page asks the run where the order stands, and `Cancellation.start`
asks whether a cancellation exists. After a year the tables are mostly
such rows.

The record classes have a scope for them, and `ended_at` says how long ago.

<!-- snippet: examples/smallpress/app/services/run_archive.rb @ advanced-14 -->
```ruby
# Deletes the rows of runs that ended before a time. What a run recorded on its order stays on the order.
module RunArchive
  RUNS = %w[Checkout Fulfillment Cancellation AccountClosure].freeze

  def self.sweep(ended_before:)
    RUNS.index_with { |runs| runs.constantize::Record.journey_ended.where(ended_at: ...ended_before).delete_all }
  end
end
```

This is not a journey. It is one statement a table, each of which can be
run again, and nothing to resume. `delete_all` is right here where
`update_all` was wrong above: the rows are of runs that are over, and no
run has anything left to do or to be told.

```
$ bin/rails runs:archive DAYS=0
Checkout: 5
Fulfillment: 17
Cancellation: 0
AccountClosure: 0
```

<!-- snippet: examples/smallpress/spec/services/run_archive_spec.rb @ advanced-14 -->
```ruby
  it "leaves a run in flight, however long it has been there" do
    order = order_at_the_printer
    travel 91.days

    described_class.sweep(ended_before: 90.days.ago)

    expect(Fulfillment.for_order(order)).to be_at_print
    expect(Checkout.for_order(order)).to be_nil
  end
```

### What read the row

**The change.** The sweep above, and nothing else.

**What happens.** The order page of an order that shipped last year:

```
  2) Orders GET /orders/:id, when the rows of its runs have been archived shows a shipped order from what the order holds
     Failure/Error:
       if FAILURES.key?(run.error) then failure_message(run.error, refunded: cancellation&.succeeded?)
       elsif cancellation then cancellation_message(cancellation)
       elsif run.is_a?(Checkout) then checkout_message(run)
       else fulfillment_message(order, run)

     NoMethodError:
       undefined method 'error' for nil

  3) Orders GET /orders/:id, when the rows of its runs have been archived does not offer to cancel it
     Failure/Error: if run_for(order).cancellable?

     NoMethodError:
       undefined method 'cancellable?' for nil
```

**Why.** The page asks a run where an order stands, and until now a run
was always there to ask. A row of a run is the
state of a process. The page was also using it as the history of an order.

**The safe way.** What has to outlast the process is written where it
belongs while the process runs. Smallpress does that already: `Checkout`
records the payment on the order, `Shipment` the label and the tracking
number, `Cancellation` the time of the cancellation, and the status feed of
chapter 7 a line for each stage. The page reads the order when there is no
run.

<!-- snippet: examples/smallpress/app/controllers/orders_controller.rb @ advanced-14 -->
```ruby
  def archived_message(order)
    if order.cancelled_at then "This order was cancelled."
    elsif order.shipped_at then "Your order is on its way. Tracking number: #{order.tracking_number}"
    else "This order is closed."
    end
  end
```

The third line is what is left of an order whose card was declined. The
reason was held by the run and by nothing else, and the page that once
named it now does not. A shop that wants the reason after the sweep
records it on the order when the run fails.

### What else to ask before deleting

- **The ledger goes with the row.** An effect's `unique_by:` is remembered
  in `enacted`, and a class method such as `Cancellation.start` asks
  `Record.exists?`. With the row gone, both would let the effect happen
  again. Nothing starts a run for an order that old in Smallpress. An app
  where something might keeps the rows, or keeps the question on the order.
- **A job for a row that is gone** is refused at the load:

  ```
  Journeys::Journey::FaultyRecordError: Fulfillment 1 could not be restored: ActiveRecord::RecordNotFound
  ```

  It is retried as a `StoreError` and fails each time. A job is booked only
  for a run in flight, and the job of a run abandoned while it waited is
  due within the wait, so a sweep of rows that ended ninety days ago meets
  none.
- **A run in flight is never swept**, however old. A run that has not
  moved in ninety days is stuck, and a stuck run is looked at. Deleting it
  would take away the row that says where it stopped.

## The finished app

`examples/smallpress/` at `advanced-14` is a shop that sells zines printed
to order. This is what it holds and where each part was written.

| Part | What it is | Taught in |
|---|---|---|
| `Checkout` | charges the card, confirms, hands over | succession, [chapter 6](06-succession.md); the charge and its ledger, [refactoring 3](../refactoring/03-needs-enactments-and-the-bench.md), [from-scratch 4](../from-scratch/04-enactments-and-transacts.md) |
| `Fulfillment` | prints, ships, sends the notice | stages and driving, [refactoring 1](../refactoring/01-name-the-process.md), [from-scratch 1](../from-scratch/01-a-journey-and-its-stages.md); durable, [refactoring 4](../refactoring/04-durable.md), [from-scratch 5](../from-scratch/05-durable-runs.md) |
| `PrintRun` | one title at one vendor: submit, poll, report | waiting, [refactoring 5](../refactoring/05-waiting.md), [from-scratch 6](../from-scratch/06-waiting-and-snapshots.md); a held child, [refactoring 7](../refactoring/07-excursions.md), [from-scratch 8](../from-scratch/08-excursions.md); one a title, [chapter 3](03-detachments.md); its version and upcast, [chapter 12](12-changing-a-journey-with-runs-in-flight.md) |
| `PrintTally` | counts the titles reported printed | mail, [chapter 5](05-mail.md) |
| `Shipment` | weighs the parcel, buys the label | [chapter 13](13-decomposition.md); the weighing, [chapter 12](12-changing-a-journey-with-runs-in-flight.md) |
| `LabelPurchase` | one purchase, retried under a guide | [chapter 2](02-guides.md) |
| `Smallpress::RetryOnGuide` | the guide behind `retry_on:` | [chapter 2](02-guides.md) |
| `Cancellation` | ends an order's runs, refunds, voids, tells the customer | [refactoring 8](../refactoring/08-cancellation.md), [from-scratch 9](../from-scratch/09-a-second-journey.md) |
| `AccountClosure` | ends every run of a customer's orders | this chapter |
| `Smallpress::Journeying`, `Smallpress::OrderJourney` | what every journey of the app has | [refactoring 9](../refactoring/09-tidying-up.md), [from-scratch 10](../from-scratch/10-the-apps-own-module.md); the charter, [chapter 10](10-guardrails-charter-and-sweep.md) |
| The second vendor, and what `print` does with a child's trouble | `PerfectBoundPress`, `answer`, `send_elsewhere`, `sit_out` | [chapter 1](01-condition-handling.md) |
| `bin/fulfill` | an order fulfilled in one process, under another outfit | [chapter 4](04-outfits-and-concurrency.md) |
| `StatusFeed`, `LogTelemetry` | listeners: the order's feed, and telemetry to the log | [chapter 7](07-listeners-and-telemetry.md) |
| `.rubocop.yml` | the seven `Journey/*` cops | [chapter 8](08-guardrails-the-cops.md) |
| `config/initializers/journeys.rb` | havens, the launch strategy, the posture, the job's retries | diagnostics, [chapter 9](09-guardrails-diagnostics.md); retries of a `StoreError`, [chapter 11](11-faults-and-crashes-in-specs.md) |
| The specs' sweep | every stage walked, every edge opened | [chapter 10](10-guardrails-charter-and-sweep.md) |
| Faults, crashes and refused writes in the specs | one charge and one label, whatever fails | [chapter 11](11-faults-and-crashes-in-specs.md) |
| `spec/support/stored_runs.rb` | rows as earlier code wrote them | [chapter 12](12-changing-a-journey-with-runs-in-flight.md) |
| `RunArchive`, `runs:archive` | deletes the rows of runs long over | this chapter |
| `PlaceOrder`, `PackingScale`, the models, the mailer | plain objects | [chapter 13](13-decomposition.md#what-stays-a-plain-object) |

```mermaid
flowchart LR
    PO[PlaceOrder] --> CO[Checkout]
    CO -- relay --> FU[Fulfillment]
    FU -- "detach, one a title" --> PR[PrintRun]
    PR -- "mail: Printed" --> PT[PrintTally]
    FU -- detach --> PT
    FU -- "excurse, held" --> SH[Shipment]
    SH -- "excurse, retry_on" --> LP[LabelPurchase]
    FU -- "a failure it calls off" --> CA[Cancellation]
    OC[OrdersController] -- cancel --> CA
    CA -- "abandon!(:cancelled)" --> CO
    CA -- "abandon!(:cancelled)" --> FU
    AC[AccountClosure] -- "abandon!(:account_closed)" --> CO
    AC -- "abandon!(:account_closed)" --> FU
    AC -- start --> CA
    RA[RunArchive] -. "rows of runs long over" .-> CO
    RA -.-> FU
    RA -.-> CA
    RA -.-> AC
```

<!-- diagram: map of the finished app : a map in the style of a trail map with four durable journeys drawn as named trails (Checkout, Fulfillment, Cancellation, AccountClosure), each with its stages as stops in order; Checkout's last stop joins the trailhead of Fulfillment with an arrow marked "relay"; off Fulfillment's print stop, one loop trail per title (PrintRun: submit, await_print, report) and a small hut (PrintTally) that each loop sends a letter to; off its ship stop a loop trail (Shipment: weigh, buy_label) with a smaller loop (LabelPurchase) off buy_label; Cancellation and AccountClosure drawn as rescue routes that cut across to the other trails with "abandon!" barriers; the providers (PaymentGateway, PrintVendor, PerfectBoundPress, PackingScale, ShippingCarrier, OrderMailer) drawn as buildings beside the stops that call them; a legend keying each trail to the chapter that built it -->

## State of the app

- `AccountClosure` is new, with the stages `close`, `end_runs` and
  `cancel_orders`. It is durable, with the table `account_closures`.
- `Customer` has `closed_at` and `close`. An order of a closed account is
  not valid.
- `Checkout#cancel` and `Fulfillment#cancel` take a reason, `:cancelled`
  when none is given.
- `Smallpress::OrderJourney` gives each order journey the class methods
  `order_ids_in_flight` and `order_ids_abandoned`.
- `RunArchive.sweep` and the task `runs:archive` delete the rows of runs
  that ended before a time.
- The order page reads the order when its runs' rows are gone, and the
  cancel action does nothing for such an order.
- Specs: 333 examples.
