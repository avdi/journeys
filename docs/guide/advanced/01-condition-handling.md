# 1. Condition handling

This chapter gives Smallpress a second print vendor. When the first vendor
rejects a job, or stays down, `Fulfillment` sends the job to the second
instead of cancelling the order. A parent decides what a child's trouble
means; the chapter shows the three ways to write that decision: `rescue`,
`on_error: :return` with a `Trouble` to match on, and a handler block.

## Where the app stands

The chapter on excursions
([refactoring](../refactoring/07-excursions.md),
[from scratch](../from-scratch/08-excursions.md)) made `PrintRun` a child of
`Fulfillment`, and gave the table of what a child's end does to its parent.

| The child | The parent's stage |
|---|---|
| finishes | goes on to its next line |
| snags | snags, with the child's error; the child keeps its position |
| fails | fails, with the child's reason |
| waits | waits, until the child's `wake_at` |

That table is the default. The chapter on cancellation
([refactoring](../refactoring/08-cancellation.md),
[from scratch](../from-scratch/09-a-second-journey.md)) changed one row of it,
with a `rescue`.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ refactor-09 -->
```ruby
  stage def print
    excurse(@print_run ||= PrintRun.new(order_id:))
  rescue Journeys::Journey::ChildFailed => failure
    start_cancellation(order_id:)
    fail!(failure.reason)
  end
```

A print run that fails ends the order. The customer is refunded for a zine
that another shop could have printed.

## A second vendor

The simulated vendor in `lib/print_vendor.rb` prints four pages to a sheet and
rejects a page count that is not a multiple of four. This chapter adds a
second shop to `lib/`, which takes any even count.

<!-- snippet: examples/smallpress/lib/perfect_bound_press.rb @ advanced-01 -->
```ruby
# Stands in for a second print shop. It glues single leaves, so it takes any even page count.
class PerfectBoundPress < PrintVendor
  PAGES_PER_SHEET = 2
end
```

`PrintVendor` changes so that a subclass is a separate shop. Each keeps its own
jobs, in a `vendor` column of `print_vendor_jobs`, and each has its own
outages.

<!-- snippet: examples/smallpress/lib/print_vendor.rb @ advanced-01 -->
```ruby
  def self.jobs
    Job.where(vendor: name)
  end

  class << self
    def submit(order_reference:, items:, idempotency_key: nil)
      check_availability
      raise Rejected, "Page counts must be multiples of #{self::PAGES_PER_SHEET}" unless items.all? { |item| printable?(item) }

      earlier = idempotency_key && find_job(idempotency_key)
      return earlier if earlier

      jobs.create!(
        reference: "pj_#{SecureRandom.hex(6)}", order_reference: order_reference, idempotency_key: idempotency_key
      ).reference
    end
```

The two shops have one interface and raise the same errors, so one journey
class drives either. `PrintRun` takes the vendor's name when it is built, and
its companion is the shop of that name.

<!-- snippet: examples/smallpress/app/journeys/print_run.rb @ advanced-01 -->
```ruby
  VENDORS = { "staple-and-fold" => PrintVendor, "perfect-bound-press" => PerfectBoundPress }.freeze

  snapshot :order_id, :vendor, :job_id, requested_at: Time

  fail_on PrintVendor::Rejected, reason: :print_rejected

  attr_reader :vendor

  def initialize(order_id:, vendor:)
    @order_id = order_id
    @vendor = vendor
  end
  # ...
  companion(:print_vendor, queries: %i[find_job status], transactions: %i[submit]) { VENDORS.fetch(@vendor) }
```

A companion's block runs in the journey and may read the journey's input. It
may not ask a need. `@vendor` is a snapshot member, so a print run restored
from its parent's row talks to the shop it was built for. The member is a
String because a Symbol stored as JSON comes back a String.

The stages of `PrintRun` do not change.

## The parent decides

