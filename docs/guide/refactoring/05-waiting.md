# 5. Waiting

This chapter moves printing into `Fulfillment`. The journey submits the print
job, keeps the vendor's job id in a snapshot member, and asks the vendor for
the job's status every 30 seconds until it is done. Between asks the run waits
in its row, and a job wakes it. The order gets a second reader, and the
needs move from the stages to the class. A rejected print job is a declared
failure. An unavailable vendor is a snag. `SubmitPrintJob`, `CheckPrintJob`
and their two jobs are deleted, and four columns leave `orders`.

## What is replaced

Two services and two jobs carry out printing. `SubmitPrintJob` sends the job
and schedules the first poll.

<!-- snippet: examples/smallpress/app/services/submit_print_job.rb @ refactor-04 -->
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

`CheckPrintJob` reads the job id back from the order, asks the vendor, and
either schedules itself again, moves on, or fails the order.

<!-- snippet: examples/smallpress/app/services/check_print_job.rb @ refactor-04 -->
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
  def keep_waiting
    return fail_order("Printing took too long") if order.print_poll_attempts >= MAX_POLL_ATTEMPTS

    order.increment!(:print_poll_attempts)
    PollPrintJobJob.set(wait: PollPrintJobJob::INTERVAL).perform_later(order.id)
  end
```

The loop is two classes that enqueue each other through a job. What the loop
remembers between turns is three columns of `orders`: `print_job_id`,
`print_requested_at` and `print_poll_attempts`.

## A first draft

The stages are written first with the forms of the earlier chapters and plain
Ruby. Each need is written in the stage that asks it, as in chapter 4. Two
values pass from one stage to a later one in instance variables, and the time
is read with `Time.current`.

```ruby
POLL_INTERVAL = 30.seconds
PRINT_ALLOWANCE = 2.hours

fail_on PaymentGateway::CardDeclined, reason: :card_declined
fail_on PrintVendor::Rejected, reason: :print_rejected

stage def send_to_printer
  order = need(:order) { orders.find(order_id) }
  submit_print_job(order_id:, order_reference: order.reference, items: order.print_items, idempotency_key: order.reference)
  @print_job_id = need(:print_job_id, order.reference) { |idempotency_key| print_vendor.find_job(idempotency_key) }
  @print_requested_at = Time.current
  record_printing(order_id:)
  send_confirmation(order_id:)
end

stage def await_print
  wait for: POLL_INTERVAL

  case need(:print_status, @print_job_id) { |print_job_id| print_vendor.status(print_job_id) }
  when :done then nil
  when :rejected then fail!(:print_rejected)
  else check_again
  end
end

stage def send_to_shipping
  record_printed(order_id:)
  request_shipping(order_id:)
end

def check_again
  fail!(:print_overdue) if Time.current - @print_requested_at > PRINT_ALLOWANCE
  stage :await_print
end

companion(:print_vendor) { PrintVendor }
companion(:mailer) { OrderMailer }
companion(:shipping_queue) { ShipOrderJob }

docket unique_by: :order_id, to: Symbol
transact def submit_print_job!(order_id:, order_reference:, items:, idempotency_key:)
  print_vendor.submit(order_reference:, items:, idempotency_key:).then { :submitted }
end

enact def record_printing!(order_id:) = orders.find(order_id).record_printing
enact def record_printed!(order_id:) = orders.find(order_id).record_printed
enact def send_confirmation!(order_id:) = mailer.confirmation(orders.find(order_id)).deliver_later
enact def request_shipping!(order_id:) = shipping_queue.perform_later(order_id)
```

The itinerary is `embark`, `charge`, `send_to_printer`, `await_print`,
`send_to_shipping`, `arrive`. The last declared stage hands the order to
`ShipOrderJob`, as `send_to_printer` handed it to `SubmitPrintJobJob` until
now. Chapter 6 replaces it.

```mermaid
flowchart LR
    embark([embark]) --> charge --> send_to_printer --> await_print --> send_to_shipping --> arrive([arrive]) --> finished(((finished)))
    await_print -- "not done: wait 30 s" --> await_print
    charge -. CardDeclined .-> failed(((failed)))
    send_to_printer -. Rejected .-> failed
    await_print -. "rejected, overdue" .-> failed
