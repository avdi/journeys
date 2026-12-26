# 12. Changing a journey with runs in flight

A durable run outlives the process that started it. It also outlives the code
that started it. An order placed on Monday is at the printer when Tuesday's
deploy goes out, and the job that wakes it on Tuesday loads Monday's row with
Tuesday's class.

```mermaid
sequenceDiagram
    participant Old as Monday's code
    participant Row as fulfillments row
    participant New as Tuesday's code
    Old->>Row: write: stage, snapshot, ledger
    Note over Old,New: deploy
    New->>Row: find
    Row-->>New: Monday's stage, snapshot, ledger
    New->>New: run the stage of that name, as it is written today
```

This chapter takes the changes a journey class commonly undergoes and asks
of each what happens to a row written before it. The answer is shown each
time by a spec that stores a row as the earlier code wrote it and wakes it
with the code of today. Smallpress gains one thing: `Fulfillment` weighs the
parcel before it buys the label.

## What a stored run holds

An order of two titles, a few seconds after it was paid. This is its row in
`fulfillments`, written by the app as chapter 11 left it. The two JSON
columns are laid out for reading.

```
id: 1
order_id: 1
log: ["embark"]
stage: "print"
error_message: nil
abandonment_reason: nil
failed: false
enacted: {}
snapshot_schema_version: 1
lock_version: 2
ended_at: nil
wake_key: "after 30s"
wake_at: 2026-03-01 09:00:30.000000000 UTC +00:00
wake_description: "after 30s"
print_outages: "null"
print_runs: [
  {
    "cursor": "await_print",
    "log": ["embark", "submit"],
    "error": null,
    "reason": false,
    "failed": false,
    "members": {
      "line_item_id": 1,
      "vendor": "staple-and-fold",
      "job_id": "pj_224982f15006",
      "requested_at": "2026-03-01T09:00:00.000000000Z"
    },
    "version": 1,
    "enacted": {
      "submit_print_job": { "1": ["2026-03-01T09:00:00Z", "submitted"] }
    },
    "wait": {
      "wake_key": "after 30s",
      "wake_at": "2026-03-01T09:00:30+00:00",
      "description": "after 30s"
    }
  },
  { ... the second title, the same shape ... }
]
print_tally: {
  "cursor": "hear",
  "log": ["embark"],
  "error": null,
  "reason": false,
  "failed": false,
  "members": { "order_id": 1, "awaited": 2 },
  "version": 1,
  "enacted": {},
  "wait": {
    "wake_key": "mail matching PrintRun::Printed",
    "wake_at": null,
    "description": "mail matching PrintRun::Printed"
  }
}
```

Three things in it are written by one version of the class and read by the
next.

- **A stage name.** `stage` is the stage the run will attempt next. `log`
  lists the stages it has left. Both hold names, as strings. Nothing in the
  row says where in the class a name stands.
- **A snapshot.** Each member the class declares with `snapshot` has a
  column, and the column holds the member's value as JSON. A child held by
  value, as the print runs are, is a whole run inside its parent's column:
  its own cursor, log, members and version.
- **A ledger.** `enacted` holds, for each effect with a `unique_by:`, the
  keys it has been handed over under and what it answered. The first print
  run has submitted its job under key `1`.

```mermaid
flowchart TD
    Row[a row of fulfillments] --> Pos[stage and log: names of stages]
    Row --> Snap[member columns: the snapshot]
    Row --> Led[enacted: the ledger]
    Row --> Ver[snapshot_schema_version]
    Snap --> Child[print_runs: runs held by value]
    Child --> CPos[cursor and log]
    Child --> CSnap[members]
    Child --> CLed[enacted]
    Child --> CVer[version]
```

![The fulfillments row as a card, with brackets marking its position, its snapshot and its ledger; the print run held in print_runs is a smaller card with the same three brackets](../diagrams/record-advanced-12-stored-run.svg)

The code of the class is not in the row. A stage's body, the order of the
stages, the type of a member and the name of an effect all come from the
class that loads it.

## A spec that stores a run

A spec for a change needs a row the earlier code wrote. The earlier code is
not there to write it, so the spec writes the row itself, column by column:

```ruby
  it "ships, for a fulfillment stored on ship" do
    Fulfillment::Record.create!(order_id: order.id, stage: "ship", log: %w[embark print], enacted: "{}",
      snapshot_schema_version: 1, print_outages: "null", print_runs: "[]", print_tally: "null")

    Journeys::JourneyJob.perform_now("Fulfillment", Fulfillment::Record.sole.id)

    expect(order.reload.tracking_number).to be_present
  end
```

