# 7. Excursions

This chapter takes the dealings with the print vendor out of `Fulfillment` and
puts them in a journey of their own, `PrintRun`. `Fulfillment` drives a
`PrintRun` from one stage, with `excurse`. A journey driven by another is a
child, and driving it is an excursion. The child waits between polls, so the
parent must keep it across processes; the chapter shows the form that does and
the form that does not. The behaviour of the app does not change.

## Why a second journey

`Fulfillment` at `refactor-06` has five stages. Two of them, and one private
method, are about one thing: getting a job through the print vendor.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ refactor-06 -->
```ruby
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
  # ...
  def check_again
    fail!(:print_overdue) if time_print_checked - @print_requested_at > PRINT_ALLOWANCE
    stage :await_print
  end
```

That part has its own state (`@print_job_id`, `@print_requested_at`), its own
needs, its own companion, its own failures, and a loop. None of the other
stages reads its state. The rest of `Fulfillment` needs one fact from it:
that it is over, and how it ended.

A part of a journey with state of its own and a narrow result is a journey.

## The child

<!-- snippet: examples/smallpress/app/journeys/print_run.rb @ refactor-07 -->
```ruby
class PrintRun
  include Journeys::Journey

  POLL_INTERVAL = 30.seconds
  ALLOWANCE = 2.hours

  snapshot :order_id, :job_id, requested_at: Time

  fail_on PrintVendor::Rejected, reason: :print_rejected

  def initialize(order_id:)
    @order_id = order_id
  end

  private

  stage def submit
    order = self.order
    submit_print_job(order_id: @order_id, order_reference: order.reference, items: order.print_items, idempotency_key: order.reference)
    @job_id = need(:print_job_id, order.reference)
    @requested_at = time_print_requested
  end

  stage def await_print
    wait for: POLL_INTERVAL

    case need(:print_status, @job_id)
    when :done then nil
    when :rejected then fail!(:print_rejected)
    else check_again
    end
  end

  def check_again
    fail!(:print_overdue) if time_print_checked - @requested_at > ALLOWANCE
    stage :await_print
  end

  need(:order) { orders.find(@order_id) }
  need(:print_job_id) { |idempotency_key| print_vendor.find_job(idempotency_key) }
  need(:print_status) { |job_id| print_vendor.status(job_id) }

  need(:now) { Time.current }
  need(:time_print_requested, default_of: :now)
  need(:time_print_checked, default_of: :now)

  companion(:orders) { Order }
  companion(:print_vendor) { PrintVendor }

  docket unique_by: :order_id, to: Symbol
  transact def submit_print_job!(order_id:, order_reference:, items:, idempotency_key:)
    print_vendor.submit(order_reference:, items:, idempotency_key:).then { :submitted }
  end
end
```

The two stages moved with their needs, their companion, their `transact` and
their `fail_on`. The stage bodies are the ones chapter 5 wrote.

`PrintRun` includes `Journeys::Journey`, not `Durable`. It has no table and no
haven. It is stored inside its parent, as the next section shows. Because it
is not durable it has no `field`: it takes its input in `initialize`, and
`@order_id` is a snapshot member like the other two, so that it is stored with
them.

## The parent

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ refactor-07 -->
```ruby
class Fulfillment
  include Journeys::Journey::Durable

  field :order_id, required: true

  snapshot print_run: PrintRun

  fail_on PaymentGateway::CardDeclined, reason: :card_declined
  # ...
  stage def confirm
    record_printing(order_id:)
    send_confirmation(order_id:)
  end

  stage def print
    excurse(@print_run ||= PrintRun.new(order_id:))
  end

  stage def ship
```

`excurse(journey)` drives another journey from inside a stage, and returns it.
What happens to the child decides what happens to the stage.

| The child | The parent's stage |
|---|---|
| finishes | goes on to its next line |
| snags | snags, with the child's error; the child keeps its position |
| fails | fails, with the child's reason |
| waits | waits, until the child's `wake_at` |

