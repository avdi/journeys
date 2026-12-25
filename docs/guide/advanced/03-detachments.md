# 3. Detachments

This chapter prints each title of an order as a job of its own. `Fulfillment`
detaches one `PrintRun` per line item, rejoins them all in one stage, and
holds them in its row while they are at the printer. One title the first
vendor refuses goes to the second vendor; the titles that printed are kept.
The chapter measures what the detachment saves over one excursion after
another, and states when the parent hears of a refusal.

## Where the app stands

A `PrintRun` prints an order. It sends every line item to one vendor as one
job, and `Fulfillment` excurses one run, or two when the first vendor refuses.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ advanced-02 -->
```ruby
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
```

The first vendor staples, and prints page counts that are multiples of four.
An order of "Moss Atlas" (24 pages) and "Misprint" (10 pages) is refused
whole, and both titles go to the second vendor. The refusal belongs to one
title. The unit of work is the title, not the order.

## One run for one title

`PrintRun` takes a line item where it took an order.

<!-- snippet: examples/smallpress/app/journeys/print_run.rb @ advanced-03 -->
```ruby
  snapshot :line_item_id, :vendor, :job_id, requested_at: Time

  fail_on PrintVendor::Rejected, reason: :print_rejected

  attr_reader :line_item_id, :vendor

  def initialize(line_item_id:, vendor:)
    @line_item_id = line_item_id
    @vendor = vendor
  end

  private

  stage def submit
    item = need(:line_item, @line_item_id)
    submit_print_job(line_item_id: @line_item_id, order_reference: item.order.reference, items: [ item.print_item ], idempotency_key: item.reference)
    @job_id = need(:print_job_id, item.reference) or error!(:print_job_not_found)
    @requested_at = time_print_requested
  end
```

<!-- snippet: examples/smallpress/app/journeys/print_run.rb @ advanced-03 -->
```ruby
  need(:line_item) { |id| line_items.find(id) }
  # ...
  companion(:line_items, queries: %i[find]) { LineItem }
  # ...
  docket unique_by: :line_item_id, to: Symbol
  transact def submit_print_job!(line_item_id:, order_reference:, items:, idempotency_key:)
    print_vendor.submit(order_reference:, items:, idempotency_key:).then { :submitted }
  end
```

The need `line_item` is asked by id, as `print_status` is asked by job id. A
spec of the parent will answer it once per title.

The vendor's idempotency key was the order's reference. Several jobs for one
order need several keys, so a line item has a reference of its own.

<!-- snippet: examples/smallpress/app/models/line_item.rb @ advanced-03 -->
```ruby
  def reference
    "#{order.reference}-#{id}"
  end

  def print_item
    { title: zine.title, page_count: zine.page_count, quantity: quantity }
  end
```

The vendor that printed a title is recorded on the line item, and
`Order#print_items` is gone.

<!-- snippet: examples/smallpress/app/models/order.rb @ advanced-03 -->
```ruby
  def record_printing(line_item_id, vendor)
    line_items.find(line_item_id).update!(print_vendor: vendor)
  end
```

<!-- snippet: examples/smallpress/db/migrate/20260801000001_hold_print_runs_in_fulfillments.rb @ advanced-03 -->
```ruby
class HoldPrintRunsInFulfillments < ActiveRecord::Migration[8.1]
  def change
    add_column :fulfillments, :print_runs, :text

    remove_column :fulfillments, :print_run, :text
    remove_column :fulfillments, :reprint_run, :text

    add_column :line_items, :print_vendor, :string
    remove_column :orders, :print_vendor, :string
  end
end
```

`Fulfillment` held one run in `print_run` and another in `reprint_run`. It now
holds a list.

## One after another

The parent needs a run per title. Everything it takes to write that is in
earlier chapters: a held member
([refactoring](../refactoring/07-excursions.md),
[from scratch](../from-scratch/08-excursions.md)) and `excurse`. The member is
an array of journeys, declared with the element's class in brackets.

```ruby
  snapshot :print_outages, print_runs: [ PrintRun ]

  stage def print
    @print_runs ||= order.line_item_ids.map { |line_item_id| PrintRun.new(line_item_id:, vendor: FIRST_VENDOR) }
    @print_runs.each { |print_run| excurse(print_run) unless print_run.over? }
    @print_runs.each { |print_run| record_printing(order_id:, line_item_id: print_run.line_item_id, vendor: print_run.vendor) }
  end
```

