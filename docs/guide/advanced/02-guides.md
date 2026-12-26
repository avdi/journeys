# 2. Guides

This chapter retries the purchase of a shipping label inside the run. A
rate-limited carrier no longer costs a trip through the job queue: the stage
tries again at once, a fixed number of times, and snags only when the limit
holds. The retrying is done by a guide, a journey that wraps one excursion.
The chapter uses the gem's `retries:` guide, shows what it retries and what it
does not, measures what a backoff does under the job queue, and writes a guide
of the app's own.

## Where the app stands

`ship` buys the label in a `transact`. The carrier's `RateLimited` is an
ordinary error, so the stage snags, the job raises, and the queue runs the job
again some seconds later.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ advanced-01 -->
```ruby
  stage def ship
    order = self.order
    buy_label(order_id:, to: order.customer.shipping_address, weight_grams: order.weight_grams, idempotency_key: order.reference)
    label = need(:label, order.reference) or error!(:label_not_found)
    record_shipment(order_id:, label_id: label.id, tracking_number: label.tracking_number, shipped_at: time_shipped)
  end
```

<!-- snippet: examples/smallpress/config/initializers/journeys.rb @ advanced-01 -->
```ruby
Journeys::JourneyJob.retry_on StandardError, attempts: 5, wait: :polynomially_longer
```

That rule is the only retry in the app. It treats a carrier that said "not
this second" like a carrier that is down: the order waits 3 seconds, then 18,
then 83, give or take, each time in a new job that loads the run again. Five rate limits in
a row use up the attempts, and the run rests snagged until someone enqueues it
by hand.

## The child

A retry inside the run needs something to retry that is smaller than a stage.
The purchase becomes a journey of its own, and `ship` will excurse it.

<!-- snippet: examples/smallpress/app/journeys/label_purchase.rb @ advanced-02 -->
```ruby
class LabelPurchase
  include Smallpress::Journeying

  fail_on ShippingCarrier::RateLimited, reason: :rate_limited

  attr_reader :label

  def initialize(order_id:)
    @order_id = order_id
  end

  private

  stage def buy
    order = self.order
    buy_label(order_id: @order_id, to: order.customer.shipping_address, weight_grams: order.weight_grams, idempotency_key: order.reference)
    @label = need(:bought_label, order.reference) or error!(:label_not_found)
  end

  need(:order) { orders.find(@order_id) }
  need(:bought_label) { |idempotency_key| carrier.find_label(idempotency_key) }

  companion(:carrier, queries: %i[find_label], transactions: %i[buy_label]) { ShippingCarrier }

  docket unique_by: :order_id, to: Symbol
  transact def buy_label!(order_id:, to:, weight_grams:, idempotency_key:)
    carrier.buy_label(to:, weight_grams:, idempotency_key:).then { :bought }
  end
end
```

The first three lines of `buy` are the first three lines of the old `ship`.
The need, the companion and the `transact` moved with them. The need is named
`bought_label` because the class has a reader named `label`, and a need
defines a method of its own name.

One line is new: `fail_on ShippingCarrier::RateLimited, reason:
:rate_limited`. In `Fulfillment` a rate limit was a snag. In `LabelPurchase`
it is a declared failure, and that is deliberate. `LabelPurchase` does one
thing; when the carrier refuses, this purchase is over, and it says why. What
that means for the order is the parent's to decide, as chapter 1 said.

`LabelPurchase` has one stage and never waits. It has no snapshot members and
its parent does not hold it.

## Retrying by hand

With the purchase in a child, `ship` can ask for it again. Nothing new is
needed: `excurse` raises `ChildFailed` when the child fails, as in chapter 1,
and Ruby has `retry`.

```ruby
  stage def ship
    attempts = 0
    begin
      attempts += 1
      label = excurse(LabelPurchase, order_id:).label
    rescue ChildFailed => failure
      retry if failure.reason == :rate_limited && attempts <= 3
      error!(failure.reason)
    end
    record_shipment(order_id:, label_id: label.id, tracking_number: label.tracking_number, shipped_at: time_shipped)
  end
```

Each pass through `begin` calls `excurse(LabelPurchase, ...)` again, and the
class form builds a new child each time. That matters: a journey that has
failed is over and cannot be driven again.

Run against a carrier that limits its rate a set number of times, the stage
does this:

