# 8. Excursions

This chapter moves printing out of `Fulfillment` into a journey of its own,
`PrintRun`, and has `Fulfillment` drive it from one stage. A journey driven
from inside another is an excursion. `PrintRun` waits, so its parent must keep
it between one process and the next; the chapter shows the form that does and
the form that does not, with what each leaves in the table. `PrintRun` gets a
spec of its own, and the parent's spec states what the parent does about each
way its child can end.

## Why a second journey

`Fulfillment` at `scratch-07` has six stages. Two of them, and one private
method, are about one thing: getting a job through the print vendor.

<!-- snippet: examples/smallpress-greenfield/app/journeys/fulfillment.rb @ scratch-07 -->
```ruby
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

<!-- snippet: examples/smallpress-greenfield/app/journeys/print_run.rb @ scratch-08 -->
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
their `fail_on`. The stage bodies are those of chapter 6, with shorter names
for the members.

`PrintRun` includes `Journeys::Journey`, not `Durable`. It has no table and no
haven. It is stored inside its parent, as a later section shows. Because it
is not durable it has no `field`: it takes its input in `initialize`, as the
journey of chapter 3 did, and `@order_id` is a snapshot member like the other
two, so that it is stored with them.

Its itinerary is `embark`, `submit`, `await_print`, `arrive`.

## The parent

<!-- snippet: examples/smallpress-greenfield/app/journeys/fulfillment.rb @ scratch-08 -->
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

The itinerary of `Fulfillment` is `embark`, `charge`, `confirm`, `print`,
`ship`, `send_shipping_notice`, `arrive`. The print vendor, its two needs, its
two readings of the time and `submit_print_job` are gone from the parent.

```mermaid
flowchart LR
    subgraph Fulfillment
        direction LR
        embark([embark]) --> charge --> confirm --> print --> ship --> send_shipping_notice --> arrive([arrive])
    end
    subgraph PrintRun
        direction LR
        p_embark([embark]) --> submit --> await_print --> p_arrive([arrive])
        await_print -- "not done: wait 30 s" --> await_print
    end
    print -- excurse --> p_embark
    p_arrive -- finished --> print
```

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

On the bench the child is driven as the parent is, and it asks its needs and
hands over its effects in the parent's example. Chapter 7's examples of
`Fulfillment` got a run past printing by answering `submit_print_job`,
`print_job_id` and `print_status`. With the stages in `PrintRun`, an example
of `Fulfillment` does the same, and the child reads the answers. The group's
travelog, shown with the specs below, takes the run as far as `print`.

```ruby
it "goes on to shipping when printing is done" do
  retrace(to: :print)
  provide submit_print_job: :submitted, print_job_id: job_id, time_print_requested: requested_at

  continue(expect: be_waiting)
  elapse 30
  provide print_status: :done

  continue(expect: :ship)
end
```

The example is about the parent, and it has to know what the child asks and
that the child waits. The bench can put a whole child in the child's place.
`current_scout` is the scout of the example's walk, and `can` gives it a
child to answer the named excursion with. The child is not driven.

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-08 -->
```ruby
    it "does not need the print run's answers when the print run is canned" do
      retrace(to: :print)
      current_scout.can(:print_run) { PrintRun.new(order_id: order.id) }

      continue(expect: :ship)
    end