`excurse` refuses a child that has finished (`journey already finished
(PrintRun)`), and the stage runs again at every wake, hence `unless
print_run.over?`.

This ships an order. It is also slow, and the reason is in the second line. An
excursion that waits parks its parent on the spot. The first run submits its
job and waits 30 seconds; the stage stops there, and the second run has not
been driven. It is driven for the first time when the first run has finished.

An order of three titles, with the vendor's turnaround at 20 minutes and a
poll every 30 seconds, run through the job queue with the clock moved by hand:

| | Jobs submitted at (seconds) | Order shipped at | Jobs performed |
|---|---|---|---|
| `excurse`, one after another | 0, 1230, 2430 | 3630 s | 122 |
| `detach` and `rejoin` | 0, 0, 0 | 1230 s | 42 |

The three print jobs do not depend on each other. The loop of excursions has
no way to say so.

## Detach and rejoin

`detach` takes what `excurse` takes, and builds the same child in the same
way: it travels with the parent's companions and outfit. Then it hands the
child back without driving it.

`rejoin` takes the children and drives them. It attempts every child before it
decides anything. When all have finished it returns them, in the order given.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ advanced-03 -->
```ruby
  stage def print
    @print_runs ||= order.line_item_ids.map { |line_item_id| detach(PrintRun, line_item_id:, vendor: FIRST_VENDOR) }

    case rejoin(@print_runs, on_error: :return)
    in Muster(troubled:)
      troubled.each { |trouble| answer(trouble) }
      stage :print
    in Array => print_runs
      print_runs.each { |print_run| record_printing(order_id:, line_item_id: print_run.line_item_id, vendor: print_run.vendor) }
    end
  end
```

Leave the `Muster` arm for the next section. Without it the stage is two
statements: detach a run per title, then rejoin them and record each one.

A child that waits does not stop the roll. `rejoin` drives the first run until
it parks, then the second, then the third. Each has submitted its job by then.
Only when every child has had its turn does `rejoin` look at who is still
waiting, and it parks the parent on the earliest of their wakes. Thirty
seconds later the job loads the parent, the stage runs again, and `rejoin`
calls the roll again: a child that has finished is not driven, and a child
that waits is asked once more.

```mermaid
sequenceDiagram
    participant F as Fulfillment, stage print
    participant A as PrintRun, Moss Atlas
    participant B as PrintRun, Night Bus
    participant V as PrintVendor
    Note over F: job 1
    F->>A: detach
    F->>B: detach
    F->>A: rejoin drives
    A->>V: submit
    A-->>F: waits 30 s
    F->>B: rejoin drives
    B->>V: submit
    B-->>F: waits 30 s
    Note over F: parks on the earliest wake, row holds both runs
    Note over F: job 2, 30 s later, runs loaded from the row
    F->>A: rejoin drives
    A->>V: status
    V-->>A: done
    A-->>F: finished
    F->>B: rejoin drives
    B->>V: status
    V-->>B: printing
    B-->>F: waits 30 s
    Note over F: parks again
    Note over F: job 3
    F->>B: rejoin drives, Moss Atlas is not driven again
    B->>V: status
    V-->>B: done
    B-->>F: finished
    Note over F: rejoin returns both runs
```

<!-- diagram: traveler : a party of travelers on one road, labelled "Fulfillment", arriving at a signpost labelled "print". At the signpost the party splits: three travelers leave on three separate side paths, each labelled "PrintRun" with a title beneath it ("Moss Atlas", "Misprint", "Night Bus"), while one figure labelled "Fulfillment" stays at the signpost and waits. Each side path has two stops, "submit" and "await_print", and passes a building labelled "staple-and-fold". The middle path ("Misprint") is turned back at the building and is redrawn as a second path, also labelled "PrintRun, Misprint", that passes a different building labelled "perfect-bound-press". All three paths bend back and meet at a second signpost labelled "rejoin", where the party is whole again and the single road goes on to a stop labelled "ship". -->

### Nothing here is concurrent

The three jobs are at the vendor at the same time. The three runs are not
running at the same time. One job, one thread: `rejoin` drives the first run
until it parks, and only then the second. What the detachment changed is where
a wait stops the work. A wait inside an excursion stops the parent's stage. A
wait inside a detached child stops that child.