The row is the fixture. It is copied from a row the earlier code did write,
as the one above was, and it is not regenerated when the class changes: a
fixture built by calling the class would always agree with the class.

`spec/support/stored_runs.rb` keeps the rows of chapter 11's app in one
place.

<!-- snippet: examples/smallpress/spec/support/stored_runs.rb @ advanced-12 -->
```ruby
# Rows as earlier code of the app wrote them, for examples that load one with the code of today.
module StoredRuns
  def store_fulfillment(order, **columns)
    Fulfillment::Record.create!(order_id: order.id, enacted: "{}", snapshot_schema_version: 1, **columns).then { |row| Fulfillment.find(row.id) }
  end

  def fulfillment_at_the_printer(order, submitted_at:)
    store_fulfillment(order, stage: "print", log: %w[embark], print_outages: "null",
      print_runs: order.line_items.map { |item| print_run_at_the_printer(item, submitted_at:) }.to_json,
      print_tally: tally_awaiting(order, order.line_items.size).to_json,
      wake_key: "after 30s", wake_at: submitted_at + 30, wake_description: "after 30s")
  end

  def fulfillment_printed(order)
    store_fulfillment(order, stage: "ship", log: %w[embark print], print_outages: "null",
      print_runs: order.line_items.map { |item| print_run_finished(item) }.to_json,
      print_tally: tally_awaiting(order, 0).merge(cursor: "finished", log: %w[embark hear arrive], wait: nil).to_json)
  end
```

`print_run_at_the_printer` is the print run of the row above, with
`requested_at` and `"version": 1`:

<!-- snippet: examples/smallpress/spec/support/stored_runs.rb @ advanced-12 -->
```ruby
  def print_run_at_the_printer(item, submitted_at:)
    job_id = PrintVendor.submit(order_reference: item.order.reference, items: [ item.print_item ], idempotency_key: item.reference)
    { cursor: "await_print", log: %w[embark submit], error: nil, reason: false, failed: false,
      members: { line_item_id: item.id, vendor: "staple-and-fold", job_id:, requested_at: submitted_at.utc.iso8601(9) },
      version: 1, enacted: { submit_print_job: { item.id.to_s => [ submitted_at.utc.iso8601, "submitted" ] } },
      wait: { wake_key: "after 30s", wake_at: (submitted_at + 30).iso8601, description: "after 30s" } }
  end
```

The examples of this chapter are in `spec/journeys/stored_runs_spec.rb`.
Each stores a run and wakes it as the job does.

<!-- snippet: examples/smallpress/spec/journeys/stored_runs_spec.rb @ advanced-12 -->
```ruby
RSpec.describe "Runs stored by earlier code", type: :model do
  let(:order) { create_order_of(create_zine, create_zine(title: "Night Bus")) }
  let(:row) { Fulfillment::Record.find_by!(order_id: order.id) }

  before { travel_to Time.utc(2026, 3, 1, 9, 0) }

  def wake(run) = Journeys::JourneyJob.perform_now("Fulfillment", run.id)
```

## Adding a snapshot member

The shop has sent out parcels with a copy missing. The packing desk has a
scale, and `Fulfillment` is to weigh each parcel, refuse a light one, and buy
the label for the weight on the scale. The weight is read in one stage and
used in the next, so the run has to hold it.

**The code.** The member is declared beside the others:

```ruby
  snapshot :print_outages, :parcel_weight_grams, print_runs: [ PrintRun ], print_tally: PrintTally
```

**The guardrail fires.** The first `Fulfillment` the app builds or finds,
in a spec, a console or a job:

```
Journeys::Journey::ConfigurationError: Fulfillment in Fulfillment::Record: declared with no column: parcel_weight_grams
```

**Why.** A member with no column would be held for as long as the process
lived and dropped at the first write. The run would weigh the parcel, wait,
wake in another process and find no weight. The gem cannot keep what the
table has no place for, and it says so before any run is loaded.

**The rewrite.** A migration, deployed with the declaration or before it.

<!-- snippet: examples/smallpress/db/migrate/20261201000001_hold_parcel_weight_in_fulfillments.rb @ advanced-12 -->
```ruby
class HoldParcelWeightInFulfillments < ActiveRecord::Migration[8.1]
  def change
    add_column :fulfillments, :parcel_weight_grams, :text
  end
end
```

