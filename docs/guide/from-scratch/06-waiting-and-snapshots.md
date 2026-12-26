# 6. Waiting and snapshots

This chapter sends a paid order to the print vendor and waits for the zines.
`Fulfillment` gains two stages. `send_to_printer` submits the job and keeps the
vendor's job id in an instance variable, which the run must not lose between
one process and the next; the chapter makes it a snapshot member.
`await_print` asks the vendor for the job's status every 30 seconds until it
is done. Between asks the run waits in its row, and a job wakes it. A rejected
print job is a declared failure, a job that takes more than two hours is
another, and an unavailable vendor is a snag.

## Two stages

The stages are written first with what the earlier chapters have: a
`transact` with a key, needs asked by instance, a companion, a `fail_on`, and
instance variables.

```ruby
class Fulfillment
  include Journeys::Journey::Durable

  POLL_INTERVAL = 30.seconds
  PRINT_ALLOWANCE = 2.hours

  field :order_id, required: true

  fail_on PaymentGateway::CardDeclined, reason: :card_declined
  fail_on PrintVendor::Rejected, reason: :print_rejected
  # ...
  stage def send_to_printer
    order = self.order
    submit_print_job(order_id:, order_reference: order.reference, items: order.print_items, idempotency_key: order.reference)
    @print_job_id = need(:print_job_id, order.reference)
    @print_requested_at = Time.current
  end

  stage def await_print
    wait for: POLL_INTERVAL

    case need(:print_status, @print_job_id)
    when :done then nil
    when :rejected then fail!(:print_rejected)
    else check_again
    end
  end

  def check_again
    fail!(:print_overdue) if Time.current - @print_requested_at > PRINT_ALLOWANCE
    stage :await_print
  end

  need(:order) { orders.find(order_id) }
  need(:charge_id) { |idempotency_key| gateway.find_charge(idempotency_key) }
  need(:print_job_id) { |idempotency_key| print_vendor.find_job(idempotency_key) }
  need(:print_status) { |print_job_id| print_vendor.status(print_job_id) }

  companion(:orders) { Order }
  companion(:gateway) { PaymentGateway }
  companion(:mailer) { OrderMailer }
  companion(:print_vendor) { PrintVendor }
  # ...
  docket unique_by: :order_id, to: Symbol
  transact def submit_print_job!(order_id:, order_reference:, items:, idempotency_key:)
    print_vendor.submit(order_reference:, items:, idempotency_key:).then { :submitted }
  end
```

Two things in this listing do not hold up, and the chapter repairs each: the
instance variables, in the section on snapshot members, and `Time.current`,
in the section on the time. `wait for:` and `stage :await_print` are new, and
the section on waiting explains them.

The itinerary is `embark`, `charge`, `confirm`, `send_to_printer`,
`await_print`, `arrive`. `check_again` has no `stage` in front of it. It is a
private method that `await_print` calls, and it is not in the itinerary.

```mermaid
flowchart LR
    embark([embark]) --> charge --> confirm --> send_to_printer --> await_print --> arrive([arrive]) --> finished(((finished)))
    await_print -- "not done: wait 30 s" --> await_print
    charge -. CardDeclined .-> failed(((failed)))
    send_to_printer -. Rejected .-> failed
    await_print -. "rejected, overdue" .-> failed
```

## Submitting the job

`send_to_printer` has the shape of `charge`.

- `submit_print_job` is a `transact`. It sends the order's reference as the
  idempotency key and answers `:submitted`.
- `need(:print_job_id, order.reference)` reads the vendor's id for that job
  back from the vendor, by the same key.
- The stage keeps the id and the time in two instance variables.

The ledger keeps a second drive of the stage from submitting again once the
handover is recorded. The key covers a process that stops between the vendor's
answer and that record. The suite has the second case:

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-06 -->
```ruby
  passthrough :submit_print_job do
    accompany(:print_vendor) { PrintVendor }

    it "submits one job to the vendor" do
      provide print_job_id: job_id, time_print_requested: requested_at

      walk(:send_to_printer)

      expect(PrintVendor::Job.sole).to have_attributes(order_reference: order.reference, idempotency_key: order.reference)
    end

    it "submits one job when the process dies before the stage ends" do
      provide print_job_id: job_id, time_print_requested: requested_at
      retrace(to: :send_to_printer)

      crash_in(:send_to_printer, after: :submit_print_job).resume.continue

      expect(PrintVendor::Job.count).to eq(1)
    end
  end
```