`PrintRun` does not know that there is a second vendor. It reports what
happened to it: `fail!(:print_rejected)`, `fail!(:print_overdue)`, or a raised
`PrintVendor::Unavailable`. Whether a rejection ends the order is a question
about the order, and `Fulfillment` answers it. A child never chooses what its
trouble means to its parent. A `PrintRun` that called its own rejection a snag,
so that some parent could try again, would be wrong for every parent that
wanted the order cancelled.

`Fulfillment` now has two stages that print.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ advanced-01 -->
```ruby
  FIRST_VENDOR = "staple-and-fold"
  SECOND_VENDOR = "perfect-bound-press"
  OUTAGES_ALLOWED = 2

  snapshot :print_outages, print_run: PrintRun, reprint_run: PrintRun
  # ...
  stage def print
    case excurse(@print_run ||= PrintRun.new(order_id:, vendor: FIRST_VENDOR), on_error: :return)
    in Trouble(failed: true, reason: :print_rejected) then stage :reprint
    in Trouble(failed: true, reason:) then call_off(reason)
    in Trouble(reason: PrintVendor::Unavailable => outage, child:) if child.at?(:submit) then sit_out(outage)
    in Trouble(reason:) then error!(reason)
    in PrintRun => print_run then record_printing(order_id:, vendor: print_run.vendor)
    end
  end

  diversion def reprint
    reprint_run = excurse(@reprint_run ||= PrintRun.new(order_id:, vendor: SECOND_VENDOR))
    record_printing(order_id:, vendor: reprint_run.vendor)
  rescue ChildFailed => failure
    call_off(failure.reason)
  end

  def sit_out(outage)
    @print_outages = @print_outages.to_i + 1
    @print_outages > OUTAGES_ALLOWED ? stage(:reprint) : error!(outage)
  end

  def call_off(reason)
    start_cancellation(order_id:)
    fail!(reason)
  end
```

`reprint` is a diversion: a stage that is not in the itinerary, reached only
by `stage :reprint`. When it finishes, the run goes on to the stage after
`print`, which is `ship`.

<!-- diagram: route-map : the itinerary of Fulfillment as a line with stops embark, charge, confirm, print, ship, send_shipping_notice, arrive. From the stop "print" a loop trail leaves and returns to it, labelled "PrintRun at staple-and-fold" with stops submit and await_print. From "print" a side track leads to a stop "reprint" drawn off the main line, and rejoins the main line at "ship"; the side track is labelled "print_rejected, or a third outage". From "reprint" a second loop trail leaves and returns, labelled "PrintRun at perfect-bound-press", with stops submit and await_print. From "print" and from "reprint" a short dead-end spur each, labelled "call_off: start_cancellation, fail". -->

### `rescue ChildFailed`

`reprint` keeps the form the app already had. A child that fails raises
`ChildFailed` in the stage that excursed it. The error holds the `child` and
its `reason`. `Trouble`, `ChildFailed` and the other constants of
`Journeys::Journey` can be written without the prefix inside a journey class,
because the class includes that module.

`rescue` catches failures only. A snag in the child is raised in the parent as
the error the child snagged on, not as `ChildFailed`, and a wait is not raised
at all. In `reprint` that is what is wanted: when the second vendor is down
the stage snags and the job queue retries it, and when the second vendor
rejects the job the order is called off, as it was before this chapter.

### `on_error: :return`

`print` has more cases than one `rescue` holds: two kinds of failure, treated
differently, and one kind of snag that is not left to the queue. With
`on_error: :return`, `excurse` raises nothing. It returns the child when the
child finished, and a `Journeys::Journey::Trouble` when it did not.

| `Trouble` | |
|---|---|
| `child` | the child journey, where it stopped |
| `reason` | what `fail!` was given, or the exception the child snagged on |
| `failed?` | the child declared a failure; it is over |
| `snagged?` | the child raised, or called `error!`; it can be driven again |

A `Trouble` deconstructs to `{child:, reason:, failed:, snagged:}`, so a
`case ... in` reads all the endings in one place. The five branches of `print`,
in order:

1. The vendor rejected the job. Go to `reprint`.
2. Any other failure, which today is `:print_overdue`. Call the order off. The
   first vendor still has the job, and a second copy would be printed.