```

The draft has two things this chapter explains further on: `wait for:`, and
the redirect `stage :await_print`. It also has four weaknesses, and each is
mended with a declaration. The sections that follow take them in turn. The
class as it stands at the end of the chapter is listed after them.

Driven as one object, in one process, the draft does the work:

```ruby
run = Fulfillment.new(order_id: order.id)
run.traverse(wait: false)
# => #<Fulfillment id: 1, stage: :await_print>
run.waiting?   # => true

# the vendor's turnaround passes
run.traverse(wait: false)
# => #<Fulfillment id: 1, stage: :finished>
order.reload.status
# => "printed"
```

## The needs move to the class

`send_to_printer` is the second stage to read the order, and in the draft it
has its own copy of the default.

```ruby
stage def charge
  order = need(:order) { orders.find(order_id) }
  # ...
end

stage def send_to_printer
  order = need(:order) { orders.find(order_id) }
  # ...
end
```

The two blocks state one fact, how the journey finds its order, in two
places. Two copies can come to differ, and little would say so. A spec that
provides `order` answers both asks, and neither block runs. A `passthrough
:order` example runs the block of the stage it walks: with the copy in
`send_to_printer` changed to find another order, the example that walks
`charge` still passes.

The block is written once, on the class.

```ruby
need(:order) { orders.find(order_id) }
```

At the class level `need` declares the fact and its default, and defines a
private method, `order`, that asks it. A stage calls the method:

```ruby
order = self.order
```

`self.` is there because the stage assigns a local variable of the same name.
The stage takes the value once and uses it several times, since each call of
the method is an ask.

The name has not changed, so an example that provides `order` needs no
change.

A name now has one default. A stage that keeps its own block beside the
declaration is refused on the bench:

```
Journeys::Journey::Diagnostics::Complaint:
  Fulfillment resolved :order from a block in its stage body, shadowing the declaration its own class carries — one name, one default
```

The other three needs have one reader each, and their blocks move as well.
With `order` declared, the class body is the list of what the journey reads
from the world, and a need left in a stage would be missing from the list.
The move also takes the companions out of the stages: `orders`, `gateway` and
`print_vendor` are named only in defaults and in actions.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ refactor-05 -->
```ruby
  stage def charge
    order = self.order
    charge_card(order_id:, amount_cents: order.total_cents, card_token: order.card_token, idempotency_key: order.reference)
    record_payment(order_id:, charge_id: need(:charge_id, order.reference))
  end
  # ...
  need(:order) { orders.find(order_id) }
  need(:charge_id) { |idempotency_key| gateway.find_charge(idempotency_key) }
  need(:print_job_id) { |idempotency_key| print_vendor.find_job(idempotency_key) }
  need(:print_status) { |print_job_id| print_vendor.status(print_job_id) }
```

A declared need with an instance is still asked with `need`:
`need(:charge_id, order.reference)`, and not a bare `charge_id`, because the
ask takes an argument the stage holds. The block on the class receives it.
In the other two stages the asks are `need(:print_job_id, order.reference)`
and `need(:print_status, @print_job_id)`.

## Snapshot members

`send_to_printer` learns the job id. `await_print` asks the vendor about that
job, in another process, 30 seconds or two hours later. The id has to cross.

In the draft it does not. The run that the next job loads has no job id:

```ruby
run = Fulfillment.new(order_id: order.id)
run.traverse(wait: false)

found = Fulfillment.find(run.id)
found.instance_variable_get(:@print_job_id)
# => nil

# 31 seconds pass
found.traverse(wait: false)
# Journeys::Journey::UnaddressableNeed: Need.coerce: an instance may not be nil; omit it for the bare name
```

`find` builds a new object from the row. The row has the run's fields and the
gem's columns. An instance variable that a stage assigned is in neither.

The console says nothing until the stage that reads the variable runs, in a
later process. The test bench says so when the stage that assigns it ends. An
example that walks `send_to_printer` in the draft stops there:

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
tag, and its processes run as the console showed.
[Chapter 9 of the advanced part](../advanced/09-guardrails-diagnostics.md)
covers the diagnostics and turns them on for the app.

The complaint names the time and not the job id. A need can keep its answer
in an instance variable of its own name. The diagnostic takes a variable that
has the name of a need for that need's answer, which the journey can ask for
again, and passes over it. `@print_job_id` has the name of the need
`print_job_id`. Nothing reports it, and the `nil` after `find` is the only
sign. Both variables are declared
here, the job id first.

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

With that line the job id crosses, and the stage gets one line further:

```ruby
found = Fulfillment.find(run.id)
found.instance_variable_get(:@print_job_id)
# => "pj_261d19e2b0af"