What the vendor prints is a fact about the order, so the model states it.

<!-- snippet: examples/smallpress-greenfield/app/models/order.rb @ scratch-06 -->
```ruby
  def print_items
    line_items.map { |item| { title: item.zine.title, page_count: item.zine.page_count, quantity: item.quantity } }
  end
```

## Snapshot members

`send_to_printer` learns the job id. `await_print` asks the vendor about that
job, in another process, 30 seconds or two hours later. The id has to cross
from one to the other.

### An instance variable does not cross a `find`

With the class as listed, a job drives the run through `send_to_printer` and
stops on the wait. The next job loads the run from its row.

```ruby
run = Fulfillment.find(id)
run.instance_variable_get(:@print_job_id)  # => nil
run.traverse(wait: false)
# Journeys::Journey::UnaddressableNeed: Need.coerce: an instance may not be nil; omit it for the bare name
```

The variable was set on an object in a process that has ended. `find` builds a
new object from the row, and the row has no place for the id.
`need(:print_status, nil)` is refused, so the stage stops and does not ask the
vendor about nothing.

### The bench reports it

The job says nothing until the stage that reads the variable runs, in a later
process. The test bench says so when the stage that assigns it ends. An
example that walks `send_to_printer` with the class as listed stops there:

```ruby
it "submits the order's zines to the print vendor, under the order's reference" do
  provide submit_print_job: :submitted, print_job_id: "pj_123"

  run = walk(:send_to_printer, expect: :await_print)
  # ...
end
```

```
Journeys::Journey::Diagnostics::Complaint:
  Fulfillment left :send_to_printer holding @print_requested_at, which is no field and no snapshot member, so a reload of this run loses it. Declare `snapshot :print_requested_at`, or `snapshot print_requested_at: { persist: false }` for a value a stage can build again
```

The complaint comes from a diagnostic named `unheld_state`. A stored run
reaches its next process as its fields and its snapshot members, and as
nothing else. A value kept anywhere else is there in a spec, which drives one
object, and gone under a job, so the gem cannot promise that a later stage
reads it. At each stage boundary of a durable run the diagnostic looks for an
instance variable that holds a value and is neither a field nor a member. The
bench raises what it finds. The app sets no posture for diagnostics at this
tag, and its jobs run as shown above.
[Chapter 9 of the advanced part](../advanced/09-guardrails-diagnostics.md)
covers the diagnostics and turns them on for the app.

The complaint names the time and not the job id. A need can keep its answer
in an instance variable of its own name, as `need(:@order)` does in chapter
3. The diagnostic takes a variable that has the name of a need for that
need's answer, which the journey can ask for again, and passes over it.
`@print_job_id` has the name of the need `print_job_id`. Nothing reports it,
and the `nil` after `find` is the only sign. Both variables are declared here, the job id first.

### `snapshot` names a variable to keep

`snapshot` names an instance variable that the row must hold.

```ruby
snapshot :print_job_id
```

- The member is the instance variable of that name, `@print_job_id`. Stages
  assign it and read it as before.
- The run's table has a `TEXT` column of that name.
- At each stage boundary the haven writes the member's value to the column, as
  JSON. `find` reads it back and sets the variable before any stage runs.
- An instance variable that is not declared is not saved. After a `find` it is
  `nil`.
- When the run finishes or fails, the haven clears the member columns. A
  member exists so that the run can resume, and a run that is over does not
  resume.

A field and a member differ in when they are set. A field is given when the
run is built and does not change. A member is assigned by a stage.

The loaded run now has its job id, and asks the vendor. It snags one line
later, on the other variable, the one the bench named:

```ruby
run = Fulfillment.find(id)
run.instance_variable_get(:@print_job_id)  # => "pj_c444ad4353af"
run.traverse(wait: false)
run.error  # => #<TypeError: can't convert NilClass into an exact number>
```

The example on the bench still stops on the same complaint.

### A member that is not JSON