| Rate limits in a row | Purchases attempted | The stage |
|---|---|---|
| 2 | 3 | has its label |
| 3 | 4 | has its label |
| 4 | 4 | snags on `:rate_limited` |

The specs at the end of this chapter pass with this `ship` as they do with
the one the chapter arrives at. The loop works, and it is nine lines around
the one that says what the stage does. The count and the reason are inside
a `rescue`. The next stage that wants a second try writes the loop again,
with its own off-by-one. No spec can reach the loop except through all of
`ship`.

## What a guide is

A guide is that loop, written once, as a journey that drives another journey.
It is engaged by a keyword on `excurse`:

```ruby
excurse(LabelPurchase, order_id:, retries: 3)
```

`excurse` keeps the keywords it knows (`on_error:`, `wait:`, `to:`,
`through:`). Any other keyword is looked up as a guide. One that names a guide
is taken off the call; the rest go to the child's constructor, as before.
`retries:` finds `Journeys::Journey::RetriesGuide`.

The guide is not handed the child. It is handed a maker: a lambda that builds
the child. A journey that has failed is over and cannot be driven again, so a
second attempt needs a second child, and only something that holds the maker
can build one.

`excurse` drives the guide, the guide drives each child, and the call returns
the last child, not the guide. The parent's code reads as if no guide were
there. The picture shows the guide this chapter ends with,
`Smallpress::RetryOnGuide`, which is engaged by `retry_on:`.

```mermaid
classDiagram
    class Fulfillment {
        <<durable>>
        ship()
    }
    class RetryOnGuide {
        reason
        times
        attempts
        attempt()
        journey_guided()
    }
    class LabelPurchase {
        label
        buy()
    }
    class ShippingCarrier
    Fulfillment ..> RetryOnGuide : ship excurses under retry_on
    RetryOnGuide ..> LabelPurchase : makes and excurses, once per attempt
    LabelPurchase ..> ShippingCarrier : carrier
```

## What is retried

`RetriesGuide` makes a new child and drives it when the child **fails**. It
does nothing about a snag.

| The child | `retries: 3` |
|---|---|
| finishes | the guide finishes; `excurse` returns the child |
| fails, and attempts remain | a new child is made and driven |
| fails on the fourth attempt | the guide fails, with the child's reason |
| snags | the guide snags, with the child's error; nothing is made |
| waits | the guide waits, and so does the parent |

A snag means "this may work if driven again", and whoever drives the run
already retries snags: here, the job queue. A guide that also retried them
would take that decision from the driver, and the two would multiply. So
`retries: 3` around a child that only snags does nothing, and
`LabelPurchase` needed its `fail_on` before a guide could help it.

`retries: 3` allows three attempts after the first. The count is of retries.

A guide covers the one excursion that engaged it. It does not reach the
excursions the child makes. There is no way to give a class a standing guide,
and no guide that applies to every excursion in a run: the keyword is written
at each call that wants it.

A guide's keyword can collide with a keyword of the child's constructor. The
call is refused:

```
ArgumentError: guide :retries shadows a constructor keyword of Parcel — build the
child yourself and excurse it, so the keyword reaches the constructor
```

## Backoff, and where it holds

`retries:` also takes a Hash.

```ruby
excurse(LabelPurchase, order_id:, retries: { times: 3, wait: 2, backoff: :exponential })
```

`wait:` is the seconds between attempts. `backoff: :exponential` doubles it
each time: 2, 4, 8. The default, `:none`, keeps it constant. Between attempts
the guide does not sleep. It parks on a `wait for:`, the same wait `PrintRun`
uses between polls, and a parked child parks its parent.

Under `JourneyJob` that has a consequence. The job drives with
`traverse(wait: false)`, so the run stops at the wait, the row is written, and
a job is booked for the wake. The next job loads the run from its row. The
guide is not in the row. It holds a lambda and cannot be a snapshot member.
The stage is entered from the top, `excurse` makes a new guide, and the new
guide's count is zero.

Measured on the app with `retries: { times: 2, wait: 2 }` and a carrier that
limits six calls in a row:

| Job | The guide's attempt | The carrier | The run afterwards |
|---|---|---|---|
| 1 | 1 | limits | waiting on `ship`, wake in 2 s |
| 2 | 1 | limits | waiting on `ship`, wake in 2 s |
| 3 to 6 | 1 | limits | waiting on `ship`, wake in 2 s |
| 7 | 1 | sells the label | finished |