That is enough here, because `JourneyJob` never sleeps. A run that waits goes
back to its row, and the wait is spent in the queue. Where a drive does sleep,
the order in which children sleep matters, and that is chapter 4.

## Holding the party

The runs must outlive the job that detached them. They are a snapshot member,
so they are written to the row whenever the parent parks, and read back when
it is loaded: this is the held child of the earlier chapters, in the plural.

```ruby
  snapshot :print_outages, print_runs: [ PrintRun ]
```

After the first job the column `fulfillments.print_runs` holds a JSON array
with one entry per run: its cursor, its log, its own members (`line_item_id`,
`vendor`, `job_id`, `requested_at`) and its wait.

`@print_runs ||=` is what keeps the second job from detaching three new runs.
On the first pass the member is `nil` and the runs are built. On every later
pass the member holds the restored runs, and `rejoin` is given those. A
restored run was not detached by this object, and `rejoin` does not care: it
takes any journeys.

Leave `print_runs` out of the declaration and the first job looks the same:
three runs, three print jobs, a parked parent. The second job loads a parent
with no `@print_runs` and detaches three new runs. Each submits again, is
told by the vendor's idempotency key that its job exists, and waits 30
seconds before its first question. So does the next three. Run that way for
100 wakes, the order is still at `print`, waiting, with three jobs at the
vendor long since done. No run ever lives to ask. The gem complains of an
excursion that waits in a child its durable parent does not hold. It does not
check a detachment, and nothing warns of this.

## One refusal

`rejoin` decides nothing until every child has been attempted. When some came
back failed or snagged, what the parent gets depends on how it asked, and the
choices are those of `excurse` in chapter 1.

Asked plainly, `rejoin` raises. A failed child raises `ChildFailed`, as a
failed excursion does, and the exception carries the child.

```ruby
  stage def print
    @print_runs ||= order.line_item_ids.map { |line_item_id| detach(PrintRun, line_item_id:, vendor: FIRST_VENDOR) }

    rejoin(@print_runs).each { |print_run| record_printing(order_id:, line_item_id: print_run.line_item_id, vendor: print_run.vendor) }
  rescue ChildFailed => failure
    raise unless failure.reason == :print_rejected && failure.child.vendor == FIRST_VENDOR

    send_elsewhere(failure.child)
    stage :print
  end
```

`send_elsewhere` puts a new run in the refused run's place:

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ advanced-03 -->
```ruby
  def send_elsewhere(print_run)
    @print_runs[@print_runs.index(print_run)] = detach(PrintRun, line_item_id: print_run.line_item_id, vendor: SECOND_VENDOR)
  end
```

The stage then names itself as the next stage, and the next pass rejoins a
party of the same size with one new member. The runs that finished are still
in the array. `rejoin` returns them without driving them.

This version reroutes a refused title, and the specs for that pass with it.
Eight others fail: the ones about an outage and about calling the order off.
An exception names one child. Two titles refused at once take two passes. A
snagged child raises its own error, not `ChildFailed`, and that error does not
say which run it came from; the app's rule for an outage needs to know.

`on_error: :return` hands back the whole roll instead: a `Muster`, with the
children that finished in `arrived` and a `Trouble` for each of the others in
`troubled`. A `Trouble` is the same object chapter 1 matched on, and it
carries the child.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ advanced-03 -->
```ruby
    case rejoin(@print_runs, on_error: :return)
    in Muster(troubled:)
      troubled.each { |trouble| answer(trouble) }
      stage :print
    in Array => print_runs
      print_runs.each { |print_run| record_printing(order_id:, line_item_id: print_run.line_item_id, vendor: print_run.vendor) }
    end
  end

  def answer(trouble)
    case trouble
    in Trouble(failed: true, reason: :print_rejected, child:) if child.vendor == FIRST_VENDOR then send_elsewhere(child)
    in Trouble(failed: true, reason:) then call_off(reason)
    in Trouble(reason: PrintVendor::Unavailable => outage, child:) if child.vendor == FIRST_VENDOR && child.at?(:submit) then sit_out(outage, child)
    in Trouble(reason:) then error!(reason)
    end
  end
```

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ advanced-03 -->
```ruby
  def sit_out(outage, print_run)
    @print_outages = @print_outages.to_i + 1
    @print_outages > OUTAGES_ALLOWED ? send_elsewhere(print_run) : error!(outage)
  end
```