The column is nullable and has no default. A row written before the
migration holds `NULL` in it, and a run loaded from that row has
`@parcel_weight_grams` equal to `nil`. A new member needs no more than this.
The class did not have to say that the snapshot changed: an added member
reads as `nil` from every earlier row.

A column with no member is not an error. The gem reads the columns the class
declares and leaves the others alone.

## Adding a stage

**The change.** A stage between `print` and `ship` weighs the parcel, and
`ship` buys the label for that weight.

```ruby
  stage def check_quality
    @parcel_weight_grams = weight_on_the_scale
    call_off(:parcel_short) if @parcel_weight_grams < order.weight_grams
  end

  stage def ship
    label = excurse(LabelPurchase, order_id:, weight_grams: @parcel_weight_grams, retry_on: LABEL_RETRIES).label
    record_shipment(order_id:, label_id: label.id, tracking_number: label.tracking_number, shipped_at: time_shipped)
  rescue ChildFailed => failure
    error!(failure.reason)
  end
```

`weight_on_the_scale` is a need, read from a new companion.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ advanced-12 -->
```ruby
  need(:weight_on_the_scale) { scale.weigh(order_id) }
  need(:time_shipped, default_of: :now)

  companion(:scale, queries: %i[weigh]) { PackingScale }
```

The examples that walk the new stage provide the need, and one group passes
it through to the simulated scale:

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ advanced-12 -->
```ruby
  describe "checking the parcel" do
    it "passes a parcel that weighs what its copies weigh" do
      walk(:check_quality, expect: :ship)
    end

    it "fails, and starts a cancellation, when the parcel is light" do
      provide weight_on_the_scale: 48

      run = walk(:check_quality, expect: be_failed)

      expect(run.error).to eq(:parcel_short)
      expect(run).to have_enacted(:start_cancellation).with(order_id: order.id)
    end
```

These pass. Every one of them starts a run with today's class.

**A run stored before it.** Two runs were in flight at the deploy. One was
at the printer and one had finished printing and was stored on `ship`,
waiting out a rate limit.

<!-- snippet: examples/smallpress/spec/journeys/stored_runs_spec.rb @ advanced-12 -->
```ruby
  context "with a fulfillment stored at the printer, before the parcel was checked" do
    let!(:run) { fulfillment_at_the_printer(order, submitted_at: Time.current) }

    it "is weighed on its way to shipping" do
      travel PrintVendor.turnaround + 1.minute

      wake(run)

      expect(row.log).to eq(%w[embark print check_quality ship send_shipping_notice arrive])
      expect(ShippingCarrier::Label.sole.weight_grams).to eq(96)
    end
```

<!-- snippet: examples/smallpress/spec/journeys/stored_runs_spec.rb @ advanced-12 -->
```ruby
  context "with a fulfillment stored on ship, before the parcel was checked" do
    let!(:run) { fulfillment_printed(order) }

    it "goes back to be weighed, and then ships" do
      wake(run)

      expect(row.log).to eq(%w[embark print ship check_quality ship send_shipping_notice arrive])
      expect(order.reload.tracking_number).to be_present
    end

    it "does not ship a parcel that is light" do
      PackingScale.simulate_missing_copy

      wake(run)

      expect(Fulfillment.find(run.id).error).to eq(:parcel_short)
      expect(ShippingCarrier::Label.count).to eq(0)
    end
  end
```

The run at the printer passes. The run stored on `ship` does not:

```
  1) Runs stored by earlier code with a fulfillment stored on ship, before the parcel was checked goes back to be weighed, and then ships
     Failure/Error: expect(row.log).to eq(%w[embark print ship check_quality ship send_shipping_notice arrive])

       expected: ["embark", "print", "ship", "check_quality", "ship", "send_shipping_notice", "arrive"]
            got: ["embark", "print"]

       (compared using ==)

  2) Runs stored by earlier code with a fulfillment stored on ship, before the parcel was checked does not ship a parcel that is light
     Failure/Error: expect(Fulfillment.find(run.id).error).to eq(:parcel_short)

       expected: :parcel_short
            got: "ActiveRecord::NotNullViolation"

       (compared using ==)
```

The order does not ship. The label is bought with no weight, the purchase
fails, and the job tries it again at every retry.