`times: 2` allowed three attempts and the carrier was asked seven times. Every
job made the first attempt of a new guide. `backoff: :exponential` would have
changed nothing, because the interval after a first attempt is always the
first interval. The run did get its label: under the queue, a guide with a
wait is an unbounded retry at a fixed interval, whatever it was told.

The bench reports this. A durable parent that parks behind a child no snapshot
member holds is a finding, and an example that walks into it fails:

```
Fulfillment waits at :ship behind a Journeys::Journey::RetriesGuide that no snapshot
member holds, so a reload of this run starts a fresh Journeys::Journey::RetriesGuide
from its first stage.
```

The finding goes on to suggest holding the child in a member. That is the
remedy for a child like `PrintRun`. A guide cannot be held.

A guide's wait keeps its count where the drive stays in one process and sits
the wait out: a run driven with a plain `traverse` from a console or a script,
or one excursion told to wait where it stands with `wait: true`.

```ruby
excurse(LabelPurchase, order_id:, wait: true, retries: { times: 2, wait: 0.2, backoff: :exponential })
```

With that line and a carrier limiting two calls, one job slept 0.2 and 0.4
seconds and finished the run in 0.6 seconds. With three limits it failed
`ship` as `rate_limited` after the same 0.6 seconds. The worker is occupied
for the whole of it. The bench's clock is virtual and never sleeps, so on the
bench such a guide still parks, and the finding above is still reported.

Smallpress does not use a wait in its guide. A guide with no wait never parks:
all its attempts happen in one entry of the stage, and its count is never
lost.

## Guide or job

The two retries are for different troubles.

| | A guide, no wait | The job queue |
|---|---|---|
| retries | a declared failure of one child | any snag of the run |
| where | inside one stage entry, in one process | a new job; the run is loaded again |
| the count is kept | in memory | by the queue |
| between attempts | nothing | seconds to minutes, growing |
| survives a deploy | no; the stage starts over | yes |
| when it gives up | the excursion fails; the parent decides | the run rests snagged |

A guide suits a refusal that the next call is likely to pass: a rate limit by
the second, a lock, a busy line. The job queue suits trouble that needs time,
and trouble nobody can name in advance. They compose: the guide tries a few
times at once, and if the trouble holds, the parent turns the failure into a
snag and the queue takes the long wait.

## A guide of the app's own

`RetriesGuide` retries every declared failure. `LabelPurchase` has one today.
A second one, such as an address the carrier will not ship to, would be
retried three times as well, to no purpose. Smallpress has a guide that
retries one named reason.

<!-- snippet: examples/smallpress/app/journeys/smallpress/retry_on_guide.rb @ advanced-02 -->
```ruby
class Smallpress::RetryOnGuide
  include Smallpress::Journeying

  attr_reader :journey_guided

  def initialize(make_child, reason:, times:)
    @make_child = make_child
    @reason = reason
    @times = times
    @attempts = 0
  end

  private

  stage def attempt
    @attempts += 1
    excurse(@journey_guided = @make_child.call)
  rescue ChildFailed => failure
    raise unless failure.reason == @reason && @attempts <= @times

    stage :attempt
  end
end
```

A guide is a journey like any other, with two conventions.

- Its constructor takes the maker first, then its options. `@make_child.call`
  builds a child.
- It answers `journey_guided` with the child it drove last. `excurse` returns
  that to the parent in place of the guide. The member is assigned before the
  child is driven, so it is set on the failing path too.

The rest is chapter 1. `attempt` excurses the child. A failure for the named
reason, with attempts left, redirects the stage to itself, and the next entry
makes a new child. Any other failure is raised again, which fails the guide
with the child's reason. A snag is not a `ChildFailed`; it passes through the
`rescue` and snags the guide.

A guide is registered under the keyword that engages it.

<!-- snippet: examples/smallpress/config/initializers/journeys.rb @ advanced-02 -->
```ruby
Journeys::Journey.guide(:retry_on) { |make_child, options| Smallpress::RetryOnGuide.new(make_child, **options) }
```