A member holds what JSON holds: a string, a number, `true`, `false`, `nil`,
or an array or hash of those. `@print_job_id` is a string and needs nothing
more. `@print_requested_at` is a `Time`, and JSON has no time. Declared in the
same way, it is written as text and comes back as text:

```ruby
snapshot :print_job_id, :print_requested_at
```

With both variables declared the diagnostic is quiet, and the example on the
bench passes. The bench drives one object and does not read the member back
from a row. The loaded run does:

```ruby
run = Fulfillment.find(id)
run.instance_variable_get(:@print_requested_at)  # => "2026-12-25T21:20:37.237Z"
run.traverse(wait: false)
run.error  # => #<TypeError: can't convert String into an exact number>
```

A member of some other class says how it is written and how it is read.

```ruby
snapshot :print_job_id, print_requested_at: {
  capture: ->(time) { time&.iso8601 },
  restore: ->(text) { text && Time.iso8601(text) }
}
```

`capture` turns the value into JSON data at a boundary. `restore` turns the
data back. Both receive `nil` for a member that is not yet set. With this
declaration the loaded run holds a `Time`, and `check_again` subtracts it.

A time is a common member, and the gem has this pair in stock, to the
nanosecond. A member that names the class `Time` uses it.

<!-- snippet: examples/smallpress-greenfield/app/journeys/fulfillment.rb @ scratch-06 -->
```ruby
  snapshot :print_job_id, print_requested_at: Time
```

A member may also name a class that knows how to convert itself; chapter 8
uses that form for a journey held as a member. A class with neither is
written with `capture` and `restore`, as a paper stock would be:

```ruby
snapshot paper: {
  capture: ->(paper) { paper&.code },
  restore: ->(code) { code && Paper.find_by!(code:) }
}
```

A member that must not reach the database is declared
`snapshot card_number: { persist: false }`. It is kept while the run is in
memory and is `nil` after a `find`. A stage that reads such a member checks
for that and goes back to the stage that derives it:

```ruby
stage def use_it
  return stage :derive_it if @card_number.nil?
  # ...
end
```

This is the second declaration the complaint offers. A `persist: false`
member is a value the journey says a stage can build again, and
`unheld_state` accepts it.

`Fulfillment` has no such member. It holds ids, and reads everything else
again through needs.

With the `snapshot` line removed from the class at this chapter's tag, the
suite reads:

```
91 examples, 27 failures
```

Twenty-three are bench examples, and each stops on the complaint about
`@print_requested_at`. The other four go through the table: three in the
model group and one request spec. With `print_job_id` alone taken out of the
line, the bench is quiet, and those four are the only failures.

The migration adds a column for each member.

<!-- snippet: examples/smallpress-greenfield/db/migrate/20260301000001_add_print_job_to_fulfillments.rb @ scratch-06 -->
```ruby
class AddPrintJobToFulfillments < ActiveRecord::Migration[8.1]
  def change
    add_column :fulfillments, :print_job_id, :text
    add_column :fulfillments, :print_requested_at, :text
  end
end
```

The job id and the time belong to the run, so the run's table holds them, and
`orders` holds the order. Nothing counts polls: the journey compares two
times.

```mermaid
classDiagram
    class orders {
        id
        customer_id
        card_token
        total_cents
        payment_charge_id
        paid_at
        print_vendor
    }
    class fulfillments {
        id
        order_id : field
        stage
        log
        enacted
        failed
        abandonment_reason
        wake_at
        print_job_id : member
        print_requested_at : member
    }
    orders "1" <-- "0..1" fulfillments : order_id
```

## Two readings of the time

### `Time.current` in a stage

The listing reads the clock twice: once in `send_to_printer`, to note when the
job was requested, and once in `check_again`, to see how long ago that was.
Each is a read of the world, like `Order.find` in chapter 3, and a spec cannot
answer it. The example that must show a job overdue after two hours has no
way to say that two hours have passed. It starts from a run that waits on
`await_print`, a place the group's travelog names
`:waiting_for_the_printer`, and moves the bench's clock past the wait with
`elapse`; the section on the specs shows both.

```ruby
it "fails when printing takes more than two hours" do
  retrace(to: :waiting_for_the_printer)
  elapse 30
  provide(:print_status, "pj_123") { :printing }

  run = continue(expect: be_failed)

  expect(run.error).to eq(:print_overdue)
end
```