**Why.** The row says `stage: "ship"`, and the run goes on from the stage of
that name. A run finishes a stage and is stored on the next one by name; it
does not walk the stages that stand before that name in today's class. The
run at the printer was stored on `print`, and after `print` today's class
names `check_quality`. The run on `ship` had already left the place where
the new stage was put.

**The safe way.** A stage that depends on an earlier stage's work says so,
and sends the run back for it.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ advanced-12 -->
```ruby
  stage def check_quality
    @parcel_weight_grams = weight_on_the_scale
    call_off(:parcel_short) if @parcel_weight_grams < order.weight_grams
  end

  stage def ship
    return stage(:check_quality) unless @parcel_weight_grams

    label = excurse(LabelPurchase, order_id:, weight_grams: @parcel_weight_grams, retry_on: LABEL_RETRIES).label
```

Both examples pass. The log of the stored run reads `embark print ship
check_quality ship send_shipping_notice arrive`: it entered `ship`, was sent
back, was weighed, and shipped.

```mermaid
stateDiagram-v2
    [*] --> print
    print --> check_quality
    check_quality --> ship
    check_quality --> failed: parcel_short
    ship --> check_quality: no weight held
    ship --> send_shipping_notice
    send_shipping_notice --> [*]
    note right of ship
        a row stored on ship
        before the deploy
        enters here
    end note
```

The guard reads the snapshot and not the log. The stage needs a weight, and
it asks for the weight.

## Renaming a stage

The lessons from here to the print run's deadline are tried on a copy of the
app. Smallpress keeps the names and the order it has.

**The code.** `ship` buys a label and records it; the parcel leaves later.
Someone renames the stage for what it does.

```ruby
  stage def dispatch
    return stage(:check_quality) unless @parcel_weight_grams
    # ...
  end
```

The journey spec is edited to walk `:dispatch` and passes. Two stored runs
are tried:

```ruby
  context "with a fulfillment stored on ship" do
    let!(:run) { fulfillment_printed(order) }

    it "ships" do
      wake(run)

      expect(order.reload.tracking_number).to be_present
    end
  end

  context "with a fulfillment that shipped" do
    let!(:run) { store_fulfillment(order, stage: "finished", log: %w[embark print ship send_shipping_notice arrive], ended_at: Time.current) }

    it "knows that it shipped" do
      expect(run).to be_past_dispatch
    end
  end
```

**The guardrail fires.**

```
  1) Runs stored by earlier code with a fulfillment stored on ship ships
     Failure/Error: def wake(run) = Journeys::JourneyJob.perform_now("Fulfillment", run.id)

     Journeys::Journey::StageError:
       unknown stage :ship for Fulfillment

  2) Runs stored by earlier code with a fulfillment that shipped knows that it shipped
     Failure/Error: expect(run).to be_past_dispatch
       expected `#<Fulfillment id: 1, stage: :finished>.past_dispatch?` to be truthy, got false
```

The first is the gem's refusal. A `StageError` is not a `StandardError`, the
job does not retry it, and the row is left as it was: stored on `ship`, with
no job booked. The order waits until someone finds it. The second is not a
refusal. The run answers, and the answer is wrong.

**Why.** A stage name is data. The gem cannot tell a renamed stage from a
removed one, and it will not guess which of today's stages a stored name
meant. The log of a run that is over holds the names its stages had when it
walked them, and `past?` reads the log.

**The rewrite.** The old name stays in the class, as a diversion to the new
one. A diversion can be entered by name and is not on the route.

```ruby
  diversion def ship = stage(:dispatch)

  stage def dispatch
```

The stored run ships, with the log `embark print ship dispatch check_quality
dispatch send_shipping_notice arrive`. The second example still fails. No
declaration rewrites a log, so a reader that asks about the stage asks under
both names:

```ruby
      expect(run.past?(:dispatch) || run.past?(:ship)).to be(true)
```

The diversion can go when no row in flight is stored on `ship`. The second
name in the question can go when the rows that walked `ship` have been
archived (chapter 14). For a stage whose name is only imprecise, that is
more than the rename is worth, and the name people see can be changed where
it is shown.

## Reordering stages

`Cancellation` refunds the card and then voids the label.

<!-- snippet: examples/smallpress/app/journeys/cancellation.rb @ advanced-12 -->
```ruby
  stage def refund
    charge_id = need(:charge_id, order.reference)
    refund_charge(order_id:, charge_id:) if charge_id
  end

  stage def void
    label = need(:label, order.reference)
    void_unless_already_void(label) if label
  end
