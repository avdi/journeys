# 4. Outfits and concurrency

This chapter fulfills an order in one process, with no job queue, and makes
the print runs wait at the same time. It adds a script, `bin/fulfill`, drives
a fulfillment from it three ways, and times each. Along the way it says what
an outfit is: the kit a drive runs with, and the place where "how do we wait"
is answered. No stage body changes.

## Where the app stands

A fulfillment is driven by `JourneyJob`, one job per wake
([refactoring](../refactoring/05-waiting.md),
[from scratch](../from-scratch/06-waiting-and-snapshots.md)). The job calls
`traverse(wait: false)`, so a run that waits goes back to its row and the wait
is spent in the queue. Chapter 3 leaned on that: three print runs were at the
vendor together because nobody slept.

Walking an order through in development takes a server, for its job threads,
and a browser. A script that places an order and fulfills it on the spot would
be handier. It needs two things the app does not have: a way to place an order
without enqueuing a job, and a poll interval shorter than 30 seconds.

<!-- snippet: examples/smallpress/app/services/place_order.rb @ advanced-03 -->
```ruby
  def initialize(customer:, card_token:, quantities:)
    @customer = customer
    @card_token = card_token
    @quantities = quantities
  end

  def call
    order = build_order
    return order unless order.save

    Fulfillment.new(order_id: order.id).launch
    order
  end
```

<!-- snippet: examples/smallpress/app/services/place_order.rb @ advanced-04 -->
```ruby
  def initialize(customer:, card_token:, quantities:, start: :launch.to_proc)
    @customer = customer
    @card_token = card_token
    @quantities = quantities
    @start = start
  end

  def call
    order = build_order
    return order unless order.save

    @start.call(Fulfillment.new(order_id: order.id))
    order
  end
```

<!-- snippet: examples/smallpress/config/environments/development.rb @ advanced-04 -->
```ruby
  config.x.print_vendor.turnaround = ENV.fetch("PRINT_TURNAROUND_SECONDS", 20).to_i.seconds
  config.x.print_run.poll_interval = ENV.fetch("PRINT_POLL_SECONDS", 30).to_f.seconds
```

<!-- snippet: examples/smallpress/app/journeys/print_run.rb @ advanced-04 -->
```ruby
  stage def await_print
    wait for: Rails.configuration.x.print_run.poll_interval
```

The seeds gain two titles, "Tide Tables" and "Borrowed Tools", so that an
order can hold five the first vendor will print.

## Driving it here

A journey does not need a job to be driven. `traverse` drives it, and without
`wait: false` it waits where the journey waits: it sleeps.

```ruby
#!/usr/bin/env ruby
require_relative "../config/environment"

here = ->(fulfillment) { fulfillment.traverse }

zines = ARGV.map { |title| Zine.find_by!(title:) }
started = Time.current
order = PlaceOrder.new(customer: Customer.first!, card_token: "tok_visa", quantities: zines.to_h { |zine| [ zine.id, 1 ] }, start: here).call

puts "#{order.reference} #{Fulfillment.for_order(order).stage} after #{(Time.current - started).round(1)} s, tracking #{order.reload.tracking_number}"
```

With a 2 second turnaround, a 3 second poll and five titles:

```
$ PRINT_TURNAROUND_SECONDS=2 PRINT_POLL_SECONDS=3 bin/fulfill "Moss Atlas" "Night Bus Sketchbook" "Soup for One Hundred" "Tide Tables" "Borrowed Tools"
SP-000008 finished after 15.8 s, tracking 1Z2A7BCD39D98F889C
```

Five waits of three seconds, one after another. The same order through the
server's job queue ships in 3.6 seconds.

The stage is the one from chapter 3. `rejoin` drives each detached run in
turn, and each drive now waits for itself. The first run submits its job,
sleeps three seconds, asks the vendor, and finishes. Only then is the second
run driven, and its job submitted. The detachment said the five runs are
independent. This drive has one way to wait, and it is to stop.

## The kit of one drive

What a drive does when a journey waits is not the journey's business. It is
decided by two objects the drive is run with. The *conveyance* runs the
stages. The *concierge* keeps time: it is told of each wait and decides what
to do until the wake. Both can be named on the drive.