# 31 seconds pass
found.traverse(wait: false)
found.snagged?   # => true
found.error
# => #<TypeError: can't convert NilClass into an exact number>
```

The vendor answered `:printing`, `check_again` subtracted
`@print_requested_at` from the time, and that variable is `nil` in the loaded
run. It is the variable the bench named, and the example above still stops
on the same complaint. It is declared too:

```ruby
snapshot :print_job_id, :print_requested_at
```

With both variables declared the diagnostic is quiet, and the example on the
bench passes. The bench drives one object and does not read the member back
from a row. The loaded run does:

```ruby
found.instance_variable_get(:@print_requested_at)
# => "2026-12-25T21:19:21.701Z"

# 31 seconds pass
found.traverse(wait: false)
found.error
# => #<TypeError: can't convert String into an exact number>
```

A member holds what JSON holds: a string, a number, `true`, `false`, `nil`,
or an array or hash of those. `@print_job_id` is a string and needs nothing
more. `@print_requested_at` is a `Time`. JSON has no time, so the value was
written as text and came back as text.

A member whose value is not JSON data says how it is written and how it is
read:

```ruby
snapshot :print_job_id
snapshot print_requested_at: {
  capture: ->(time) { time&.iso8601 },
  restore: ->(text) { text && Time.iso8601(text) }
}
```

`capture` turns the value into JSON data at a boundary. `restore` turns the
data back. Both receive `nil` for a member that is not yet set. With this
declaration the loaded run has a `Time`, and waits again when the vendor is
still printing:

```ruby
found.instance_variable_get(:@print_requested_at)
# => 2026-12-25 21:19:24 UTC

# 31 seconds pass
found.traverse(wait: false)
found.waiting?   # => true
```

Many journeys keep a time, and each would write this pair the same way, so
the gem has one. A member that names the class `Time` is written as ISO 8601
text and parsed when the run is found again:

```ruby
snapshot :print_job_id, print_requested_at: Time
```

A value of a class the gem has no pair for keeps a pair of its own:

```ruby
snapshot paper: {
  capture: ->(paper) { paper&.code },
  restore: ->(code) { code && Paper.find_by!(code:) }
}
```

A member may also name a class that knows how to convert itself, `snapshot
print_run: PrintRun`; chapter 7 uses that form for a journey held as a member.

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

The migration adds a column for each member and removes the columns of
`orders` that the services used.

<!-- snippet: examples/smallpress/db/migrate/20260301000001_move_printing_to_fulfillments.rb @ refactor-05 -->
```ruby
class MovePrintingToFulfillments < ActiveRecord::Migration[8.1]
  def change
    add_column :fulfillments, :print_job_id, :text
    add_column :fulfillments, :print_requested_at, :text

    remove_column :orders, :print_job_id, :string
    remove_column :orders, :print_requested_at, :datetime
    remove_column :orders, :print_poll_attempts, :integer, null: false, default: 0
    remove_column :orders, :failure_reason, :string
  end
end
```

`print_poll_attempts` has no successor. The services counted polls to know
when two hours had passed; the journey compares two times. `failure_reason`
goes because a failed run holds its own reason.

## Submitting the job

`send_to_printer` has the shape that `charge` took in chapter 4.

- `submit_print_job` is a `transact`. It sends the order's reference as the
  idempotency key and answers `:submitted`.
- The need `print_job_id`, asked for the order's reference, reads the vendor's
  id for that job.
- Two `enact`s follow: the order's status, and the confirmation email.

The ledger keeps a second drive of the stage from submitting again once the
handover is recorded. The key covers a process that stops between the vendor's
answer and that record. The suite has the second case:

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ refactor-05 -->
```ruby
    it "submits one job when the process dies before the stage ends" do
      provide print_job_id: "pj_123", time_print_requested: requested_at
      retrace(to: :send_to_printer)

      crash_in(:send_to_printer, after: :submit_print_job).resume.continue

      expect(PrintVendor::Job.count).to eq(1)
    end
```

The confirmation email is a plain `enact` in the draft, and an `enact` is
handed over every time the stage calls it. In the draft the email is the last
line of the stage, so no later line can snag and bring the stage round again.
To see what happens when one can, put the email one line earlier, ahead of
`record_printing`, and make `record_printing` raise once:

```ruby
it "sends one confirmation when a later line of the stage snags" do
  provide submit_print_job: :submitted, print_job_id: "pj_123"
  retrace(to: :send_to_printer)
  fail_at(:record_printing, with: ActiveRecord::ConnectionTimeoutError, once: true)

  continue(expect: be_snagged)
  run = continue(expect: :await_print)

  expect(run).to have_enacted(:send_confirmation).once