A clean rejoin returns the array, not a `Muster` with nothing in `troubled`,
so the two arms of the `case` are told apart by class.

`answer` is the table of chapter 1, one trouble at a time. The rows are the
same four. The first and third now end in `send_elsewhere` where they named
the diversion `reprint`, and they ask which vendor the child was at, because
a run at the second vendor that is refused has nowhere left to go. The
diversion is deleted. A title at the second vendor is one more member of the
same party, in the same stage.

```mermaid
flowchart TD
    roll["rejoin drives every run that is not over"] --> waiting{"does any run wait?"}
    waiting -- yes --> park["Fulfillment waits on the earliest wake"]
    park -. "the job, at the wake" .-> roll
    waiting -- no --> trouble{"did any run fail or snag?"}
    trouble -- no --> record["record_printing for each run, on to ship"]
    trouble -- yes --> answer["answer each Trouble"]
    answer -- "print_rejected at the first vendor" --> elsewhere["send_elsewhere, then stage :print"]
    elsewhere --> roll
    answer -- "any other failure" --> off["call_off: start the cancellation, fail"]
    answer -- "a snag" --> snag["error!, the job is retried"]
    snag -. "the job's retry" .-> roll
```

### When the parent hears

The second box of that picture is a rule of the gem. While any member of the
party waits, `rejoin` parks the parent and returns nothing: no `Muster`, no
exception. A run the vendor refused at `submit` has failed within a second of
the order being placed. The parent learns of it when the last of the other
runs has finished.

For an order of "Moss Atlas", "Misprint" and "Night Bus" with a 20 minute
turnaround, "Misprint" reaches the second vendor at about minute 20 and the
order ships at about minute 40. The refused run sits in the row all that time, failed,
with its reason.

A parent that must act on the first refusal cannot do it with one `rejoin`
over the whole party. It can rejoin each child alone, which brings back one
after another.

### Two repairs to the gem

Writing this chapter found two defects in holding a party across a reload.
Both are fixed in the gem, each with a spec.

- A member declared `[ PrintRun ]` and never assigned came back from the row
  as `[]`, so `@print_runs ||=` built nothing and the order "printed" at
  once. An unassigned array member now comes back `nil`.
- A child's reason came back from JSON as the String `"print_rejected"`, so
  `reason: :print_rejected` stopped matching after a reload. A Symbol reason
  now comes back a Symbol.

A third change made the rule above true: a `rejoin` over a waiting member in
a job used to snag the parent with a `TypeError`.

## The specs

### On the bench

The travelog and the examples for an order of one title are those of chapter
2, with `line_item` provided beside `order`. An order of two titles needs the
bench to tell the runs apart, and the needs asked by id do that.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ advanced-03 -->
```ruby
    context "with two titles" do
      provide(:order) { create_order_of(create_zine, create_zine(title: "Night Bus")) }

      let(:moss_atlas) { order.line_items.first }
      let(:night_bus) { order.line_items.last }

      before do
        [ moss_atlas, night_bus ].each do |item|
          provide(:line_item, item.id) { item }
          provide(:print_job_id, item.reference) { "pj_#{item.id}" }
        end
        provide submit_print_job: :submitted, time_print_requested: requested_at
      end

      def status(item, answer) = provide(:print_status, "pj_#{item.id}") { answer }
```

`provide(:line_item, item.id)` answers the run that asks for that line item,
and no other. `status` does the same for the vendor's answer about one job.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ advanced-03 -->
```ruby
      it "goes on waiting while one title is still at the printer" do
        retrace(to: :print)
        continue(expect: be_waiting)
        elapse 30
        status(moss_atlas, :done)
        status(night_bus, :printing)
        provide time_print_checked: requested_at + 30

        run = continue(expect: be_waiting)

        expect(run).to be_at_print
        expect(run).not_to have_enacted(:record_printing)
      end
```

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ advanced-03 -->
```ruby
      it "sends a rejected title to the second vendor, and keeps the title that printed" do
        retrace(to: :print)
        continue(expect: be_waiting)
        elapse 30
        status(moss_atlas, :done)
        status(night_bus, :rejected)
        continue(expect: :print)

        continue(expect: be_waiting)
        elapse 30
        status(night_bus, :done)
        run = continue(expect: :ship)

        expect(run).to have_enacted(:record_printing).with(order_id: order.id, line_item_id: moss_atlas.id, vendor: "staple-and-fold")
        expect(run).to have_enacted(:record_printing).with(order_id: order.id, line_item_id: night_bus.id, vendor: "perfect-bound-press")
        expect(run).not_to have_enacted(:start_cancellation)
      end
```