```ruby
here = ->(fulfillment) { fulfillment.traverse(conveyance: :fiber, concierge: Journeys::Journey::FiberConcierge.new) }
```

```
SP-000009 finished after 3.8 s, tracking 1Z3F8FC3D155BB0CE6
```

The fiber conveyance runs each drive in a fiber, and the fiber concierge is
the desk all of them wait at. A run that waits is set aside at the desk and
the next run is driven. When every run in the party is waiting, the desk
sleeps once, until the earliest wake, and then resumes whoever is due.

```mermaid
sequenceDiagram
    participant D as FiberConcierge, the desk
    participant F as Fulfillment, print
    participant A as PrintRun 1
    participant B as PrintRun 2
    participant E as PrintRun 5
    F->>D: rejoin, drive these abreast
    D->>A: run
    A-->>D: submitted, waits 3 s
    D->>B: run
    B-->>D: submitted, waits 3 s
    Note over A,E: runs 3 and 4 likewise
    D->>E: run
    E-->>D: submitted, waits 3 s
    Note over D: everyone is parked, sleep once, 3 s
    D->>A: resume
    A-->>D: asked the vendor, finished
    D->>B: resume
    B-->>D: asked the vendor, finished
    D->>E: resume
    E-->>D: asked the vendor, finished
    D-->>F: all five are home
```

<!-- diagram: timeline : two panels stacked, sharing one horizontal time axis in seconds marked 0, 3, 6, 9, 12, 15. The upper panel is titled "the outfit the app boots with: 15.8 s" and has five rows labelled "PrintRun 1" to "PrintRun 5". Each row has a short tick labelled "submit" followed by a bar three seconds long labelled "waits", then a tick labelled "asks: done". The rows are staggered: row 1 occupies 0 to 3, row 2 occupies 3 to 6, row 3 occupies 6 to 9, row 4 occupies 9 to 12, row 5 occupies 12 to 15, so the bars form a staircase. The lower panel is titled "the fiber outfit: 3.8 s" and has the same five rows; here all five "submit" ticks are stacked at 0, all five "waits" bars span 0 to 3 one above another, and all five "asks: done" ticks are stacked at 3. Below both panels a single row labelled "Fulfillment, stage print" spans the full width of its panel: 0 to 15 in the upper, 0 to 3 in the lower. -->

The two keywords travel as a pair. The conveyance alone is refused:

```
the :fiber conveyance needs a FiberConcierge, not Journeys::Journey::Concierge; see Journey.fiber_outfit
```

`traverse` takes eight such keywords: `conveyance:`, `concierge:`,
`on_error:`, `provisioner:`, `enactor:`, `launch_strategy:`, `courier:` and
`minter:`. Chapter 1 used one of them, `traverse(on_error: :return)`, without
saying what family it belonged to. Any other keyword is an error (`unknown
keyword: :patience`).

## The outfit

Those keywords are the slots of one value, the journey's *outfit*. Every
drive has one. A drive that names nothing uses the ambient outfit,
`Journeys::Journey.ambient_outfit`. The app has never touched it, so every
drive so far has run with the kit of a bare journey: stages run inline, in
the caller, and a wait is a `sleep`.

An outfit is not built. It is derived from the one in effect, with `with`,
which changes the slots named and keeps the rest:

```ruby
Journeys::Journey.ambient_outfit.with(on_error: :return)
```

Keywords on `traverse` do this for one drive: they derive an outfit from the
journey's and install it. The fiber pair has a name of its own because it
only works as a pair:

```ruby
Journeys::Journey.fiber_outfit
# is
Journeys::Journey.ambient_outfit.with(conveyance: Journeys::Journey.conveyance(:fiber), concierge: Journeys::Journey::FiberConcierge.new)
```

And an outfit can be put in effect for a block, for every drive made inside
it, with `outfitted`:

<!-- snippet: examples/smallpress/bin/fulfill @ advanced-04 -->
```ruby
abreast = ->(fulfillment) { Journeys::Journey.outfitted(Journeys::Journey.fiber_outfit) { fulfillment.traverse } }

zines = ARGV.map { |title| Zine.find_by!(title:) }
started = Time.current
order = PlaceOrder.new(customer: Customer.first!, card_token: "tok_visa", quantities: zines.to_h { |zine| [ zine.id, 1 ] }, start: abreast).call

puts "#{order.reference} #{Fulfillment.for_order(order).stage} after #{(Time.current - started).round(1)} s, tracking #{order.reload.tracking_number}"
order.line_items.each { |item| puts "  #{item.zine.title}: #{item.print_vendor}" }
```