```

**The change.** The carrier begins to charge for a label voided late, and
the two stages are swapped in the file: `void`, then `refund`, then `close`.

**A run stored before it.** Two cancellations were in flight: one stored on
`refund` and one, a stage further on, stored on `void` with its refund in
the ledger.

```ruby
  it "refunds the card and voids the label, for a cancellation stored on refund" do
    store_cancellation(stage: "refund", log: %w[embark end_checkout end_fulfillment], enacted: ended_both.to_json)

    wake

    expect(PaymentGateway::Charge.sole.refunded_at).to be_present
    expect(ShippingCarrier::Label.sole.voided_at).to be_present
  end

  it "refunds the card once and voids the label, for a cancellation stored on void" do
    PaymentGateway.refund(charge)
    refunded = ended_both.merge(refund_charge: { order.id.to_s => [ "2026-03-01T09:00:00Z", "refunded" ] })
    store_cancellation(stage: "void", log: %w[embark end_checkout end_fulfillment refund], enacted: refunded.to_json)

    wake

    expect(row.reload.log).to eq(%w[embark end_checkout end_fulfillment refund void refund close arrive])
    expect(ShippingCarrier::Label.sole.voided_at).to be_present
  end
```

```
  1) Runs stored by earlier code refunds the card and voids the label, for a cancellation stored on refund
     Failure/Error: expect(ShippingCarrier::Label.sole.voided_at).to be_present
       expected `nil.present?` to be truthy, got false

2 examples, 1 failure
```

The cancellation stored on `refund` finished. Its log reads `embark
end_checkout end_fulfillment refund close arrive`. The customer has the
money and a cancellation notice, and the label is live.

**Why.** The run stored on `refund` went on from `refund`, and after
`refund` today's class names `close`. `void` now stands before the place the
run was stored at, so the run never came to it. Nothing failed: each stage
it ran did its work.

The run stored on `void` shows the other half. It ran `void`, and after
`void` today's class names `refund`, which it had already left. The stage
ran a second time. The card was refunded once, because `refund_charge` has a
`unique_by:` and the ledger held the key. A reorder runs some stages twice
for some runs, and the ledger is what makes that safe.

```mermaid
flowchart LR
    subgraph before [stored by the earlier code]
        R1[refund] --> V1[void] --> C1[close]
    end
    subgraph after [the class of today]
        V2[void] --> R2[refund] --> C2[close]
    end
    R1 -. "stored on refund: goes on to close, void is skipped" .-> R2
    V1 -. "stored on void: goes on to refund, which runs again" .-> V2
```

**The safe way.** The last stage asks the log whether the run has been
through the stage it skipped.

```ruby
  stage def close
    return stage(:void) unless past?(:void)

    record_cancellation(order_id:, cancelled_at: time_cancelled)
    send_cancellation_notice(order_id:)
  end
```

Both examples pass. The run stored on `refund` has the log `embark
end_checkout end_fulfillment refund close void refund close arrive`. The
guard asks the log here, where `ship` asked the snapshot, because `void`
leaves nothing in the snapshot to ask. The guard can go when no row is
stored on a stage between the two that moved.

A reorder is safe without a guard only when every stage that moved is safe
to skip, and every effect it makes carries a `unique_by:`.

## Removing a snapshot member

`Fulfillment` counts the vendor's outages in `@print_outages` and sends a
title elsewhere after the third.

**The change.** The count is thought to be unused, or is to be replaced, and
its name is taken out of the `snapshot` line. The column is left for a later
migration.

**A run stored before it.**

```ruby
  it "remembers the outages it has sat out" do
    run = fulfillment_at_the_printer(order, submitted_at: Time.current)
    row.update_columns(print_outages: "2")

    expect(Fulfillment.find(run.id).instance_variable_get(:@print_outages)).to eq(2)
  end
```

```
  1) Runs stored by earlier code remembers the outages it has sat out
     Failure/Error: expect(Fulfillment.find(run.id).instance_variable_get(:@print_outages)).to eq(2)

       expected: 2
            got: nil