3. The vendor was unavailable, and the child is still on `submit`, so the
   vendor has not taken the job. Count the outage (next section).
4. Any other snag. `error!(reason)` snags the parent with the child's error,
   which is what the default does.
5. No trouble: the value is the `PrintRun`. Record which vendor printed.

A waiting child matches none of them. A wait is not trouble; it leaves the
stage before `excurse` returns, as it does under the default.

The `Trouble` keeps failed and snagged apart, and the branches must too. A
branch `in Trouble then stage :reprint` would send a job to the second vendor
on a network error and on a bug in `PrintRun` alike.

A `Trouble` holds the child itself and cannot be stored. It is not a snapshot
member. What must outlast the stage is copied out of it into a member, as the
next section does with a count.

### A handler block

A block on the call is the third form. It is called with the `Trouble`, only
when there is trouble, and its value becomes the value of `excurse`.

```ruby
diversion def reprint
  reprint_run = excurse(@reprint_run ||= PrintRun.new(order_id:, vendor: SECOND_VENDOR)) do |trouble|
    error!(trouble.reason) if trouble.snagged?
    call_off(trouble.reason)
  end
  record_printing(order_id:, vendor: reprint_run.vendor)
end
```

The block runs in the stage, so `stage :name`, `error!`, `fail!` and the
journey's enactments work in it. It is the same slot as `on_error:`, and a
call that gives both is refused:

```
ArgumentError: takes `on_error:` or a handler block, not both
```

A block sees snags as well as failures, which `rescue ChildFailed` does not;
the first line of this one puts the snag back. Smallpress uses `rescue` here
because it is shorter when only failure matters.

```mermaid
stateDiagram-v2
    state "print: PrintRun at the first vendor" as first
    state "reprint: PrintRun at the second vendor" as second
    state "snagged on print" as snagged
    state "failed, cancellation started" as off
    state "ship" as ship

    [*] --> first
    first --> ship: finished
    first --> first: waiting, woken
    first --> second: failed, print_rejected
    first --> off: failed, any other reason
    first --> snagged: snagged
    snagged --> first: driven again
    snagged --> second: third outage before the job was taken
    second --> second: waiting, woken
    second --> ship: finished
    second --> off: failed
    ship --> [*]
    off --> [*]
```

## A vendor that stays down

A vendor that is down raises `PrintVendor::Unavailable`, and the run snags.
`JourneyJob` retries a snagged run, which is right for an outage of a few
seconds. For a longer one the order should not wait on the queue's five
attempts and then rest snagged. `Fulfillment` counts the outages it meets
before the vendor has taken the job, and at the third it goes to the second
vendor.

The count is the snapshot member `print_outages`. A snag is a boundary: the
row is written when a stage snags, members included. So a member assigned
before `error!` is in the row, and the next job, in another process, reads 1
and makes it 2.

The guard `if child.at?(:submit)` matters. A vendor that goes down after it
took the job still has the job. That snag falls to the fourth branch and stays
a snag, however many times it happens.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ advanced-01 -->
```ruby
  context "when the first vendor stays down" do
    it "snags twice, each time in a run loaded afresh, then sends the job to the second vendor" do
      PrintVendor.simulate_outage(calls: 5)
      launch

      2.times do
        perform_enqueued_jobs
        expect(stored_run).to be_snagged
        expect(stored_run).to be_at_print
      end

      perform_enqueued_jobs
      expect(stored_run).to be_waiting
      expect(stored_run).to be_at_reprint
      expect(row.print_outages).to eq("3")
      expect(PrintVendor.jobs.count).to eq(0)
      expect(PerfectBoundPress.jobs.count).to eq(1)
    end
  end
```