```
SP-000007 finished after 3.7 s, tracking 1ZE7CD504147956062
  Moss Atlas: staple-and-fold
  Night Bus Sketchbook: staple-and-fold
  Soup for One Hundred: staple-and-fold
  Tide Tables: staple-and-fold
  Borrowed Tools: staple-and-fold
```

The reason to prefer the block to the keywords is reach. Keywords change the
drive they are written on. The block changes drives written elsewhere:
`JourneyJob#perform` calls `traverse` in the gem, and a spec further down
wraps it. The ambient outfit is local to the fiber that set it, and
`outfitted` restores what was there, so one request or one job can wear an
outfit without the next one seeing it.

```mermaid
flowchart TD
    boot["the outfit the app boots with: the kit of a bare drive"]
    boot -- "fiber_outfit: with(conveyance:, concierge:)" --> fiber["a fiber outfit, derived_from the booted one"]
    boot -- "traverse(on_error: :return)" --> one["the outfit of one drive"]
    fiber -- "outfitted { }" --> ambient["ambient inside the block"]
    ambient --> F["Fulfillment"]
    F -- "detach" --> P["five PrintRuns, same conveyance, same desk"]
```

The children are the point of that last line. `PrintRun` was not handed a
concierge. It reads the outfit its parent is driven under, so the five runs
and the fulfillment wait at one desk, and one sleep covers them all.

| | Five titles, 3 s poll |
|---|---|
| `bin/fulfill`, `traverse` | 15.8 s |
| `bin/fulfill`, `traverse(conveyance: :fiber, concierge: ...)` | 3.8 s |
| `bin/fulfill`, `outfitted(fiber_outfit) { traverse }` | 3.7 s |
| the server's job queue, the outfit the app boots with | 3.6 s |

## What is concurrent, and what is not

The waits are concurrent. Nothing else is.

- A run is set aside only at a wait, and a wait falls at a stage boundary.
  Two stage bodies never run interleaved. `submit` for the second title
  starts when `submit` for the first has returned.
- It is one thread. A vendor that takes two seconds to answer `submit` holds
  up every run for two seconds, five times over. The fiber outfit shortens
  the time spent in `wait`, and no other time.
- The five jobs are submitted in order, and the answers are read in order.
  A spec that passes under one outfit describes the other.

The stage bodies did not change, and they cannot tell. `PrintRun#await_print`
says `wait for:` and nothing about how.

## What the job does instead

`JourneyJob` drives with `wait: false`. No concierge is asked to wait out
anything: each run is driven to its first wait, the roll finds five runs
waiting, and the fulfillment parks. That is true under the fiber outfit too.
A job inside `outfitted(fiber_outfit)` parks in its row exactly as before,
and the last row of the table is as fast as the fiber rows without it.

So the job queue already had the property this chapter measured, and got it
another way: by not sleeping at all. The fiber outfit is for a drive that
stays in its process. It gives that drive the waits abreast. It does not give
it what the row gives.

A job writes the party to the row at each wait, and chapter 3 depended on it.
A drive that waits in its process does not stop at the wait, so nothing is
written there: at the first poll the row reads `stage: "print"`, no wake, and
no print runs. Kill `bin/fulfill` during the three seconds and the row is a
fulfillment at `print` that has never detached anything. Driven again it
detaches five new runs; the vendor's idempotency key answers each with the
job it already has, each waits a full poll before it asks, and the order
ships with five jobs at the vendor, not ten.

## The specs