```

**Why.** A load fills the members the class declares. The column holds `2`
and goes on holding it after the run's next write, and no run reads it. A
stage that still uses the variable starts its count again from nothing.
Nothing is said at the load: an instance variable the class does not declare
is, to the gem, a variable that lives for one process.

The diagnostic `unheld_state` ([chapter 9](09-guardrails-diagnostics.md))
reports the variable later, and only on some paths. It judges a stage that
commits or waits, and the stage that counts an outage snags. The count is
reported at the third outage, when `print` commits with it:

```
  2) Fulfillment printing snags twice while the first vendor is down, then turns to the second
     Failure/Error: continue(expect: :print)

     Journeys::Journey::Diagnostics::Complaint:
       Fulfillment left :print holding @print_outages, which is no field and no snapshot member, so a reload of this run loses it. Declare `snapshot :print_outages`, or `snapshot print_outages: { persist: false }` for a value a stage can build again
```

That is one example of the 76 in `fulfillment_spec.rb`. One other fails, the
one that takes the outages through the row.

**The safe way.** Take out the code that reads the member and leave the
declaration. Remove the declaration when no run in flight holds a value:

```ruby
Fulfillment::Record.journey_in_flight.where.not(print_outages: "null").count
```

Drop the column after that, in a deploy of its own. A column dropped while
the class declares its member is the refusal shown under "Adding a snapshot
member".

## Changing what a member holds

A print run holds the time its job was requested and fails when a poll finds
the job two hours past it. The vendors are to quote a deadline of their own,
so the run is to hold the deadline and not the time of the request.

**The change.**

```ruby
  snapshot :line_item_id, :vendor, :job_id, due_at: Time
```

```ruby
    @due_at = time_print_requested + ALLOWANCE
```

```ruby
    fail!(:print_overdue) if time_print_checked > @due_at
```

`PrintRun` is held by value. Its members have no columns, so there is no
migration, and nothing refuses the class.

**A run stored before it.**

<!-- snippet: examples/smallpress/spec/journeys/stored_runs_spec.rb @ advanced-12 -->
```ruby
    it "holds its print runs to the deadline they were given, and writes them as they are now held" do
      travel 10.minutes

      wake(run)

      expect(JSON.parse(row.print_runs)).to all(include("version" => 2, "members" => include("due_at" => "2026-03-01T11:00:00.000000000Z")))
      expect(JSON.parse(row.print_runs).flat_map { |print_run| print_run["members"].keys }).not_to include("requested_at")
    end

    it "fails for a print run that is overdue by the time the row held" do
      Rails.configuration.x.print_vendor.turnaround = 5.hours
      travel 2.hours + 1.second

      wake(run)

      expect(Fulfillment.find(run.id).error).to eq(:print_overdue)
    ensure
      Rails.configuration.x.print_vendor.turnaround = 20.minutes
    end
```

```
  2) Runs stored by earlier code with a fulfillment stored at the printer, before the parcel was checked fails for a print run that is overdue by the time the row held
     Failure/Error: expect(Fulfillment.find(run.id).error).to eq(:print_overdue)

       expected: :print_overdue
            got: "ArgumentError"
```

The stored print run has a `requested_at` the class does not declare and
no `due_at`. Its first poll compares a time with `nil`. The row written
after that poll has `"due_at": null` and no `requested_at`: the time the job
was requested is gone from the database.

### By hand

The class can hold both shapes.

```ruby
  snapshot :line_item_id, :vendor, :job_id, requested_at: Time, due_at: Time
```

```ruby
  def check_again
    fail!(:print_overdue) if time_print_checked > deadline
    stage :await_print
  end

  def deadline = @due_at || (@requested_at + ALLOWANCE)
```

The overdue example passes. The first does not, and should not be expected
to: the row keeps its earlier shape for as long as the run lives. So does
the class. Every reader of the deadline goes through `deadline`, the
declaration names a member no new run fills, and neither can be taken out
until the last run that began before the deploy is over.

### `snapshot_version`

The class can say instead that its snapshot is not the one earlier rows
hold.

```ruby
  snapshot :line_item_id, :vendor, :job_id, due_at: Time

  snapshot_version 2
```

**The guardrail fires.**

```
  1) Runs stored by earlier code with a fulfillment stored at the printer, before the parcel was checked is weighed on its way to shipping
     Failure/Error: Fulfillment::Record.create!(order_id: order.id, enacted: "{}", snapshot_schema_version: 1, **columns).then { |row| Fulfillment.find(row.id) }

     Journeys::Journey::FaultyRecordError:
       Fulfillment 1 could not be restored: Journeys::Journey::SnapshotVersionMismatch