So `Fulfillment` fails as `print_rejected` when its `PrintRun` does, without a
`fail_on` of its own, and it waits when its `PrintRun` waits. `JourneyJob`
books the wake from the parent's row as before. It does not know there is a
child.

The itinerary of `Fulfillment` is `charge`, `confirm`, `print`, `ship`,
`send_shipping_notice`. The two effects on the order that `send_to_printer`
handed over, the vendor's name and the confirmation email, are not the print
vendor's business. They stay with the parent, in `confirm`, and happen before
the print run starts.

```mermaid
classDiagram
    class Fulfillment {
        <<durable>>
        field order_id
        snapshot print_run
        charge()
        confirm()
        print()
        ship()
        send_shipping_notice()
    }
    class PrintRun {
        snapshot order_id
        snapshot job_id
        snapshot requested_at
        submit()
        await_print()
    }
    class PaymentGateway
    class ShippingCarrier
    class OrderMailer
    class PrintVendor
    class Order
    Fulfillment *-- PrintRun : print excurses, held as a member
    Fulfillment ..> PaymentGateway : gateway
    Fulfillment ..> ShippingCarrier : carrier
    Fulfillment ..> OrderMailer : mailer
    Fulfillment ..> Order : orders
    PrintRun ..> PrintVendor : print_vendor
    PrintRun ..> Order : orders
```

![Route map of Fulfillment with PrintRun as a loop trail off the print stage](../diagrams/route-fulfillment.svg)

### A spec supplies the child

At `refactor-06` the example of a finished print job answered for the vendor.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ refactor-06 -->
```ruby
    it "moves on to shipping when the vendor is done" do
      retrace(to: :waiting_for_the_printer)
      elapse 30
      provide(:print_status, "pj_123") { :done }

      continue(expect: :ship)
    end
```

The claim is about `Fulfillment`: when printing is over, the run goes on to
`ship`. The setup is about the vendor: a wait that has passed, a job id, a
status. With printing in a child, an example can supply the child whole and
say nothing of the vendor.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ refactor-07 -->
```ruby
    it "does not need the print run's answers when the print run is canned" do
      retrace(to: :print)
      current_scout.can(:print_run) { PrintRun.new(order_id: order.id) }

      continue(expect: :ship)
    end
```

`current_scout` is the example's scout. `can(:print_run) { ... }` puts the
block's value in the place of the child that `print` excurses, and the child
is not driven. `:print_run` is the name the bench gives the excursion: the
child's class name, in snake case. The `PrintRun` of this example asks
nothing, so the example provides no job id, no time and no status.