```
Journeys::Journey::TestBench::ExpectationFailed:
  continue(expect: be failed — expected `#<Fulfillment id: 1, stage: :await_print>.failed?` to be truthy, got false) was not met; at :await_print
```

### Each reading gets a name

Each read becomes a need, where it is used, as the order did.

```ruby
stage def send_to_printer
  # ...
  @print_requested_at = need(:time_print_requested) { Time.current }
end
# ...
def check_again
  fail!(:print_overdue) if need(:time_print_checked) { Time.current } - @print_requested_at > PRINT_ALLOWANCE
  stage :await_print
end
```

The example adds one line and passes:

```ruby
provide(:time_print_checked) { requested_at + 2.hours + 1.second }
```

The two readings have two names because they are two facts. A spec that
provides `time_print_checked` moves one reading and leaves the other alone.
With one need, `now`, asked in both places, the spec would move both.

### The names move to the class

Each need has one reader, so chapter 3's reason to move it up does not apply.
The reason here is the block. Both needs say `Time.current`, and so will every
later reading of the time. What the app means by the present time should be
written once.

```ruby
need(:now) { Time.current }
need(:time_print_requested, default_of: :now)
need(:time_print_checked, default_of: :now)
```

`need(:time_print_requested, default_of: :now)` is
`need(:time_print_requested) { Time.current }` with the block borrowed from
`:now`. A journey does not ask `:now` directly; it asks for a reading by its
purpose.

A need declared on the class is also a method of its name, so the stage
writes `time_print_requested` where it wrote
`need(:time_print_requested) { Time.current }`.

`need(:print_status, @print_job_id)` is asked by instance, as `:charge_id` is
in chapter 4. The instance is part of the question. An instance of `nil` is
refused with `UnaddressableNeed`, as the first run of this chapter showed.

## The journey

With the members and the readings of the time declared, the class is the one
at the tag.

<!-- snippet: examples/smallpress-greenfield/app/journeys/fulfillment.rb @ scratch-06 -->
```ruby
class Fulfillment
  include Journeys::Journey::Durable

  POLL_INTERVAL = 30.seconds
  PRINT_ALLOWANCE = 2.hours

  field :order_id, required: true

  snapshot :print_job_id, print_requested_at: Time

  fail_on PaymentGateway::CardDeclined, reason: :card_declined
  fail_on PrintVendor::Rejected, reason: :print_rejected
  # ...
  stage def send_to_printer
    order = self.order
    submit_print_job(order_id:, order_reference: order.reference, items: order.print_items, idempotency_key: order.reference)
    @print_job_id = need(:print_job_id, order.reference)
    @print_requested_at = time_print_requested
  end

  stage def await_print
    wait for: POLL_INTERVAL

    case need(:print_status, @print_job_id)
    when :done then nil
    when :rejected then fail!(:print_rejected)
    else check_again
    end
  end

  def check_again
    fail!(:print_overdue) if time_print_checked - @print_requested_at > PRINT_ALLOWANCE
    stage :await_print
  end

  need(:order) { orders.find(order_id) }
  need(:charge_id) { |idempotency_key| gateway.find_charge(idempotency_key) }
  need(:print_job_id) { |idempotency_key| print_vendor.find_job(idempotency_key) }
  need(:print_status) { |print_job_id| print_vendor.status(print_job_id) }

  need(:now) { Time.current }
  need(:time_print_requested, default_of: :now)
  need(:time_print_checked, default_of: :now)

  companion(:orders) { Order }
  companion(:gateway) { PaymentGateway }
  companion(:mailer) { OrderMailer }
  companion(:print_vendor) { PrintVendor }
  # ...
  docket unique_by: :order_id, to: Symbol
  transact def submit_print_job!(order_id:, order_reference:, items:, idempotency_key:)
    print_vendor.submit(order_reference:, items:, idempotency_key:).then { :submitted }
  end
```

## Waiting

```ruby
stage def await_print
  wait for: POLL_INTERVAL
  # ...