```

`:print_run` is the name the bench gives the excursion: the child's class
name, in snake case. A canned child is taken as finished, whatever it is, so
canning cannot show the parent failing or waiting; those examples run the
child.

`provide print_run: ...` does not replace this child. `provide` answers needs,
and an excursion written `excurse(journey)` or `excurse(Klass, ...)` is not a
need. One written `excurse(:name) { ... }` is, and is answered with `provide`.

## Keeping the child across a wait

A child that finishes in one go needs nothing special. `PrintRun` does not: it
stops on a wait, and the parent's stage is entered again 30 seconds later, in
another process. Everything in a stage runs again when the stage is entered
again. What the `excurse` line does the second time is the whole question.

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

The table has one column for the member, in place of the two that held the
job id and the request time.

<!-- snippet: examples/smallpress-greenfield/db/migrate/20260501000001_hold_print_run_in_fulfillments.rb @ scratch-08 -->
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
  "members": { "order_id": 1, "job_id": "pj_e775dea37823", "requested_at": "2026-03-01T09:00:00.000000000Z" },
  "version": 1,
  "enacted": { "submit_print_job": { "1": ["2026-03-01T09:00:00Z", "submitted"] } },
  "wait": { "wake_key": "after 30s", "wake_at": "2026-03-01T09:00:30+00:00", "description": "after 30s" }
}
```

The parent's own columns at that moment:

| Column | Value |
|---|---|
| `stage` | `print` |
| `log` | `["embark", "charge", "confirm"]` |
| `wake_at` | `2026-03-01 09:00:30` |
| `enacted` | `charge_card`, `record_payment`, `record_printing`, `send_confirmation` |

The parent's ledger does not hold `submit_print_job`. The child handed that
over, and the child's ledger holds it.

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
    P->>V: status(pj_e775dea37823)
    V-->>P: done
    P-->>F: finished
    F->>R: boundary: stage ship
    Note over R: print_run is cleared when the run ends
```

The suite checks this through the real table, with a run loaded afresh for
each wake.

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-08 -->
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

### The form that does not work

`excurse` also takes a class and the arguments to build it with.

```ruby
stage def print
  excurse(PrintRun, order_id:)
end
```

This reads well, and it is a mistake for a child that waits.

Each time the stage is entered in a new process, `excurse` builds a new
`PrintRun`. The new child starts at `submit`, submits the job again, reaches
`await_print` and waits 30 seconds. The parent waits with it. Thirty seconds
later the same thing happens.

The rows of such a run, driven three times, 20 minutes apart, the last two
after the vendor has finished the job:

| `stage` | `wake_at` | `print_run` |
|---|---|---|
| `print` | 09:00:30 | `null` |
| `print` | 09:20:30 | `null` |
| `print` | 09:40:30 | `null` |

The run never asks the vendor for the status, and never leaves `print`. The
vendor receives a submission on every wake. The idempotency key makes each
of them answer with the first job; without the key there would be a new print
job every 30 seconds.

The suite reports the mistake twice, with that one line changed:

```
116 examples, 35 failures
```

Eight of the failures are in examples that go through the table, and each
fails as the rows above describe:

```
rspec ./spec/requests/orders_spec.rb:76 # Orders GET /orders/:id describes where the fulfillment stands
rspec ./spec/journeys/fulfillment_spec.rb:371 # Fulfillment asks the vendor every 30 seconds, about the same job, until it is done
rspec ./spec/journeys/fulfillment_spec.rb:405 # Fulfillment ships a printed order and tells the customer
rspec ./spec/journeys/fulfillment_spec.rb:357 # Fulfillment charges, submits the print job, and waits for the printer
rspec ./spec/journeys/fulfillment_spec.rb:389 # Fulfillment holds its print run across wakes, each in a run loaded afresh
rspec ./spec/journeys/fulfillment_spec.rb:419 # Fulfillment when the carrier limits its rate snags on ship, is retried, and buys one label
rspec ./spec/journeys/fulfillment_spec.rb:503 # Fulfillment when the vendor rejects the job after taking it ends failed at the next poll
rspec ./spec/requests/fulfilling_an_order_spec.rb:5 # Fulfilling an order takes a placed order to the customer's door
```

The other 27 are examples of the journey group, which never load a run from
the table. A diagnostic named `unheld_waiting_child` sees a parent wait behind
a child that no member holds, and on the bench a diagnostic fails the example:

```
Journeys::Journey::Diagnostics::Complaint:
  Fulfillment waits at :print behind a PrintRun that no snapshot member holds, so a reload of this run starts a fresh PrintRun from its first stage. Declare `snapshot child: PrintRun` and drive `excurse(@child ||= PrintRun.new(...))`