The block is given the maker and the keyword's value. `Journeys::Journey.guide(:retry_on,
Smallpress::RetryOnGuide)` registers a class directly, and splats a Hash value
into its constructor; the block form is used here because an initializer
must not load the app's reloadable classes. A guide class named `SomethingGuide`
inside `Journeys::Journey` needs no registration, which is how `retries:` is
found. An app's guides belong in the app's namespace.

## The parent

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ advanced-02 -->
```ruby
  LABEL_RETRIES = { reason: :rate_limited, times: 3 }.freeze
  # ...
  stage def ship
    label = excurse(LabelPurchase, order_id:, retry_on: LABEL_RETRIES).label
    record_shipment(order_id:, label_id: label.id, tracking_number: label.tracking_number, shipped_at: time_shipped)
  rescue ChildFailed => failure
    error!(failure.reason)
  end
```

`excurse` returns the `LabelPurchase` that finished, and `ship` reads its
label.

When the fourth attempt is limited too, the guide fails and `ChildFailed`
reaches the `rescue`. Unrescued, it would fail the fulfillment: an order
ended, with the customer charged and the zines printed, because a carrier was
busy for a moment. `error!(failure.reason)` makes it a snag instead. The run
rests on `ship` with `rate_limited` in its row, the job raises, and the queue
retries with its own, longer, waits. This is the parent deciding what a
child's failure means, in the other direction from chapter 1: there a failure
was answered with another child, here it is answered with a snag.

```mermaid
sequenceDiagram
    participant J as JourneyJob
    participant F as Fulfillment
    participant G as RetryOnGuide
    participant L as LabelPurchase
    participant C as ShippingCarrier

    J->>F: traverse(wait: false)
    F->>G: ship: excurse(LabelPurchase, retry_on:)
    G->>L: attempt 1: make, excurse
    L->>C: buy_label
    C--xL: RateLimited
    L-->>G: failed, rate_limited
    Note over G: stage :attempt
    G->>L: attempt 2: make, excurse
    L->>C: buy_label
    C-->>L: label
    L-->>G: finished
    G-->>F: the second LabelPurchase
    Note over F: record_shipment, then send_shipping_notice
    F-->>J: finished
```

```mermaid
stateDiagram-v2
    state "ship: guide and LabelPurchase" as buying
    state "snagged on ship, rate_limited" as snagged
    state "send_shipping_notice" as notice

    [*] --> buying
    buying --> buying: failed rate_limited, attempts remain
    buying --> notice: finished
    buying --> snagged: failed rate_limited, fourth attempt
    buying --> snagged: snagged (label_not_found, any error)
    snagged --> buying: the queue retries the job
    notice --> [*]
```

### Once became at least once

Before this chapter `buy_label` was a `transact` of `Fulfillment`, and its
`unique_by: :order_id` was checked against the ledger in the fulfillment's
row. A stage that bought the label and then snagged on `record_shipment` did
not call the carrier again.

The `transact` now belongs to `LabelPurchase`, and each `LabelPurchase` has a
ledger of its own that lasts as long as the child does. When `ship` is entered
again, a new child calls the carrier again. The carrier's idempotency key
answers the second call with the first label, so one label is bought. The
example that counted one call now counts two calls and one label.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ advanced-02 -->
```ruby
    it "buys one label when recording the shipment raises" do
      provide bought_label: purchased_label, time_shipped: shipped_at
      retrace(to: :ship)
      fail_at(:record_shipment, with: ActiveRecord::ConnectionTimeoutError, once: true)

      continue(expect: be_snagged)
      run = continue(expect: :send_shipping_notice)

      expect(run).to have_enacted(:buy_label).exactly(2).times
      expect(ShippingCarrier::Label.count).to eq(1)
    end