```

The cause it wraps reads:

```
PrintRun snapshot version mismatch: found 1, expected 2 — register snapshot_upcast(from:, to:) step(s) to bridge the gap, or the snapshot is unrestorable
```

The refusal is made at the load. No stage runs and the row is not written,
so `requested_at` is still in it. A `FaultyRecordError` is a `StoreError`,
which the job retries (chapter 11), and the retries fail the same way until
the code changes.

**Why.** The version is the class's statement that a row of another number
cannot be read as it stands. The gem will not fill a member from a row that
was written to another meaning of it. The print run had the number `1` in
its JSON all along; every snapshot is written with the version of the class
that wrote it, and a class that names none is at `1`.

### `snapshot_upcast`

**The rewrite.** The class says how a row of version 1 becomes a row of
version 2.

<!-- snippet: examples/smallpress/app/journeys/print_run.rb @ advanced-12 -->
```ruby
  snapshot :line_item_id, :vendor, :job_id, due_at: Time

  snapshot_version 2
  snapshot_upcast(from: 1, to: 2) do |members|
    requested_at = Time.iso8601(members.fetch(:requested_at))
    members.except(:requested_at).merge(due_at: (requested_at + ALLOWANCE).iso8601(9))
  end
```

The block is handed the members as the row holds them, under Symbol keys,
and answers the members as version 2 holds them. A value is in its stored
form on both sides: a `Time` is a string. The block runs at the load, before
any member is filled, and it runs for a child held by value as it does for a
row.

Both examples pass. The row is not rewritten by the load. It is rewritten at
the run's next write, with `"version": 2`, a `due_at` and no `requested_at`,
which is what the first example asserts.

```mermaid
flowchart LR
    R1["stored: version 1<br/>requested_at"] --> U["snapshot_upcast(from: 1, to: 2)"]
    U --> M["loaded: due_at"]
    M --> W["next write: version 2<br/>due_at"]
    R2["stored: version 2<br/>due_at"] --> M
```

A third shape is a third version and a second block, `from: 2, to: 3`. A row
of version 1 passes through both. The blocks stay in the class until no row
of their `from:` is left, in flight or in a table someone may load from.

`Fulfillment`'s own version is the column `snapshot_schema_version`. It is
still `1`: `Fulfillment` gained a member and changed the meaning of none.

## Before a deploy

The rows say which of these cases a change will meet. Before the deploy that
added `check_quality`:

```ruby
Fulfillment::Record.journey_in_flight.group(:stage).count
# => {"print" => 3, "ship" => 1}
```

One run is stored on `ship`, and the guard in `ship` is for that one. An
empty answer means the change meets no stored run. The same scope with `journey_ended` counts the
rows whose logs hold the earlier names.

| The change | A row stored before it | The safe way |
|---|---|---|
| a member is added | reads `nil`; refused with no column | a nullable column; code that reads `nil` |
| a stage is added | walks it only if stored on a stage before it | the stage that needs its work diverts back |
| a stage is renamed | `unknown stage`; logs keep the old name | a diversion under the old name; ask the log under both |
| stages are reordered | skips one stage, repeats another | a guard on `past?`; `unique_by:` on every effect that moved |
| a member is removed | the value is not loaded, and nothing says so | remove the readers, then the declaration, then the column |
| a member changes meaning | read as if it had the new meaning | `snapshot_version` and a `snapshot_upcast` |

## State of the app

- `Fulfillment` has a stage `check_quality` between `print` and `ship`. It
  reads the weight on the packing scale into `@parcel_weight_grams`, fails
  the run with `:parcel_short` and starts a cancellation when the parcel is
  light, and `ship` buys the label for the weight it read.
- `ship` sends a run that holds no weight back to `check_quality`.
- `fulfillments` has a column `parcel_weight_grams`.
- `PrintRun` holds `due_at`. Its snapshot is at version 2, with an upcast
  from version 1.
- `lib/packing_scale.rb` stands in for the scale. `PackingScale.simulate_missing_copy`
  makes the next parcel light.
- The order page says "Your zines are printed and are being checked." while
  a run is on `check_quality`, and names a missing copy when one fails there.
- `spec/support/stored_runs.rb` builds rows as chapter 11's app wrote them,
  and `spec/journeys/stored_runs_spec.rb` wakes them with the code of today.
- Specs: 293 examples.