The first `continue(expect: :print)` is the pass that answers the trouble: the
stage ends by naming itself. The next pass drives the new run to its wait.

An enactment has no id to be asked by, so the bench cannot refuse one title's
`submit_print_job` and accept the other's. The example refuses at the status
check. A refusal at `submit` for one title among several is shown against the
real tables.

### Through the row

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ advanced-03 -->
```ruby
  context "with three titles, one of which the first vendor rejects" do
    let(:order) { create_order_of(create_zine, create_zine(title: "Misprint", page_count: 10), create_zine(title: "Night Bus", page_count: 40)) }

    def wake
      Fulfillment.find(stored_run.id).traverse(wait: false)
    end

    it "submits a job for each title the vendor takes, in one job of its own, and parks once" do
      launch

      work_off_due_jobs

      expect(stored_run).to be_waiting
      expect(PrintVendor.jobs.pluck(:order_reference)).to eq([ order.reference, order.reference ])
      expect(held_print_runs.map { |held| [ held["cursor"], held["failed"] ] })
        .to eq([ [ "await_print", false ], [ "submit", true ], [ "await_print", false ] ])
      expect(enqueued_jobs.map { |job| job["arguments"] }).to eq([ [ "Fulfillment", stored_run.id ] ])
    end

    it "holds the refusal, with its reason, until the other titles are printed" do
      launch
      work_off_due_jobs

      travel 31.seconds
      expect(wake).to be_waiting

      expect(PerfectBoundPress.jobs.count).to eq(0)
      expect(Fulfillment.find(stored_run.id).instance_variable_get(:@print_runs).map(&:error)).to eq([ nil, :print_rejected, nil ])
    end

    it "sends the rejected title to the second vendor, keeps the two that printed, and ships all three" do
      launch
      work_off_due_jobs

      travel PrintVendor.turnaround + 1.second
      expect(wake).to be_waiting
      expect(held_print_runs.map { |held| [ held["cursor"], held.dig("members", "vendor") ] })
        .to eq([ [ "finished", "staple-and-fold" ], [ "await_print", "perfect-bound-press" ], [ "finished", "staple-and-fold" ] ])

      travel PrintVendor.turnaround + 1.second
      expect(wake).to be_succeeded

      expect(order.line_items.reload.map(&:print_vendor)).to eq(%w[staple-and-fold perfect-bound-press staple-and-fold])
      expect(PrintVendor.jobs.count).to eq(2)
      expect(PerfectBoundPress.jobs.count).to eq(1)
      expect(ShippingCarrier::Label.count).to eq(1)
    end
  end
```

`wake` loads the run from its row each time, so every pass of `print` in
these examples works on restored runs. The second example reads the restored
reason and gets the Symbol. The third shows the party after the answer: two
finished runs kept where they were, and a new one in the middle.

One job is enqueued for the whole party, addressed to `Fulfillment`. The
detached runs have no rows and no jobs of their own.

### What the bench does not do

Until now one example of the parent canned the print run
(`current_scout.can(:print_run) { ... }`). A can is addressed by the name of
an excursion, and a detachment has none, so that example is gone. The
parent's examples provide the child's needs.

## State of the app

- Journeys: `Fulfillment` detaches one `PrintRun` per line item in `print`
  and rejoins them there. Its diversion `reprint` is deleted; `answer` and
  `send_elsewhere` are new, and `sit_out` takes the run. Its members are
  `print_outages` and `print_runs`. `PrintRun` is given `line_item_id:` and
  `vendor:`, and has the need `line_item` and the companion `line_items`
  where it had `order` and `orders`.
- Models: `LineItem#reference` and `LineItem#print_item` are new;
  `Order#record_printing` takes a line item's id; `Order#print_items` is
  deleted.
- Tables: `fulfillments.print_runs` replaces `print_run` and `reprint_run`;
  `line_items.print_vendor` replaces `orders.print_vendor`.
- The status page reads `at?(:print)` where it read `at?(:reprint)`.
- Specs: 195 examples. `spec/models/line_item_spec.rb` is new.
- The gem: three repairs, described above.