```

Work moved into a child that is built anew at each entry is guarded by the
provider's key, not by the parent's ledger. Every paid call in Smallpress
already carries such a key. A provider without one would need the child held
in a snapshot member, and a held child cannot be re-created by a guide.

## The specs

### The guide

A guide is specified like any journey. Its group builds the subject itself,
because the first argument is a lambda, and uses a small child class whose
ending the example chooses.

<!-- snippet: examples/smallpress/spec/journeys/smallpress/retry_on_guide_spec.rb @ advanced-02 -->
```ruby
RSpec.describe Smallpress::RetryOnGuide, type: :journey do
  subject(:guide) { described_class.new(-> { children.shift }, reason: :busy, times: 2) }

  let(:child_class) do
    Class.new do
      include Journeys::Journey

      def initialize(ending) = @ending = ending

      stage def work
        fail!(@ending) if @ending.is_a?(Symbol)
        raise @ending if @ending
      end
    end
  end
  let(:children) { endings.map { |ending| child_class.new(ending) } }
  let(:endings) { [ nil ] }
  # ...
  context "when the child fails for the reason, then finishes" do
    let(:endings) { [ :busy, :busy, nil ] }

    it "makes a new child for each attempt, and hands back the last" do
      run = retrace

      expect(run).to be_succeeded
      expect(run.journey_guided).to be_succeeded
      expect(children).to be_empty
    end
  end

  context "when the child fails for the reason more times than allowed" do
    let(:endings) { [ :busy, :busy, :busy, nil ] }

    it "fails for the child's reason after the last attempt" do
      retrace(to: :attempt)
      2.times { continue(expect: :attempt) }

      run = continue(expect: be_failed)

      expect(run.error).to eq(:busy)
      expect(children.size).to eq(1)
    end
  end

  context "when the child fails for another reason" do
    let(:endings) { [ :refused, nil ] }

    it "fails at once, for that reason" do
      run = walk(:attempt, expect: be_failed)

      expect(run.error).to eq(:refused)
      expect(children.size).to eq(1)
    end
  end

  context "when the child snags" do
    let(:endings) { [ IOError.new("down"), nil ] }

    it "snags, and makes no new child" do
      run = walk(:attempt, expect: be_snagged)

      expect(run.error).to be_a(IOError)
      expect(children.size).to eq(1)
    end
  end
```

`children.size` counts the children the maker was not asked for.

### The child

`label_purchase_spec.rb` takes the examples about buying and reading back the
label, and their `passthrough` groups, from `fulfillment_spec.rb`. One example
is new.

<!-- snippet: examples/smallpress/spec/journeys/label_purchase_spec.rb @ advanced-02 -->
```ruby
  it "fails when the carrier limits its rate" do
    provide(:buy_label) { raise ShippingCarrier::RateLimited }

    run = walk(:buy, expect: be_failed)

    expect(run.error).to eq(:rate_limited)
  end
```

### The parent

On the bench the guide and its children run, off the parent's provisions.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ advanced-02 -->
```ruby
  it "buys the label at the second attempt when the carrier limits its rate once" do
    provide buy_label: :bought, bought_label: purchased_label, time_shipped: shipped_at
    retrace(to: :ship)
    fail_at(:buy_label, with: ShippingCarrier::RateLimited, once: true)

    run = continue(expect: :send_shipping_notice)

    expect(run).to have_enacted(:record_shipment).once
  end

  it "snags after four attempts while the carrier goes on limiting its rate, and has bought nothing" do
    attempts = 0
    provide(:buy_label) { (attempts += 1) && raise(ShippingCarrier::RateLimited) }

    run = walk(:ship, expect: be_snagged)

    expect(attempts).to eq(4)
    expect(run.error).to eq(:rate_limited)
    expect(run).not_to have_enacted(:record_shipment)
  end
```

Through the table, a limit of three calls is over within the job that met it,
and a limit of four reaches the queue.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ advanced-02 -->
```ruby
    it "buys the label in the job that met the limit" do
      ShippingCarrier.simulate_rate_limit(calls: 3)

      perform_enqueued_jobs(at: Time.current)

      expect(stored_run).to be_succeeded
      expect(ShippingCarrier::Label.count).to eq(1)
      expect(enqueued_jobs.map { |job| job["job_class"] }).not_to include("Journeys::JourneyJob")
    end

    it "snags on ship when four attempts meet the limit, and buys one label in the job's retry" do
      ShippingCarrier.simulate_rate_limit(calls: 4)

      perform_enqueued_jobs(at: Time.current)
      expect(stored_run).to be_snagged
      expect(stored_run).to be_at_ship
      expect(row.error_message).to eq("rate_limited")

      perform_enqueued_jobs
      expect(stored_run).to be_succeeded
      expect(ShippingCarrier::Label.count).to eq(1)
    end
```

At `advanced-01` the first of these took four jobs.

## State of the app

- Journeys: `LabelPurchase` is new, with the one stage `buy`. `Fulfillment`
  excurses it from `ship` under `retry_on:`, and has lost the need `label`,
  the companion `carrier` and the `transact` `buy_label` to it.
- `Smallpress::RetryOnGuide` is new, registered as `retry_on:` in
  `config/initializers/journeys.rb`.
- No table changed.
- Specs: 187 examples. `label_purchase_spec.rb` and
  `smallpress/retry_on_guide_spec.rb` are new.