end
```

`wait for: 30.seconds` has two results.

- The first time the stage reaches it, the wait is not due. The stage stops
  there. The run is **waiting**: it stands on `await_print`, with no error,
  and its row holds the time at which it should be driven again.
- When the stage is entered again after that time, the wait is due, and `wait`
  returns. The stage goes on to the next line.

A waiting stage is run again from its first line, as a snagged stage is.
Everything above the `wait` runs twice, so the `wait` comes first.

`wait until: time` waits for an absolute time in the same way.

A waiting run is not snagged, not failed and not over.

| Predicate | Waiting | Snagged |
|---|---|---|
| `waiting?` | true | false |
| `error?` | false | true |
| `over?` | false | false |

`waiting_on` returns the wait, which answers `wake_at`.

```
>> run = Fulfillment.for_order(order)
=> #<Fulfillment id: 1, stage: :await_print>
>> run.waiting?
=> true
>> run.waiting_on.wake_at
=> 2026-03-01 09:00:30 UTC
```

### The anchor

`wait for:` is relative, and the stage runs more than once. The 30 seconds are
counted from the first time the stage stopped on the wait. That time is stored
in the row as `wake_at`. When the stage is entered again and states the same
wait, the stored time is used. A run that is driven early, by a job delivered
twice or a person at a console, stops on the same `wake_at`; the wait does not
start again.

The anchor lasts until the stage ends. A stage that returns, snags or fails
clears it, and the next `wait` in that stage counts from the new time.

### The loop

When the vendor is not done, the stage ends with `stage :await_print`.

`stage :name`, called inside a stage, sets the stage the run moves to when
this one returns. The run usually moves to the next stage in the itinerary;
a redirect names another. Here the stage names itself. The stage returns, the
boundary is written, the anchor is cleared, and the run stands on
`await_print` again. Entered once more, the stage reaches `wait` with no
anchor and waits another 30 seconds.

One turn of the loop is two entries of the stage: one that stops on the wait,
and one, 30 seconds later, that passes the wait, asks the vendor, and
redirects.

```mermaid
stateDiagram-v2
    [*] --> entered: send_to_printer returns
    entered --> waiting: wait for 30 s, not due
    waiting --> asked: driven at wake_at, the wait is due
    asked --> entered: printing or queued, stage await_print
    asked --> snagged: PrintVendor Unavailable
    snagged --> entered: driven again
    asked --> failed: rejected, or two hours have passed
    asked --> at_arrive: done
    at_arrive --> [*]
    failed --> [*]

    note right of waiting
        the row holds stage await_print,
        wake_at, and the two members
    end note
```

![Timeline: the run waits in its row in 30 second stretches, and a job wakes it at each wake_at](../diagrams/timeline-polling-the-printer.svg)

### A diversion

The same loop can be written with the wait in a stage of its own.

```ruby
stage def await_print
  case need(:print_status, @print_job_id)
  when :done then nil
  when :rejected then fail!(:print_rejected)
  else stage :pause
  end
end

diversion def pause
  wait for: POLL_INTERVAL
  stage :await_print
end
```

`diversion def` declares a stage that is not in the itinerary. A run reaches it
only by a redirect. This form asks the vendor at once and waits afterwards.
The form `Fulfillment` uses waits first, because a job submitted a moment ago
is not done.

### Who wakes the run

A wait does not hold a worker. `Journeys::JourneyJob` drives the run with
`traverse(wait: false)`, which returns when the run stops on a wait. The job
then reads the run's `wake_at` and enqueues itself for that time.

<!-- snippet: lib/journeys/active_job.rb -->
```ruby
def settle(run)
  return book(run) if run.journey_waiting?

  run.journey_raise_error if run.journey_snagged?
end

def book(run)
  wake_at = run.journey_wait.wake_at
  self.class.set(wait_until: wake_at).perform_later(run.class.name, run.id) if wake_at