The measurements above are a script's. These examples hold the claims in the
suite, with a poll of a fifth of a second and real sleeps.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ advanced-04 -->
```ruby
  context "with five titles, driven to its end in one process" do
    let(:order) { create_order_of(*[ "Moss Atlas", "Night Bus", "Soup", "Tide Tables", "Borrowed Tools" ].map { |title| create_zine(title:) }) }
    let(:poll_interval) { 0.2.seconds }
    let(:fiber_outfit) { Journeys::Journey.fiber_outfit }
    # ...
    def seconds_from_first_job_to_last
      PrintVendor.jobs.maximum(:created_at) - PrintVendor.jobs.minimum(:created_at)
    end

    it "sends each title when the title before it is printed, under the outfit the app boots with" do
      run = Fulfillment.new(order_id: order.id).traverse

      expect(run).to be_succeeded
      expect(seconds_from_first_job_to_last).to be >= 4 * poll_interval
    end

    it "has every title at the printer within one poll, under the fiber outfit" do
      run = Journeys::Journey.outfitted(fiber_outfit) { Fulfillment.new(order_id: order.id).traverse }

      expect(run).to be_succeeded
      expect(seconds_from_first_job_to_last).to be < poll_interval
    end

    it "takes the fiber kit as keywords of one drive" do
      run = Fulfillment.new(order_id: order.id).traverse(conveyance: :fiber, concierge: Journeys::Journey::FiberConcierge.new)

      expect(run).to be_succeeded
      expect(seconds_from_first_job_to_last).to be < poll_interval
    end
```

The measure is the vendor's own table: how long after the first job the last
one arrived.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ advanced-04 -->
```ruby
    it "prints, records and ships the same under either outfit" do
      Fulfillment.new(order_id: order.id).traverse
      other_order = create_order_of(*order.line_items.map(&:zine))
      Journeys::Journey.outfitted(fiber_outfit) { Fulfillment.new(order_id: other_order.id).traverse }

      [ order, other_order ].each do |shipped|
        expect(shipped.line_items.reload.map(&:print_vendor)).to eq([ "staple-and-fold" ] * 5)
        expect(shipped.reload.tracking_number).to be_present
      end
      expect(stored_run.log).to eq(Fulfillment.for_order(other_order).log)
    end

    it "leaves the ambient outfit as it found it" do
      standing = Journeys::Journey.ambient_outfit

      Journeys::Journey.outfitted(fiber_outfit) { expect(Journeys::Journey.ambient_outfit).to be(fiber_outfit) }

      expect(Journeys::Journey.ambient_outfit).to be(standing)
      expect(fiber_outfit.derived_from).to be(standing)
    end

    it "does not write the party to the row while it waits in the process" do
      held_at_the_first_poll = nil
      allow(PrintVendor).to receive(:status).and_wrap_original do |status, job_id|
        held_at_the_first_poll ||= row.attributes.slice("stage", "print_runs", "wake_at")
        status.call(job_id)
      end

      Journeys::Journey.outfitted(fiber_outfit) { Fulfillment.new(order_id: order.id).traverse }

      expect(held_at_the_first_poll).to eq("stage" => "print", "print_runs" => "null", "wake_at" => nil)
    end

    it "parks in its row at the first wait when a job drives it, whatever the outfit" do
      Fulfillment.new(order_id: order.id).launch

      Journeys::Journey.outfitted(fiber_outfit) { perform_enqueued_jobs }

      expect(stored_run).to be_waiting
      expect(held_print_runs.map { |held| held["cursor"] }).to eq([ "await_print" ] * 5)
      expect(row.wake_at).to be_present
    end
```

The bench examples (`type: :journey`) are untouched. The bench drives with a
concierge of its own that never sleeps and keeps a clock the spec moves with
`elapse`; that is an outfit too.

`PlaceOrder` has one new example, for `start:`.

## State of the app

- `bin/fulfill` is new: it places an order for the titles named and fulfills
  it in its own process under the fiber outfit. Mail and a cancellation are
  still enqueued, on the development queue of that process, and are lost when
  it exits.
- `PlaceOrder` takes `start:`, a callable given the new `Fulfillment`. It
  defaults to `launch`.
- `PrintRun` reads its poll interval from
  `Rails.configuration.x.print_run.poll_interval`: 30 seconds, or
  `PRINT_POLL_SECONDS` in development. The constant `POLL_INTERVAL` is gone.
- Seeds: "Tide Tables" and "Borrowed Tools" are new.
- No journey's stages, members or tables changed. The web app and its jobs
  run under the same outfit as before.
- Specs: 203 examples.