end
```

```
expected Fulfillment to have enacted :send_confirmation once, but found 2. Recorded:
  (order_id: 1)
  (order_id: 1)
```

The customer gets two emails. The email must go once for an order, whatever
the stage around it does.

```ruby
docket unique_by: :order_id
enact def send_confirmation!(order_id:) = mailer.confirmation(orders.find(order_id)).deliver_later
```

`unique_by: :order_id` enters the handover in the ledger under the order's
id, and skips a handover the ledger already holds under that id. With the
docket the example passes. This is what the ledger does for a `transact`,
without an answer. `record_printing` has no such option and runs a second
time, which does no harm.

The email goes back to the end of the stage. The docket stays, so that a line
added after it later cannot send a second email.

The print items and the choice of vendor were private methods of
`SubmitPrintJob`. They are facts about an order, so they move to the model.

<!-- snippet: examples/smallpress/app/models/order.rb @ refactor-05 -->
```ruby
  def record_printing
    update!(status: "printing", print_vendor: thick_zine? ? "perfect-bound-press" : "staple-and-fold")
  end

  def record_printed
    update!(status: "printed")
  end

  def print_items
    line_items.map { |item| { title: item.zine.title, page_count: item.zine.page_count, quantity: item.quantity } }
  end
```

## Needs, in their other forms

**A need asked by instance.** `need(:print_status, @print_job_id)` asks for the
status of one job, as `need(:charge_id, order.reference)` asked for one charge
id in chapter 4. The second argument is the instance, and the default block
receives it:

```ruby
need(:print_status) { |print_job_id| print_vendor.status(print_job_id) }
```

The instance is part of the question. A spec can answer one instance and not
another, and an instance of `nil` is refused. The second property is what
stopped the draft above, and what catches the mutation of chapter 0, below.

**The time.** The draft calls `Time.current` in two places. It runs in the
app. On the bench it cannot be told what time it is: a spec that provides the
time of the request has nothing to provide it to, and an example about the
two-hour limit would have to move the process clock, which a bench example
may not do. The time is a fact about the world, so each reading becomes a
need, named for its purpose and written where it is read:

```ruby
@print_requested_at = need(:time_print_requested) { Time.current }
```

```ruby
fail!(:print_overdue) if need(:time_print_checked) { Time.current } - @print_requested_at > PRINT_ALLOWANCE
```

The suite passes in this form. A spec that provides `time_print_checked`
moves one reading and leaves the other alone.

The two blocks are the same block. They state one fact, what the app takes
the present time to be, in two places. The fact is declared once, and each
reading takes its default from it:

```ruby
need(:now) { Time.current }
need(:time_print_requested, default_of: :now)
need(:time_print_checked, default_of: :now)
```

`default_of: :now` runs `:now`'s block as this need's default. Each
declaration defines its method, so the stages call `time_print_requested` and
`time_print_checked`. A journey does not ask `:now` directly: the two readings
keep their own names, so that a spec can still move one of them.

Three further forms exist, and `Fulfillment` does not need them:

| Form | Use |
|---|---|
| `need def quote!` | the default is a method; the stage calls `quote` |
| `need(:@quote) { }`, in a stage | `@quote = need(:quote) { }`: the answer is assigned to `@quote`; not available with an instance |
| `need_fresh(:roll)` with `need(:roll, fresh: true) { }` | every ask is a new question, for a value asked more than once in one stage, such as a random draw |

## The journey

With the four changes in place, the class is this.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ refactor-05 -->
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
    record_printing(order_id:)
    send_confirmation(order_id:)
  end

  stage def await_print
    wait for: POLL_INTERVAL

    case need(:print_status, @print_job_id)
    when :done then nil
    when :rejected then fail!(:print_rejected)
    else check_again
    end
  end

  stage def send_to_shipping
    record_printed(order_id:)
    request_shipping(order_id:)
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
  companion(:print_vendor) { PrintVendor }
  companion(:mailer) { OrderMailer }
  companion(:shipping_queue) { ShipOrderJob }
  # ...
  docket unique_by: :order_id, to: Symbol
  transact def submit_print_job!(order_id:, order_reference:, items:, idempotency_key:)
    print_vendor.submit(order_reference:, items:, idempotency_key:).then { :submitted }
  end

  enact def record_payment!(order_id:, charge_id:) = orders.find(order_id).record_payment(charge_id)
  enact def record_printing!(order_id:) = orders.find(order_id).record_printing
  enact def record_printed!(order_id:) = orders.find(order_id).record_printed

  docket unique_by: :order_id
  enact def send_confirmation!(order_id:) = mailer.confirmation(orders.find(order_id)).deliver_later

  enact def request_shipping!(order_id:) = shipping_queue.perform_later(order_id)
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
    asked --> at_send_to_shipping: done
    at_send_to_shipping --> [*]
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
only by a redirect. This form asks the vendor at once and waits afterwards;
the form `Fulfillment` uses waits first, as `SubmitPrintJob` did, because a
job submitted a moment ago is not done.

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
    F->>V: send_to_printer: submit, key SP-000012
    F->>V: find_job(SP-000012)
    V-->>F: pj_7c1
    F->>R: boundary: print_job_id pj_7c1
    Note over F: await_print: wait for 30 s
    F->>R: waiting, wake_at 09:00:30
    J->>Q: JourneyJob at 09:00:30

    Q->>J: perform, at 09:00:30
    J->>R: find: print_job_id pj_7c1
    J->>F: traverse(wait: false)
    F->>V: status(pj_7c1)
    V-->>F: printing
    F->>R: boundary: stage await_print
    Note over F: await_print: wait for 30 s
    F->>R: waiting, wake_at 09:01:00
    J->>Q: JourneyJob at 09:01:00

    Q->>J: perform, at 09:01:00
    J->>R: find
    J->>F: traverse(wait: false)
    F->>V: status(pj_7c1)
    V-->>F: done
    F->>Q: send_to_shipping: ShipOrderJob
    F->>R: finished
```