end
```

The part of the gem that decides what to do about a wait is the concierge.
Under a job it books a later job. With no job, `traverse` on a waiting run
sleeps until the wait is due and goes on, which is what a script or a console
session wants. On the test bench it does neither: a wait is due when the
spec's clock says so.

```mermaid
sequenceDiagram
    participant Q as job queue
    participant J as JourneyJob
    participant R as fulfillments row
    participant F as Fulfillment
    participant V as PrintVendor

    Q->>J: perform
    J->>R: find
    J->>F: traverse(wait: false)
    Note over F: charge, confirm
    F->>V: send_to_printer: submit, key SP-000001
    F->>V: find_job(SP-000001)
    V-->>F: pj_437910c37834
    F->>R: boundary: print_job_id pj_437910c37834
    Note over F: await_print: wait for 30 s
    F->>R: waiting, wake_at 09:00:30
    J->>Q: JourneyJob at 09:00:30

    Q->>J: perform, at 09:00:30
    J->>R: find: print_job_id pj_437910c37834
    J->>F: traverse(wait: false)
    F->>V: status(pj_437910c37834)
    V-->>F: queued
    F->>R: boundary: stage await_print
    Note over F: await_print: wait for 30 s
    F->>R: waiting, wake_at 09:01:00
    J->>Q: JourneyJob at 09:01:00

    Q->>J: perform, at 09:20:00
    J->>R: find
    J->>F: traverse(wait: false)
    F->>V: status(pj_437910c37834)
    V-->>F: done
    F->>R: finished
```

The row of a waiting run, as the first job leaves it:

| Column | Value |
|---|---|
| `stage` | `await_print` |
| `log` | `["embark", "charge", "confirm", "send_to_printer"]` |
| `wake_at` | `2026-03-01 09:00:30` |
| `wake_key`, `wake_description` | `after 30s` |
| `print_job_id` | `"pj_437910c37834"` |
| `print_requested_at` | `"2026-03-01T09:00:00.000000000Z"` |

After one turn of the loop the log ends `"send_to_printer", "await_print"`,
the stage is still `await_print`, and `wake_at` is 30 seconds after that turn.
When the run finishes, `stage` is `finished`, `wake_at` is `NULL`, and both
member columns are `NULL`.

## Rejected, overdue, unavailable

The vendor rejects a job in two ways, and the journey declares both.

```ruby
fail_on PrintVendor::Rejected, reason: :print_rejected    # raised when the job is submitted
when :rejected then fail!(:print_rejected)                # reported when the job is polled
```

`fail!(reason)` ends the run as failed from inside a stage. `fail_on` does the
same for an error that some call raises. Either way the run is over after one
attempt, and its row says `print_rejected`.

A job that is still not done two hours after it was submitted fails the run as
`:print_overdue`.

`PrintVendor::Unavailable` is not declared, so it is a snag. `JourneyJob`
raises it, and the queue retries the job. A snag in `await_print` ends the
stage, so the retry waits another 30 seconds before it asks again.

| The vendor | The run | The job |
|---|---|---|
| raises `Rejected` on submit | failed, `print_rejected` | not retried |
| answers `:rejected` to a poll | failed, `print_rejected` | not retried |
| answers `:queued` or `:printing` for two hours | failed, `print_overdue` | not retried |
| raises `Unavailable` | snagged | retried |

A run that fails as `print_rejected` or `print_overdue` has charged the card.
The page says that the order failed, and the money is not returned. Chapter 9
returns it.

## The status page

<!-- snippet: examples/smallpress-greenfield/app/controllers/orders_controller.rb @ scratch-06 -->
```ruby
  FAILURES = {
    card_declined: "The card was declined",
    print_rejected: "The print vendor rejected the job",
    print_overdue: "Printing took too long"
  }.freeze
  # ...
  def status_message(fulfillment)
    if fulfillment.failed? then failure_message(fulfillment.error)
    elsif fulfillment.past?(:await_print) then "Your zines are printed and waiting for a shipping label."
    elsif fulfillment.past?(:send_to_printer) then "Your zines are being printed."
    elsif fulfillment.past?(:charge) then "Payment received. We are sending your zines to the printer."
    else "We are processing your payment."
    end
  end
```

Each new stage is one more question to the run. The page asks about the later
stages first, since a run past `await_print` is also past `charge`.

<!-- snippet: examples/smallpress-greenfield/spec/requests/orders_spec.rb @ scratch-06 -->
```ruby
  describe "GET /orders/:id" do
    it "describes where the fulfillment stands" do
      post orders_path, params: { order: { customer_id: customer.id, card_token: "tok_visa", quantities: { zine.id => 2 } } }
      order = Order.last
      work_off_due_jobs
      get order_path(order)
      expect(response.body).to include("Your zines are being printed.")

      travel PrintVendor.turnaround + 1.minute
      work_off_due_jobs
      get order_path(order)
      expect(response.body).to include("Your zines are printed and waiting for a shipping label.")
    end
  end