```mermaid
sequenceDiagram
    participant J as JourneyJob
    participant F as Fulfillment
    participant P1 as PrintRun (first vendor)
    participant V1 as PrintVendor
    participant P2 as PrintRun (second vendor)
    participant V2 as PerfectBoundPress

    J->>F: traverse(wait: false)
    F->>P1: print: excurse, on_error: :return
    P1->>V1: submit
    V1--xP1: Unavailable
    P1-->>F: Trouble(snagged, child at submit)
    Note over F: print_outages = 1, error!
    F--xJ: snagged, and the job is retried

    Note over J,F: the second attempt goes the same way: print_outages = 2

    J->>F: traverse(wait: false)
    F->>P1: print: excurse the same child
    P1->>V1: submit
    V1--xP1: Unavailable
    P1-->>F: Trouble(snagged, child at submit)
    Note over F: print_outages = 3, stage :reprint
    F->>P2: reprint: excurse
    P2->>V2: submit
    V2-->>P2: job id
    Note over P2: await_print: wait for 30 s
    P2-->>F: waiting
    F-->>J: waiting, and a job is booked for wake_at
```

Each print run is held in its own snapshot member, for the reason the chapter
on excursions gave: a child that can stop is held by its parent. The table has
a column for each.

<!-- snippet: examples/smallpress/db/migrate/20260701000002_hold_second_print_run_in_fulfillments.rb @ advanced-01 -->
```ruby
class HoldSecondPrintRunInFulfillments < ActiveRecord::Migration[8.1]
  def change
    add_column :fulfillments, :print_outages, :text
    add_column :fulfillments, :reprint_run, :text
  end
end
```

The two print runs have separate ledgers. `submit_print_job` is declared
`unique_by: :order_id`, and the second run submits for the same order; its
ledger is empty, so the job goes out. The two shops key their jobs apart, so
the one idempotency key, the order's reference, serves both.

## The default ladder

A call with no `on_error:`, no block and no `rescue` gets a default. The
default is looked up on a ladder, and the most specific rung that says
anything wins.

| Rung | Written as |
|---|---|
| the call | `excurse(child, on_error: :return)`, or a block |
| the drive | `run.traverse(on_error: :return)` |
| an outfit put on the run | chapter 4 |
| the parent's class | `self.journey_default_on_error = :return` in the class body |
| the ambient outfit | chapter 4 |
| the gem | `:propagate` |

`:propagate` is the table at the head of this chapter. `:return` is the other
strategy the gem has. Every rung belongs to the parent or to whoever drives
it; no rung is the child's.

A class that sets `:return` for all its excursions must read every value that
comes back. Under `:propagate` a forgotten failure stops the run. Under
`:return` a call whose value is dropped goes on as if the child had finished.
Smallpress writes `on_error: :return` at the one call that matches on the
result, and leaves the class at the default.

## Recording the printer

Until now `confirm` wrote a vendor's name on the order before printing, chosen
by page count. The name is now known only when a print run finishes, so
`record_printing` takes it and is handed over by the stage that printed.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ advanced-01 -->
```ruby
  stage def confirm
    send_confirmation(order_id:)
  end
  # ...
  enact def record_printing!(order_id:, vendor:) = orders.find(order_id).record_printing(vendor)
```

A stage that waits is entered again at each wake, from the top. `excurse`
leaves the stage while the child waits, so the line after it runs once, when
the child has finished.

## The status page

A run on `reprint` has `print` in its log, so `past?(:print)` is true while
the second vendor is still printing. The page asks about the diversion first.

<!-- snippet: examples/smallpress/app/controllers/orders_controller.rb @ advanced-01 -->
```ruby
    elsif fulfillment.at?(:reprint) then "Your zines are being printed."
    elsif fulfillment.past?(:print) then "Your zines are printed and waiting for a shipping label."
```

## The specs

### On the bench