The row of a waiting run:

| Column | Value |
|---|---|
| `stage` | `await_print` |
| `log` | `["embark", "charge", "send_to_printer"]` |
| `wake_at` | `2026-03-01 09:00:30` |
| `wake_key`, `wake_description` | `after 30s` |
| `print_job_id` | `"pj_7c1e0a52b9d4"` |
| `print_requested_at` | `"2026-03-01T09:00:00Z"` |

`PollPrintJobJob` and `SubmitPrintJobJob` are deleted. No job in `app/jobs`
knows about printing.

## Rejected, overdue, unavailable

Problem 5 in chapter 0 had two halves. Chapter 2 dealt with the timeout that
was not retried. This is the other half: `PrintVendor::Rejected`, an answer,
was retried five times and then dropped, and the order stayed `paid`.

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

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ refactor-05 -->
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

The status page reads the reason of any failed run.

<!-- snippet: examples/smallpress/app/controllers/orders_controller.rb @ refactor-05 -->
```ruby
  FAILURES = {
    card_declined: "The card was declined",
    print_rejected: "The print vendor rejected the job",
    print_overdue: "Printing took too long"
  }.freeze
  # ...
  def status_message(order, fulfillment)
    return "Something went wrong with your order: #{FAILURES.fetch(fulfillment.error)}" if fulfillment&.failed?

    case order.status
    when "pending" then "We are processing your payment."
    when "paid" then "Payment received. We are sending your zines to the printer."
    when "printing" then "Your zines are being printed."
    when "printed" then "Your zines are printed and waiting for a shipping label."
    when "shipped" then "Your order is on its way. Tracking number: #{order.tracking_number}"
    when "cancelled" then "This order was cancelled."
    end
  end
```

Nothing writes the status `failed`, and it leaves `Order::STATUSES`.

A run that fails as `print_rejected` or `print_overdue` has charged the card.
The page says that the order failed, and the money is not returned. Returning
it is the work of cancelling an order: refund the charge, tell the customer.
Chapter 8 writes that as a journey, and a failed print starts it.

## Cancelling while the run is in flight

`CancelOrder` could stop the old chain by writing `status: "cancelled"`,
because each service checked the status before it acted. The journey does not
read `orders.status`. A cancelled order's run would wake, find the job done,
and send the order to shipping.

<!-- snippet: examples/smallpress/app/services/cancel_order.rb @ refactor-05 -->
```ruby
  def call
    return false unless order.cancellable?

    Fulfillment.for_order(order)&.abandon!(:cancelled)
    PaymentGateway.refund(order.payment_charge_id) if order.payment_charge_id
```