```

A running app can report the same thing as a warning. The diagnostic belongs
to the `:development` posture, which a host puts on once at boot:

```ruby
Journeys::Journey.default_diagnostics = :development
```

Smallpress does not set a posture.
[Chapter 9 of the advanced part](../advanced/09-guardrails-diagnostics.md)
covers the diagnostics and the postures.

### The rule

A child that can stop, on a wait or on a snag that should not start it over,
is held in a snapshot member of its parent. A child that always finishes in
the stage that starts it may be excursed by class.

A durable child, one with a table of its own, is not held this way. Its
parent keeps the child's id in a member and loads the child with `find`.
`PrintRun` has no life apart from its `Fulfillment`, so it is not durable.

## The `excursion` macro

`excurse(PrintRun, order_id:)` names the child's class in the stage. The class
macro `excursion` gives that call a name. With

```ruby
excursion :print_order, PrintRun
```

on the class, the stage calls `print_order(order_id:)`, which builds and
drives a `PrintRun` as `excurse(PrintRun, order_id:)` does. The stage reads as
a step of the process, and the class that carries the step out is named once,
with the other declarations.

The name can be given before there is a child class to drive. The macro's use
is a ladder: a piece of work can move from a method to a journey of its own one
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
`@wrap_parcel` and, while that child is not finished, drives it again when
called again. With `snapshot wrap_parcel: ParcelWrapping` the child survives a
`find`. A declared excursion called with arguments builds a new child on each call, as
`excurse(Klass, ...)` does. `PrintRun` takes an argument and waits, so
`Fulfillment` builds it once by hand and holds it, as shown above.

## The specs

### The child has its own spec

The examples about submitting and polling move from `fulfillment_spec.rb` to
`print_run_spec.rb` with the stages they test. The group is built with an
order id, and its travelog is the print half of chapter 6's.

<!-- snippet: examples/smallpress-greenfield/spec/journeys/print_run_spec.rb @ scratch-08 -->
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

A journey is tested the same way whether or not another journey drives it,
and whether or not it is durable.

### The parent's spec

The bench answers a child in one of two ways.

**The child runs, off provisions.** A child driven on the bench asks its needs
of the same example. The parent's travelog provides the child's answers when
the parent stands on the stage that excurses.

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-08 -->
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
The checkpoint keeps its name and marks a parent waiting on its child.

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-08 -->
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

**The child is canned.** An example that is not about printing cans the
child, as the section on the parent showed, and provides none of its answers.

### A crash inside the child

`PrintRun` is not durable, so it cannot be crashed and resumed by itself. The
example about a process that dies after the vendor's answer is the parent's.

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-08 -->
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

### The model group

<!-- snippet: examples/smallpress-greenfield/spec/journeys/fulfillment_spec.rb @ scratch-08 -->
```ruby
  it "charges, submits the print job, and waits for the printer" do
    freeze_time do
      run = launch

      work_off_due_jobs

      expect(stored_run).to be_waiting
      expect(stored_run).to be_at_print
      expect(row.wake_at).to eq(30.seconds.from_now)
      expect(JSON.parse(row.print_run)).to include("cursor" => "await_print", "members" => include("job_id" => PrintVendor::Job.sole.reference))
      expect(Journeys::JourneyJob).to have_been_enqueued.with("Fulfillment", run.id).at(30.seconds.from_now)
    end
  end
```

### The status page

The stage names in the page change with the itinerary.

<!-- snippet: examples/smallpress-greenfield/app/controllers/orders_controller.rb @ scratch-08 -->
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
- `fulfillments`: `print_run` holds the child whole, in place of
  `print_job_id` and `print_requested_at`.
- A failed print is not refunded, and an order cannot be cancelled.
- Specs: 116 examples. `print_run_spec.rb` is new.