```

## The specs

### The travelog, with a wait in it

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-06 -->
```ruby
  let(:requested_at) { Time.utc(2026, 3, 1, 9, 0) }
  let(:job_id) { "pj_123" }
  let(:print_items) { [ { title: "Moss Atlas", page_count: 24, quantity: 2 } ] }

  travelog :default do
    traverse to: :charge
    provide charge_card: :charged, charge_id: "ch_123"
    traverse to: :send_to_printer
    provide submit_print_job: :submitted, print_job_id: job_id, time_print_requested: requested_at
    traverse to: :await_print
    continue
    checkpoint :waiting_for_the_printer
    elapse 30
    provide print_status: :done
    traverse
  end
```

Each bench example has its own clock, and `elapse` is the only thing that
moves it. A wait is due when that clock passes its `wake_at`. Nothing sleeps.

The travelog drives to `await_print` and runs it once with `continue`, which
stops on the wait. `checkpoint :waiting_for_the_printer` names that position.
A stage name says where a run stands; a checkpoint says more, here that the
run stands on `await_print` and is waiting. `retrace(to:)` accepts either.
The travelog then moves the clock 30 seconds, lays down the vendor's answer,
and drives to the end.

The time the job was requested is provided, like any other need.

### Submitting

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-06 -->
```ruby
  it "submits the order's zines to the print vendor, under the order's reference" do
    provide submit_print_job: :submitted, print_job_id: job_id, time_print_requested: requested_at

    run = walk(:send_to_printer, expect: :await_print)

    expect(run).to have_enacted(:submit_print_job)
      .with(order_id: order.id, order_reference: order.reference, items: print_items, idempotency_key: order.reference)
  end

  it "fails when the vendor rejects the job" do
    provide(:submit_print_job) { raise PrintVendor::Rejected }

    run = walk(:send_to_printer, expect: be_failed)

    expect(run.error).to eq(:print_rejected)
  end
```

### Waiting

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-06 -->
```ruby
  describe "waiting for the printer" do
    it "waits 30 seconds before it asks the vendor" do
      run = walk(:await_print, expect: be_waiting)

      expect(run.waiting_on.wake_at).to eq(clock.now + 30)
    end

    it "asks about the job that was submitted, and waits again while it prints" do
      retrace(to: :waiting_for_the_printer)
      elapse 30
      provide(:print_status, "pj_123") { :printing }
      provide(:time_print_checked) { requested_at + 30 }

      continue(expect: :await_print)
      run = continue(expect: be_waiting)

      expect(run.waiting_on.wake_at).to eq(clock.now + 30)
    end

    it "moves on when the vendor is done" do
      retrace(to: :waiting_for_the_printer)
      elapse 30
      provide(:print_status, "pj_123") { :done }

      continue(expect: :arrive)
    end

    it "fails when the vendor rejects the job after taking it" do
      retrace(to: :waiting_for_the_printer)
      elapse 30
      provide(:print_status, "pj_123") { :rejected }

      run = continue(expect: be_failed)

      expect(run.error).to eq(:print_rejected)
    end

    it "fails when printing takes more than two hours" do
      retrace(to: :waiting_for_the_printer)
      elapse 30
      provide(:print_status, "pj_123") { :printing }
      provide(:time_print_checked) { requested_at + 2.hours + 1.second }

      run = continue(expect: be_failed)

      expect(run.error).to eq(:print_overdue)
    end

    it "snags when the vendor does not answer, and asks again when driven again" do
      retrace(to: :waiting_for_the_printer)
      elapse 30
      fail_at(:print_status, with: PrintVendor::Unavailable, once: true)
      provide(:print_status, "pj_123") { :done }

      continue(expect: be_snagged)
      continue(expect: be_waiting)
      elapse 30
      continue(expect: :arrive)
    end
  end