`abandon!(reason)` ends a run from outside it. The run is failed and over,
with the reason given, and stays on the stage it had reached. The job that
wakes it finds it over and does nothing. Chapter 8 returns to `abandon!` when
cancelling becomes a journey.

## The specs

### What is deleted

`submit_print_job_spec.rb`, `check_print_job_spec.rb` and the two job specs
are deleted: 16 examples. Each stubbed the vendor or the service.

<!-- snippet: examples/smallpress/spec/services/check_print_job_spec.rb @ refactor-04 -->
```ruby
RSpec.describe CheckPrintJob do
  let(:order) { create_order(status: "printing", print_job_id: "pj_123") }

  def vendor_reports(status)
    allow(PrintVendor).to receive(:status).with("pj_123").and_return(status)
  end
```

### The travelog, with a wait in it

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ refactor-05 -->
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

### The waiting examples

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ refactor-05 -->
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

    it "moves on to shipping when the vendor is done" do
      retrace(to: :waiting_for_the_printer)
      elapse 30
      provide(:print_status, "pj_123") { :done }

      continue(expect: :send_to_shipping)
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
      continue(expect: :send_to_shipping)
    end
  end
```

`walk(:await_print, expect: be_waiting)` and `continue(expect: be_waiting)`
state that a stage must end waiting. `continue(expect: :await_print)` states
that it must end by moving to the named stage, which here is the stage itself.

`provide(:print_status, "pj_123") { :printing }` answers the need for one
instance. The examples provide the status of job `pj_123` and of no other. If
the stage asked about a different job, the provision would go unread, the ask
would go unanswered, and the example would fail for both reasons.

The second example shows the loop in its two entries: the first `continue`
passes the wait, asks, and redirects; the second stops on a new wait, 30
seconds from the clock's new time.

The two-hour limit took a counter and 240 polls to reach in the service. Here
the example states one time.

### The model group

The examples that need real time and real rows are in the model group. They
freeze or move the process clock, which a bench example may not do.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ refactor-05 -->
```ruby
  it "charges, submits the print job, and waits for the printer" do
    freeze_time do
      run = launch

      work_off_due_jobs

      expect(stored_run).to be_waiting
      expect(stored_run).to be_at_await_print
      expect(order.reload.status).to eq("printing")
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

`work_off_due_jobs` runs every job whose time has come, and repeats until none
is left. It moved from the request spec to `spec/support/jobs.rb`. The second
example loads the run from its row in five jobs. Four of them ask the vendor,
and one print job exists at the end. The member column is empty once the run
has finished.

### The mutation from chapter 0

Problem 6 was this change, which left the suite of chapter 0 green:

```diff
-      print_job_id: job_id,
```

The line that does that work now is in `send_to_printer`.

```diff
     submit_print_job(order_id:, order_reference: order.reference, items: order.print_items, idempotency_key: order.reference)
-    @print_job_id = need(:print_job_id, order.reference)
     @print_requested_at = time_print_requested
```

With it deleted, `await_print` asks for the status of job `nil`:

```
112 examples, 33 failures

Journeys::Journey::UnaddressableNeed:
  Need.coerce: an instance may not be nil; omit it for the bare name

provision_unread :print_job_id — nothing ever read it
```

Thirty-two of the failures are in `fulfillment_spec.rb`, and the last is the
request spec of chapter 3. Every example that reaches the vendor's status
fails, in the journey group and in the model group, and every example that
provides a job id fails because nothing read it. The job id is a value that
one stage produces and the next stage asks with, and the journey's own spec
runs both stages.

## State of the app

- Journeys: `Fulfillment`. Stages `charge`, `send_to_printer`, `await_print`,
  `send_to_shipping`. Snapshot members `print_job_id` and
  `print_requested_at`. Fails as `card_declined`, `print_rejected` or
  `print_overdue`. A failed print is not refunded.
- Service objects: `PlaceOrder`, `BuyShippingLabel`, `CancelOrder` (which
  abandons the order's run). `SubmitPrintJob` and `CheckPrintJob` are deleted.
- Jobs: `ShipOrderJob`, under `ApplicationJob`'s retry rule.
  `SubmitPrintJobJob` and `PollPrintJobJob` are deleted.
- `orders`: `print_job_id`, `print_requested_at`, `print_poll_attempts` and
  `failure_reason` are dropped. `status` is written by `Order#record_payment`,
  `#record_printing` and `#record_printed`, by `BuyShippingLabel` and by
  `CancelOrder`.
- Specs: 112 examples.