A canned child is taken as finished, whatever it is, so canning cannot show
the parent failing or waiting. Those examples run the child;
[the parent's spec](#the-parents-spec), below, has them.

`provide print_run: ...` does not replace this child. `provide` answers needs,
and an excursion written `excurse(journey)` or `excurse(Klass, ...)` is not a
need. One written `excurse(:name) { ... }` is, and is answered with `provide`.

## Keeping the child across a wait

A child that finishes in one go needs nothing special. `PrintRun` does not: it
stops on a wait, and the parent's stage is entered again 30 seconds later, in
another process. Everything in a stage runs again when the stage is entered
again. What the `excurse` line does the second time is the whole question.

### The form that does not work

`excurse` also takes a class and the arguments to build it with.

```ruby
stage def print
  excurse(PrintRun, order_id:)
end
```

Nothing keeps the child across a `find`. Each time the stage is entered in a
new process, `excurse` builds a new `PrintRun`. The new child starts at
`submit`, submits the job again, reaches `await_print` and waits 30 seconds.
The parent waits with it. Thirty seconds later the same thing happens.

The rows of such a run, 20 minutes apart, after the vendor has finished the
job:

| `stage` | `wake_at` | `print_run` |
|---|---|---|
| `print` | 09:00:30 | `null` |
| `print` | 09:20:30 | `null` |
| `print` | 09:40:30 | `null` |

The run never asks the vendor for the status, and never leaves `print`. The
vendor receives a submission every 30 seconds. The idempotency key makes each
of them answer with the first job; without the key there would be a new print
job every 30 seconds.

The bench refuses the form. Its examples run under the diagnostic
`unheld_waiting_child`, which looks at a durable parent each time an
excursion leaves it waiting.

```
Journeys::Journey::Diagnostics::Complaint:
  Fulfillment waits at :print behind a PrintRun that no snapshot member holds, so a reload of this run starts a fresh PrintRun from its first stage. Declare `snapshot child: PrintRun` and drive `excurse(@child ||= PrintRun.new(...))`
```

With the class form in the stage, 39 of the 126 examples fail. Twenty-seven
are bench examples, and each stops on this complaint. The other twelve are in
the model group and the request specs, which drive the run through the table
and the job: there the run does not leave `print`.

A run found again has what its row holds: the fields, the gem's columns and
the declared members. A child that no member holds is not in the row, so the
gem cannot hand it to the next process.

Outside the bench nothing reports this unless the app asks for it.
[Chapter 9 of the advanced part](../advanced/09-guardrails-diagnostics.md)
turns the diagnostic on for the app's own processes.

### The form that works

```ruby
snapshot print_run: PrintRun

stage def print
  excurse(@print_run ||= PrintRun.new(order_id:))
end
```

The child is a snapshot member of the parent. The first time the stage is
entered, `@print_run` is `nil`, and the stage builds the child. At each
boundary of the parent the child is written with it. After a `find`,
`@print_run` is the child as it stood, on `await_print`, with its job id and
its ledger, and `excurse` drives that one.

`snapshot print_run: PrintRun` names the member and the class that stores it.
A journey class converts itself: it is captured as its own snapshot, and
restored from it without `initialize` being run. The declaration is written
with the member as a key. `snapshot :print_run, class: PrintRun` is refused:

```
ArgumentError: snapshot: [:class] are options of a member, not members; write `snapshot print_run: { class: PrintRun }`
```

The table has one column for the member, which replaces the two that held the
job id and the request time.

<!-- snippet: examples/smallpress/db/migrate/20260501000001_hold_print_run_in_fulfillments.rb @ refactor-07 -->
```ruby
class HoldPrintRunInFulfillments < ActiveRecord::Migration[8.1]
  def change
    add_column :fulfillments, :print_run, :text

    remove_column :fulfillments, :print_job_id, :text
    remove_column :fulfillments, :print_requested_at, :text
  end
end
```

The column of a parent that is waiting holds the child whole: position, log,
members, ledger and wait.

```json
{
  "cursor": "await_print",
  "log": ["embark", "submit"],
  "error": null,
  "failed": false,
  "members": { "order_id": 12, "job_id": "pj_9a087efff858", "requested_at": "2026-03-01T09:00:00Z" },
  "version": 1,
  "enacted": { "submit_print_job": { "12": ["2026-03-01T09:00:00Z", "submitted"] } },
  "wait": { "wake_key": "after 30s", "wake_at": "2026-03-01T09:00:30+00:00", "description": "after 30s" }
}
```

```mermaid
sequenceDiagram
    participant J as JourneyJob
    participant R as fulfillments row
    participant F as Fulfillment
    participant P as PrintRun
    participant V as PrintVendor

    J->>R: find: stage print, print_run empty
    J->>F: traverse(wait: false)
    F->>P: print: PrintRun.new, excurse
    P->>V: submit
    Note over P: await_print: wait for 30 s
    P-->>F: waiting
    F->>R: waiting on print, print_run holds the child at await_print
    Note over J: books a job for wake_at

    J->>R: find: stage print, print_run holds the child
    J->>F: traverse(wait: false)
    F->>P: print: excurse the restored child
    P->>V: status(pj_9a0)
    V-->>P: done
    P-->>F: finished
    F->>R: boundary: stage ship, print_run cleared when the run ends
```

The suite checks this through the real table, with a run loaded afresh for
each wake.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ refactor-07 -->
```ruby
  it "holds its print run across wakes, each in a run loaded afresh" do
    run = launch
    work_off_due_jobs

    3.times do
      travel 31.seconds
      reloaded = Fulfillment.find(run.id).traverse(wait: false)
      expect(reloaded).to be_waiting
      expect(JSON.parse(row.print_run).fetch("log")).to include("submit")
    end

    travel PrintVendor.turnaround
    expect(Fulfillment.find(run.id).traverse(wait: false)).to be_succeeded
    expect(PrintVendor::Job.count).to eq(1)
  end
```

With the class form in the stage, this example fails, and six others in the
model group with it: the `print_run` column is empty and the run does not
leave `print`.

The rule: a child that can stop, on a wait or on a snag that should not start
it over, is held in a snapshot member of its parent. A child that always
finishes in the stage that starts it may be excursed by class.

A durable child, one with a table of its own, is not held this way. Its
parent keeps the child's id in a member and loads the child with `find`.
`PrintRun` has no life apart from its `Fulfillment`, so it is not durable.

## The `excursion` macro

`excurse` is called in a stage. The class macro `excursion` declares a named
way to drive a child and defines the method that does it. Its use is a
ladder: a piece of work can move from a method to a journey of its own one
rung at a time, and the call in the stage reads the same on every rung.

```ruby
def wrap_parcel(contents:) = packer.wrap(contents)             # 1. a method

excursion def wrap_parcel!(contents:) = packer.wrap(contents)  # 2. a child with one stage

excursion :wrap_parcel, journey {                              # 3. a child with several stages,
  def initialize(contents:) = @contents = contents             #    written in place

  stage def wrap
    # ...
  end

  stage def label
    # ...
  end
}

excursion :wrap_parcel, ParcelWrapping                         # 4. a child with its own file
```

On each rung the stage calls `wrap_parcel(contents: zines)`. On rung 1 the call returns
what the method returns. On rungs 2 to 4 it returns the child, so a stage that
used the return value changes once, at rung 2. `journey { }` makes an
anonymous journey class from a block.

A declared excursion called with no arguments is a slot: it keeps its child in
`@wrap_parcel` and drives that child again when called again, and with
`snapshot wrap_parcel: ParcelWrapping` the child survives a `find`. A declared
excursion called with arguments builds a new child on each call, as
`excurse(Klass, ...)` does. `PrintRun` takes an argument and waits, so
`Fulfillment` builds it once by hand and holds it, as shown above.

## The specs

### The child has its own spec

The examples about submitting and polling move from `fulfillment_spec.rb` to
`print_run_spec.rb` with the stages they test. The group is built with an
order id, and its travelog is the print half of the old one.

<!-- snippet: examples/smallpress/spec/journeys/print_run_spec.rb @ refactor-07 -->
```ruby
RSpec.describe PrintRun, type: :journey do
  provide(:order) { create_order }
  given { { order_id: order.id } }

  let(:requested_at) { Time.utc(2026, 3, 1, 9, 0) }
  let(:job_id) { "pj_123" }
  let(:print_items) { [ { title: "Moss Atlas", page_count: 24, quantity: 2 } ] }

  travelog :default do
    traverse to: :submit
    provide submit_print_job: :submitted, print_job_id: job_id, time_print_requested: requested_at
    traverse to: :await_print
    continue
    checkpoint :waiting_for_the_printer
    elapse 30
    provide print_status: :done
    traverse
  end
  # ...
  it "asks about the job that was submitted, and waits again while it prints" do
    retrace(to: :waiting_for_the_printer)
    elapse 30
    provide(:print_status, "pj_123") { :printing }
    provide(:time_print_checked) { requested_at + 30 }

    continue(expect: :await_print)
    run = continue(expect: be_waiting)

    expect(run.waiting_on.wake_at).to eq(clock.now + 30)
  end
```

A journey is tested the same way whether or not another journey drives it.

### The parent's spec

An example that is not about printing cans the child, as shown above. The
examples about what the parent does with its child run the child. A child
driven on the bench asks its needs of the same example. The parent's travelog
provides the child's answers when the parent stands on the stage that
excurses.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ refactor-07 -->
```ruby
  travelog :default do
    traverse to: :charge
    provide charge_card: :charged, charge_id: "ch_123"
    traverse to: :print
    provide submit_print_job: :submitted, print_job_id: job_id, time_print_requested: requested_at
    continue
    checkpoint :waiting_for_the_printer
    elapse 30
    provide print_status: :done
    traverse to: :ship
    provide buy_label: :bought, label: purchased_label, time_shipped: shipped_at
    traverse
  end
```

`continue` on `print` runs the child as far as its wait, and the parent waits.
The checkpoint has the name it had in chapter 5 and now marks a parent waiting
on its child.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ refactor-07 -->
```ruby
  describe "printing" do
    it "drives a print run for the order, and waits while the print run waits" do
      run = retrace(to: :waiting_for_the_printer)

      expect(run).to be_waiting
      expect(run).to be_at_print
      expect(run).to have_enacted(:submit_print_job)
      expect(run.waiting_on.wake_at).to eq(clock.now + 30)
    end

    it "moves on to shipping when the print run finishes" do
      retrace(to: :waiting_for_the_printer)
      elapse 30
      provide print_status: :done

      continue(expect: :ship)
    end

    it "fails for the print run's reason when the print run fails" do
      retrace(to: :print)
      provide(:submit_print_job) { raise PrintVendor::Rejected }

      run = continue(expect: be_failed)

      expect(run.error).to eq(:print_rejected)
    end
```

The parent's examples state what the parent does about each way the child can
end. They do not repeat the child's own examples. `have_enacted` on the parent
reads the child's handovers too.

### A crash inside the child

`PrintRun` is not durable, so it cannot be crashed and resumed by itself. The
example about a process that dies after the vendor's answer is the parent's.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ refactor-07 -->
```ruby
  passthrough enact: :submit_print_job do
    accompany(:print_vendor) { PrintVendor }

    it "submits one job when the process dies before the print run has parked" do
      provide print_job_id: job_id, time_print_requested: requested_at
      retrace(to: :print)

      crash_in(:print, after: :submit_print_job).resume.continue

      expect(PrintVendor::Job.count).to eq(1)
    end
  end
```

`crash_in(:print, after: :submit_print_job)` stops the parent's stage when the
child hands over `submit_print_job`. Nothing of the child was written, so the
resumed parent builds a new one, and the key keeps the vendor to one job.
`passthrough enact: :submit_print_job` names the kind of seam, because
`Fulfillment` does not declare one of that name; the child does.

### The status page

The stage names in the page change with the itinerary.

<!-- snippet: examples/smallpress/app/controllers/orders_controller.rb @ refactor-07 -->
```ruby
    elsif fulfillment.past?(:print) then "Your zines are printed and waiting for a shipping label."
    elsif fulfillment.past?(:confirm) then "Your zines are being printed."
```

A stage name is stored data. The row of a run in flight names the stage it
stands on, and the stages it has completed. A run that was waiting on
`await_print` when this chapter's code was deployed names a stage that
`Fulfillment` does not have. Renaming and moving stages under runs in flight
is a subject of the advanced track. Smallpress has no such runs.

## State of the app

- Journeys: `Fulfillment`, durable, with stages `charge`, `confirm`, `print`,
  `ship`, `send_shipping_notice`; and `PrintRun`, held by `Fulfillment` as the
  snapshot member `print_run`, with stages `submit` and `await_print`.
- Service objects: `PlaceOrder`, `CancelOrder`.
- Jobs: none of the app's own.
- `fulfillments`: `print_run` replaces `print_job_id` and
  `print_requested_at`.
- Specs: 126 examples. `print_run_spec.rb` is new.