One provision answers `submit_print_job` for both children, because both ask
under the same name. `fail_at(..., once: true)` makes the first ask raise and
lets the second through.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ advanced-01 -->
```ruby
    it "turns to the second vendor when the first rejects the job" do
      retrace(to: :print)
      fail_at(:submit_print_job, with: PrintVendor::Rejected, once: true)

      run = continue(expect: :reprint)

      expect(run).not_to have_enacted(:start_cancellation)
    end

    it "prints at the second vendor, and records that it did" do
      retrace(to: :print)
      fail_at(:submit_print_job, with: PrintVendor::Rejected, once: true)
      provide submit_print_job: :submitted, print_job_id: job_id, time_print_requested: requested_at, print_status: :done
      continue(expect: :reprint)

      continue(expect: be_waiting)
      elapse 30
      run = continue(expect: :ship)

      expect(run).to have_enacted(:record_printing).with(order_id: order.id, vendor: "perfect-bound-press")
    end

    it "fails for the print run's reason, and starts a cancellation, when the second vendor rejects the job too" do
      retrace(to: :print)
      provide(:submit_print_job) { raise PrintVendor::Rejected }
      continue(expect: :reprint)

      run = continue(expect: be_failed)

      expect(run.error).to eq(:print_rejected)
      expect(run).to have_enacted(:start_cancellation).with(order_id: order.id)
    end
```

The bench does not say which vendor a child talked to; the handover of
`record_printing` does. Each branch of the `case` has an example. The two
about snags show the guard:

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ advanced-01 -->
```ruby
    it "snags twice while the first vendor is down, then turns to the second" do
      retrace(to: :print)
      fail_at(:submit_print_job, with: PrintVendor::Unavailable)

      2.times { continue(expect: be_snagged) }

      continue(expect: :reprint)
    end

    it "stays with the first vendor when it goes down after taking the job" do
      retrace(to: :waiting_for_the_printer)
      elapse 30
      fail_at(:print_status, with: PrintVendor::Unavailable)

      3.times do
        continue(expect: be_snagged)
        continue(expect: be_waiting)
        elapse 30
      end
    end
```

### Through the table

The model group runs the two real shops. "Misprint" has 10 pages: the first
shop rejects it and the second takes it.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ advanced-01 -->
```ruby
  context "when the first vendor rejects the job" do
    let(:zine) { create_zine(title: "Misprint", page_count: 10) }

    it "sends the job to the second vendor, and waits for it" do
      launch

      work_off_due_jobs

      expect(stored_run).to be_waiting
      expect(stored_run).to be_at_reprint
      expect(PrintVendor.jobs.count).to eq(0)
      expect(PerfectBoundPress.jobs.count).to eq(1)
      expect(enqueued_jobs.map { |job| job["arguments"].first }).to eq([ "Fulfillment" ])
    end

    it "holds its second print run across wakes, each in a run loaded afresh, and ships" do
      run = launch
      work_off_due_jobs

      travel 31.seconds
      expect(Fulfillment.find(run.id).traverse(wait: false)).to be_waiting
      expect(JSON.parse(row.reprint_run)).to include("cursor" => "await_print", "members" => include("vendor" => "perfect-bound-press"))

      travel PrintVendor.turnaround
      expect(Fulfillment.find(run.id).traverse(wait: false)).to be_succeeded
      expect(PerfectBoundPress.jobs.count).to eq(1)
      expect(order.reload.print_vendor).to eq("perfect-bound-press")
    end
  end
```

The last line of the first example reads the queue: one job, for the
fulfillment, and none for a cancellation. An order of "Errata Slip", 7 pages,
is rejected by both shops, and the example for it expects the cancellation
that every rejection used to start.

## State of the app

- Journeys: `Fulfillment`, with stages `charge`, `confirm`, `print`, `ship`,
  `send_shipping_notice` and the diversion `reprint`; `PrintRun`, built with a
  vendor's name, held by `Fulfillment` as `print_run` and `reprint_run`;
  `Cancellation`, unchanged.
- `lib/`: `PerfectBoundPress` is new. `PrintVendor` keeps jobs and outages
  apart for each subclass; `print_vendor_jobs` has a `vendor` column.
- `fulfillments` has two new columns, `print_outages` and `reprint_run`.
- `Order#record_printing` takes the vendor's name.
- Seeds: "Errata Slip", 7 pages, which neither shop prints.
- Specs: 172 examples.