```

`walk(:await_print, expect: be_waiting)` and `continue(expect: be_waiting)`
state that a stage must end waiting. `continue(expect: :await_print)` states
that it must end by moving to the named stage, which here is the stage itself.

`provide(:print_status, "pj_123") { :printing }` answers the need for one
instance. The examples provide the status of job `pj_123` and of no other. If
the stage asked about a different job, the provision would go unread, the ask
would go unanswered, and the example would fail for both reasons. The examples
therefore check that the id `send_to_printer` stored is the id `await_print`
asks with.

The second example shows the loop in its two entries: the first `continue`
passes the wait, asks, and redirects; the second stops on a new wait, 30
seconds from the clock's new time.

The two-hour limit is one provided time. The example does not run 240 polls.

### Through the real vendor

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-06 -->
```ruby
  passthrough :print_job_id do
    accompany(:print_vendor) { PrintVendor }

    let!(:job_id) { PrintVendor.submit(order_reference: order.reference, items: print_items, idempotency_key: order.reference) }

    it "reads the job id back from the vendor and asks about that job" do
      provide submit_print_job: :submitted, time_print_requested: requested_at
      walk(:send_to_printer)
      continue(expect: be_waiting)
      elapse 30
      provide(:print_status, job_id) { :done }

      continue(expect: :arrive)
    end
  end

  passthrough :print_status do
    accompany(:print_vendor) { PrintVendor }

    let(:job_id) { PrintVendor.submit(order_reference: order.reference, items: print_items) }

    before { PrintVendor::Job.find_by!(reference: job_id).update!(created_at: 1.day.ago) }

    it "asks the vendor about the job" do
      retrace(to: :waiting_for_the_printer)
      elapse 30

      continue(expect: :arrive)
    end
  end
```

Each group lets one name through to the simulated vendor. The first runs the
default of `:print_job_id` and provides the status for the id the vendor gave.
The second runs the default of `:print_status` against a job old enough to be
done.

### The model group

The examples that need real time and real rows are in the model group. They
freeze or move the process clock, which a bench example may not do.

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-06 -->
```ruby
  it "charges, submits the print job, and waits for the printer" do
    freeze_time do
      run = launch

      work_off_due_jobs

      expect(stored_run).to be_waiting
      expect(stored_run).to be_at_await_print
      expect(row).to have_attributes(print_job_id: PrintVendor::Job.sole.reference.to_json, wake_at: 30.seconds.from_now)
      expect(Journeys::JourneyJob).to have_been_enqueued.with("Fulfillment", run.id).at(30.seconds.from_now)
    end
  end

  it "asks the vendor every 30 seconds, about the same job, until it is done" do
    launch
    work_off_due_jobs

    3.times do
      travel 31.seconds
      work_off_due_jobs
      expect(stored_run).to be_waiting
    end

    travel PrintVendor.turnaround
    work_off_due_jobs

    expect(stored_run).to be_succeeded
    expect(PrintVendor::Job.count).to eq(1)
    expect(row.print_job_id).to be_nil
  end
```

The second example loads the run from its row five times, in five jobs, and
one print job exists at the end. The member column is empty once the run has
finished.

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-06 -->
```ruby
  context "when the vendor rejects the job" do
    let(:zine) { create_zine(title: "Misprint", page_count: 10) }

    it "ends failed after one attempt" do
      launch

      work_off_due_jobs

      expect(stored_run).to be_failed
      expect(stored_run.error).to eq(:print_rejected)
      expect(enqueued_jobs).to be_empty
    end
  end
  # ...
  context "when the vendor is unavailable" do
    it "snags, is retried, and submits one job" do
      PrintVendor.simulate_outage(calls: 1)
      launch

      perform_enqueued_jobs
      expect(stored_run).to be_snagged
      expect(stored_run).to be_at_send_to_printer

      perform_enqueued_jobs
      expect(stored_run).to be_waiting
      expect(PrintVendor::Job.count).to eq(1)
    end
  end
```

## State of the app

- Journeys: `Fulfillment`. Stages `charge`, `confirm`, `send_to_printer`,
  `await_print`. Snapshot members `print_job_id` and `print_requested_at`.
  Fails as `card_declined`, `print_rejected` or `print_overdue`. A failed
  print is not refunded.
- A waiting run holds no worker. Its row holds `wake_at`, and
  `Journeys::JourneyJob` is booked for that time.
- Specs: 91 examples.
