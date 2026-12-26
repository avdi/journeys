# 10. Guardrails: the charter and the sweep

A cop reads source and a diagnostic listens to a run. The two guardrails of
this chapter work from what a journey class declares. The charter holds a run
to the declarations: what the class did not declare, the run may not do. The
sweep holds the specs to them: what the class declares, some example has to
have tried.

Smallpress has had a charter since the last chapter of either track, and its
spec run has printed a sweep since the third. This chapter takes each refusal
the charter makes and each kind of line the sweep prints. Two of the sweep's
lines are in the app as chapter 9 left it.

```mermaid
flowchart LR
    D[the declarations of a class] --> C[the charter]
    D --> S[the sweep]
    C --> R1[a run that does what is not declared is refused]
    S --> R2[a declaration no example tried is reported]
```

## The charter

`Smallpress::Journeying` calls `charter`, and every journey of the app
includes it.

<!-- snippet: examples/smallpress/app/journeys/smallpress/journeying.rb @ advanced-10 -->
```ruby
    need(:now) { Time.current }
    companion(:orders, queries: %i[find]) { Order }

    charter
```

The scratch runs below take that line out to show what the app does without
it, and put it back.

### An effect of another name

**The code.** `Checkout` confirms the order with a declared effect,
`send_confirmation`. The inline form takes any symbol
([from-scratch chapter 4](../from-scratch/04-enactments-and-transacts.md)),
and here the symbol is misspelt:

```ruby
  stage def confirm
    enact(:send_confirmatoin, order_id:) { |order_id:| mailer.confirmation(orders.find(order_id)).deliver_later }
  end
```

Without the charter, an order placed in development:

```
checkout: succeeded
enacted?(:send_confirmation): false
enacted?(:send_confirmatoin): true
```

The mail went out. The ledger holds an effect the class does not declare, and
the declared one, with its docket `unique_by: :order_id`, was never handed
over. The posture `development` does not wear `undeclared_edges`, so the log
has nothing. In production `guarded` writes a line on the first order and the
tenth.

**The charter.** With `charter` back, the same order:

```
lib/journeys/declarations.rb:244:in 'Journeys::Journey::Declarations#assert_declared_enactment': Checkout enacted :send_confirmatoin, which its charter does not declare (Journeys::Journey::UndeclaredEnactment)
```

and the specs:

```
32 examples, 16 failures

  1) Checkout retraces :default to its end
     Failure/Error: enact(:send_confirmatoin, order_id:) { |order_id:| mailer.confirmation(orders.find(order_id)).deliver_later }

     Journeys::Journey::UndeclaredEnactment:
       Checkout enacted :send_confirmatoin, which its charter does not declare
```

**Why.** A declaration by itself is advisory: it says the class has this
effect, and not that it has no other. The gem cannot promise a reader or the
sweep that the list is whole until the class says so, and `charter` is the
class saying so. From then on a handover that is not on the list is a mistake
in every environment, and it is raised.

**The rewrite.** The app's stage, which calls the method the declaration
made. Ruby checks that name.

<!-- snippet: examples/smallpress/app/journeys/checkout.rb @ advanced-10 -->
```ruby
  stage def confirm
    send_confirmation(order_id:)
  end
```

### A need of the stage's own

**The code.** The shop's own test customers are to get no confirmation. The
stage asks, inline:

```ruby
  stage def confirm
    return if need(:test_order) { orders.find(order_id).customer.email.end_with?("@smallpress.test") }

    send_confirmation(order_id:)
  end
```

Without the charter the app runs, and the customer gets the mail. On the
bench, no example provides `test_order`, so the bench hands the stage a
stand-in. A stand-in is truthy:

```
32 examples, 2 failures

  1) Checkout confirms the order to the customer before it hands the order over
     Failure/Error: expect(run).to have_enacted(:send_confirmation).with(order_id: order.id)

       expected Checkout to have enacted :send_confirmation with(order_id: 1), but found none; nothing was recorded
```

The failure is about the mail. The list of needs at the foot of the class,
where a person would look for an input they had not provided, does not have
`test_order` on it.

**The charter.**

```
32 examples, 16 failures

  1) Checkout names a fulfillment of the same order as its successor, and drives none of it
     Failure/Error: return if need(:test_order) { orders.find(order_id).customer.email.end_with?("@smallpress.test") }

     Journeys::Journey::UndeclaredNeed:
       Checkout resolved need :test_order, which its charter does not declare
```

**Why.** The needs a class declares are the inputs a spec has to state and
the reads a reload repeats. An inline need is on no list, so the gem cannot
show it to the person writing the spec. A chartered class refuses the ask.

**The rewrite.** The need is declared, and the stage asks it through its
reader. This is not in the app; it is the stage a later section of this
chapter goes on with.

```ruby
  stage def confirm
    send_confirmation(order_id:) unless test_order
  end

  need(:test_order) { orders.find(order_id).customer.email.end_with?("@smallpress.test") }
```

The charter is quiet. The two examples still fail, and the sweep has
something to say about that, below.

### A companion with no lists

**The code.** A companion can be declared with only a name and a default.

```ruby
  companion(:settings) { Rails.configuration.x.print_run }
```

Such a companion is open: a need or an action may call anything on it. The
lists on the other companions say who reads the vendor and who changes it.
This one says nothing, and a line added next year that sets the interval
through it would be as well declared as the line that reads it.

**The charter.** The class does not load.

```
An error occurred while loading ./spec/journeys/print_run_spec.rb.
Failure/Error: companion(:settings) { Rails.configuration.x.print_run }

ArgumentError:
  PrintRun charters its companions, so companion :settings must declare queries:/commands:/transactions: (ADR-0044)
```

**Why.** A charter of companions is the claim that the lists are the whole of
what the journey does to each provider. An open companion has no list to
hold to, so the claim cannot be true of it, and the class is refused where
the companion is declared.

**The rewrite.** The app's declaration.

<!-- snippet: examples/smallpress/app/journeys/print_run.rb @ advanced-10 -->
```ruby
  companion(:settings, queries: %i[poll_interval]) { Rails.configuration.x.print_run }
```

### A method that is on no list

**The code.** The vendor's `status` answers `:rejected` for a rejected job.
The need can look at the job's row first:

```ruby
  need(:print_status) { |job_id| print_vendor.jobs.find_by!(reference: job_id).rejected? ? :rejected : print_vendor.status(job_id) }
```

`jobs` is a method of the simulator. It is on none of the lists of
`print_vendor`. An order placed in development prints and ships:

```
wake 4: over
tracking number: "1Z0D532647A93FB806"
```

**The charter.** In the examples where the real vendor is in place:

```
21 examples, 2 failures

  1) PrintRun passthrough :print_status asks the vendor about the job
     Failure/Error: need(:print_status) { |job_id| print_vendor.jobs.find_by!(reference: job_id).rejected? ? :rejected : print_vendor.status(job_id) }

     Journeys::Journey::UndeclaredCompanionUse:
       companion :print_vendor: :jobs is in none of its queries:/commands:/transactions: lists; file it under the kind of thing it does, or give the companion a named method that does the one thing wanted (ADR-0044)
```

**Why.** The lists are checked by the bench and nowhere else. An example
that accompanies a companion is handed the real one behind a guard, and the
guard looks up each method the journey calls on it. Production has no guard:
the companion a running app hands a journey is the provider itself. So this
refusal is as good as the `passthrough` groups are complete, which is the
sweep's business.

**The rewrite.** The app's need, which calls the one listed method.

<!-- snippet: examples/smallpress/app/journeys/print_run.rb @ advanced-10 -->
```ruby
  need(:print_status) { |job_id| print_vendor.status(job_id) }
```

### A listed method in the wrong place

The lists are by kind, and each kind has a place: a query in a need's
default, a command in an action, a transaction in a `transact` action. The
guard refuses a listed method called from another place.

**The code.** Chapter 8 left one of these for this chapter. `LabelPurchase`
reads its order in the stage, without the need:

```ruby
  stage def buy
    order = orders.find(@order_id)
```

`find` is a query of `orders`. The app runs. The cop
`Journey/UndeclaredWorldRead` reports this read from a plain method and not
from a stage.

A second: `submit` answers with the earlier job when it is sent a key it has
seen, so it can be used to read.

```ruby
  need(:print_job_id) { |idempotency_key| print_vendor.submit(order_reference: nil, items: [], idempotency_key:) }
```

A need is asked again on every attempt and every reload. This one submits a
print job each time the vendor has none under the key.

**The charter.** The first, in the examples where the bench has an `orders`
to hand the stage:

```
     Journeys::Journey::UndeclaredCompanionUse:
       companion :orders: queries entry point :find called outside any hole; a query is called from a `need` default (ADR-0044)
```

In the others there is no companion to call, and the stage fails with
`UnmetCompanion`. All eleven examples fail.

The second:

```
21 examples, 3 failures

  1) PrintRun passthrough :print_job_id retraces :default to its end
     Failure/Error: need(:print_job_id) { |idempotency_key| print_vendor.submit(order_reference: nil, items: [], idempotency_key:) }

     Journeys::Journey::UndeclaredCompanionUse:
       companion :print_vendor: transactions entry point :submit called inside a need default; a transaction is called from a `transact` action (ADR-0044)
```

**Why.** The gem repeats a need freely and an action never without the
ledger's leave. Those two promises hold only if reads are in needs and
changes are in actions. A read in a stage's body is one no example can
provide, and a change in a need's default is one the ledger does not know
about.

**The rewrite.** The app's lines.

<!-- snippet: examples/smallpress/app/journeys/label_purchase.rb @ advanced-10 -->
```ruby
  stage def buy
    order = self.order
```

<!-- snippet: examples/smallpress/app/journeys/print_run.rb @ advanced-10 -->
```ruby
  need(:print_job_id) { |idempotency_key| print_vendor.find_job(idempotency_key) }
```

### A family that must be chartered

`require_charter` asks for a charter and does not make one. The app has no
use for it, since its one module charters for every journey. The example is
the smallest that shows it: the module's `charter` changed to
`require_charter`, and no journey touched.

```
     Journeys::Journey::StageError:
       LabelPurchase must charter its enactments — `charter :enactments` — required by LabelPurchase
```

The refusal comes when a run is first driven. A base class that calls
`require_charter` leaves each journey of its family to charter itself, and
to do it one axis at a time: `charter :enactments`, then `charter :needs`,
then `charter :companions`. The message names the class the requirement was
made on, which in a concern's `included` block is the journey itself.

### The axes

A bare `charter` is all three.

| Axis | Refuses | When | Where |
|------|---------|------|-------|
| `enactments` | a handover under a name no `enact` or `transact` declares | at the handover | everywhere |
| `needs` | an ask of a need no `need` declares | at the ask | everywhere |
| `companions` | a companion with no lists | when the class is loaded | everywhere |
| `companions` | a method on no list, or a listed one out of its place | at the call | on the bench, where the companion is accompanied |

## The sweep

The sweep is printed at the end of a spec run. It compares what the journey
classes declare with what the examples of the run did, and prints a line for
each thing no example accounts for. It knows what the examples did from two
sources: the bench tells it each trial an example walked and what that trial
passed through, and a listener on the default outfit tells it where each
need's default ran, each effect was handed over, and each excursion started.

```mermaid
flowchart TD
    A["the classes: stages, needs, enactments, excursions"] --> X{compare}
    L["the bench: each trial, its stage, what it passed through"] --> X
    E["a listener: where defaults ran, effects were enacted"] --> X
    X --> F[one line for each thing unaccounted for]
    F --> T[the tally]
    T -- "JOURNEY_SWEEP=strict, whole suite" --> R[the run fails]
```

The app's sweep as chapter 9 left it:

```
== Journey sweep ==
Cancellation
  :close                       reads :time_cancelled through :now's default, proven where :now is declared

PrintRun
  :await_print                 read :poll_interval never passed through
  :submit                      reads :time_print_requested through :now's default, proven where :now is declared
  :await_print                 reads :time_print_checked through :now's default, proven where :now is declared

PrintTally
  :arrive                      no trial walked this stage

1 stage, 1 edge, 0 walks unaccounted for.

passthrough :poll_interval do
  it "…" do
    expect(walk(:await_print)).to …
  end
end

it "…" do
  expect(walk(:arrive)).to …
end
```

A block for each class, a line for each finding with its stage on the left,
then the tally, then the outline of an example for each finding that counts.
Five lines, two that count. They are taken first.

### A default that no example of its class runs

**The code.** Chapter 8 gave `PrintRun` the need `poll_interval`, with a
default that reads the app's configuration through a companion. Its bench
group provides the need, and one example provides another value.

<!-- snippet: examples/smallpress/spec/journeys/print_run_spec.rb @ advanced-09 -->
```ruby
  provide(:line_item) { create_order.line_items.sole }
  provide(:poll_interval) { 30 }
```

Every example of `PrintRun` is given the interval. None runs the block that
finds it. With that block broken,

```ruby
  need(:poll_interval) { settings.poll_intervals }
```

the suite:

```
259 examples, 35 failures
```

```
      3 rspec ./spec/journeys/checkout_spec.rb
     23 rspec ./spec/journeys/fulfillment_spec.rb
      1 rspec ./spec/listeners/log_telemetry_spec.rb
      2 rspec ./spec/listeners/status_feed_spec.rb
      1 rspec ./spec/requests/fulfilling_an_order_spec.rb
      5 rspec ./spec/requests/orders_spec.rb
```

Thirty-five failures in six files, and none in `print_run_spec.rb`. The
break shows in the examples of other classes and of whole orders, which are
the farthest from it and say the least about it.

**The sweep.**

```
PrintRun
  :await_print                 read :poll_interval never passed through
```

A read is passed through when an example lets the need's own default answer,
in a `passthrough` group or with the tag. The sweep saw the default run at
`await_print` and found no trial at that stage that passed it through.

**Why.** The bench answers needs so that a stage can be tried without the
world. Each answer it gives is a default that did not run. The gem cannot
know that a default works, so it asks for one example of the class where the
default is the thing tried.

**The rewrite.** The outline the sweep printed, filled in.

<!-- snippet: examples/smallpress/spec/journeys/print_run_spec.rb @ advanced-10 -->
```ruby
  passthrough :poll_interval do
    accompany(:settings) { Rails.configuration.x.print_run }

    it "waits for as long as the configuration of the app says" do
      run = walk(:await_print, expect: be_waiting)

      expect(run.waiting_on.wake_at).to eq(clock.now + Rails.configuration.x.print_run.poll_interval)
    end
  end
```

With the block broken again, `print_run_spec.rb` has two failures, both in
this group: the example, and the retrace of the default travelog that every
`passthrough` group is given. With the block right, the line is gone from the
sweep.

The same finding is printed for an effect and for a declared excursion:
`enactment :buy_label never passed through`,
`excursion :purchase_label never passed through`. They are the next two.

### An action that no example runs

**The code.** The spec of `LabelPurchase`, without its `passthrough` groups.
Every example provides `buy_label: :bought`, so the transact's action never
runs. An action that passes the carrier a keyword it does not take,

```ruby
    carrier.buy_label(to:, weight_grams:, key: idempotency_key).then { :bought }
```

and the spec, and an order in development:

```
4 examples, 0 failures
```

```
wake 7: waiting at ship
wake 8: waiting at ship
tracking number: nil
```

**The sweep.**

```
== Journey sweep ==
LabelPurchase
  :buy                         enactment :buy_label never passed through

0 stages, 1 edge, 0 walks unaccounted for.

passthrough :buy_label do
  it "…" do
    expect(walk(:buy)).to …
  end
end
```

**Why.** As for a read. A provided answer to a transact is an action that
did not run, and an intercepted `enact` is one too.

**The rewrite.** The group the app has, with the real carrier beside the
journey.

<!-- snippet: examples/smallpress/spec/journeys/label_purchase_spec.rb @ advanced-10 -->
```ruby
  passthrough :buy_label do
    accompany(:carrier) { ShippingCarrier }

    it "buys one label from the carrier" do
      provide bought_label: purchased_label

      walk(:buy)
```

With the group in place and the action still broken, the group fails with
`ArgumentError: unknown keyword: :key`.

### A declared excursion

Smallpress drives its children with `excurse` and `detach`, and declares no
excursion. The example declares one, and is the smallest that shows the
line.

**The code.** `Fulfillment` buys its label through the macro
([from-scratch chapter 8](../from-scratch/08-excursions.md)):

```ruby
  stage def ship
    label = purchase_label(order_id:).label
```

```ruby
  excursion :purchase_label, LabelPurchase, retry_on: LABEL_RETRIES
```

The 63 examples of the fulfillment pass as they are.

**The sweep.**

```
Fulfillment
  :ship                        excursion :purchase_label never passed through
```

**Why.** A declared excursion is an edge of the class, like a need or an
effect, and the sweep wants one trial that names it. The child ran in the
examples that walked `ship`. The finding is that no example says it is the
one where parent and child are tried together.

**The rewrite.**

```ruby
  passthrough :purchase_label do
    it "ships under the label its child bought" do
      provide buy_label: :bought, bought_label: purchased_label, time_shipped: shipped_at

      run = walk(:ship)

      expect(run).to have_enacted(:record_shipment).with(order_id: order.id, label_id: "lbl_123", tracking_number: "1ZTRACK", shipped_at:)
    end
  end
```

With it, the line is gone.

### A stage no example walks

**The code.** `PrintTally` ends when it has heard of every title. Its
examples stop there.

<!-- snippet: examples/smallpress/spec/journeys/print_tally_spec.rb @ advanced-09 -->
```ruby
    continue(expect: :hear)
    continue(expect: :arrive)

    expect(run).to have_enacted(:record_printing).with(order_id: order.id, line_item_id: night_bus, vendor: "perfect-bound-press")
```

`continue(expect: :arrive)` drives the last `hear` and checks where the run
stands. No example drives `arrive`. Nothing is wrong with the tally today:
`arrive` has no body of the app's. It is the stage where a run is marked
finished and its guaranteed effects are checked, and no example of the tally
has seen it finish.

**The sweep.**

```
PrintTally
  :arrive                      no trial walked this stage
```

**Why.** A trial is one attempt of one stage, driven by an example. The gem
knows the stages of a class, and it cannot say that a stage works. It can say
that no example has run one.

**The rewrite.**

<!-- snippet: examples/smallpress/spec/journeys/print_tally_spec.rb @ advanced-10 -->
```ruby
  it "arrives, with nothing left to wait for" do
    run = walk(:arrive)

    expect(run).to be_succeeded
    expect(run.waiting_on).to be_nil
  end
```

`walk(:arrive)` retraces the default travelog to the stage and drives it.

### A stage tried only with the world attached

**The code.** A spec of `LabelPurchase` that a person might write first: one
example, with the real carrier.

```ruby
RSpec.describe LabelPurchase, type: :journey do
  provide(:order) { create_order }
  given { { order_id: order.id } }

  it "buys a label from the carrier and holds it" do
    passthrough :buy_label
    passthrough :bought_label
    accompany(:carrier) { ShippingCarrier }

    run = walk(:buy)

    expect(run.label.tracking_number).to eq(ShippingCarrier::Label.sole.tracking_number)
  end
end
```

The example passes. It says that the stage and the simulator agree today.
When it fails, it does not say which of the two changed, and it cannot try
what the stage does when the carrier limits its rate or shows no label.

**The sweep.**

```
== Journey sweep ==
LabelPurchase
  :arrive                      no trial walked this stage
  :embark                      no trial outside a passthrough group
  :buy                         no trial outside a passthrough group
  (whole)                      passed :buy_label through in an example body; tag it passthrough: :buy_label
  (whole)                      passed :bought_label through in an example body; tag it passthrough: :bought_label

3 stages, 0 edges, 0 walks unaccounted for.
```

Two kinds of line are new. `no trial outside a passthrough group` is for a
stage whose every trial had a seam open. The last two lines are for a
`passthrough` called in the body of an example.

**Why.** For the first: a trial with nothing passed through is the one that
tries the stage's own logic against stated inputs, and a stage without such
a trial has been tried only together with a provider. For the second: a
`passthrough` group, or the tag `passthrough: :name` on an example, is
metadata, which RSpec can choose examples by before any of them runs. A call
in the body is seen by nobody until the example runs. This
kind of line does not count toward the tally. The bench also writes it to
the log, as its finding `untagged_passthrough`.

**The rewrite.** The app's spec: examples that provide and walk, and a group
for each seam.

<!-- snippet: examples/smallpress/spec/journeys/label_purchase_spec.rb @ advanced-10 -->
```ruby
  it "fails when the carrier limits its rate" do
    provide(:buy_label) { raise ShippingCarrier::RateLimited }

    run = walk(:buy, expect: be_failed)

    expect(run.error).to eq(:rate_limited)
  end

  passthrough :order do
    accompany(:orders) { Order }
```

### A need no example answers

**The code.** The stage of the charter's second lesson, with its need
declared:

```ruby
  stage def confirm
    send_confirmation(order_id:) unless test_order
  end

  need(:test_order) { orders.find(order_id).customer.email.end_with?("@smallpress.test") }
```

No example provides `test_order`. Two fail, as they did there, and the
failure is still about the mail:

```
32 examples, 2 failures

rspec ./spec/journeys/checkout_spec.rb:37 # Checkout confirms the order to the customer before it hands the order over
rspec ./spec/journeys/checkout_spec.rb:161 # Checkout passthrough :send_confirmation emails the order confirmation
```

**The sweep.** The run was of one file whose later examples drive a
fulfillment, so the report has a block for each class they touched. The block
for `Checkout`:

```
Checkout
  :confirm                     read :test_order never passed through
  :confirm                     enactment :send_confirmation never passed through
  :confirm                     every trial met a stand-in or archetype for :test_order
```

The third line is the new one. The second is there because the example that
passes `send_confirmation` through failed, and a failed example's trials are
not counted.

**Why.** When an example provides no answer for a need, the bench hands the
stage a stand-in, so that an example about one stage need not state the
inputs of another. A stand-in that is sent a message raises
(`stand_in_asked`, chapter 9). One that is only tested for truth, or passed
along, does not. The gem cannot tell whether the example meant to leave the
need out, so it reports the stage where every trial did.

**The rewrite.** The group says what the need is for most examples, one
example says otherwise, and a `passthrough` group runs the default.

```ruby
  provide(:order) { create_order(total_cents: 1600) }
  provide(:test_order) { false }
```

```ruby
  it "sends no confirmation of a test order" do
    provide test_order: true

    run = walk(:confirm, expect: :hand_over)

    expect(run).not_to have_enacted(:send_confirmation)
  end
```

```ruby
  passthrough :test_order do
    accompany(:orders) { Order }

    it "takes an order for a test order by its customer's address" do
      order.customer.update!(email: "robin@smallpress.test")

      run = walk(:confirm, expect: :hand_over)

      expect(run).not_to have_enacted(:send_confirmation)
    end
  end
```

```
35 examples, 0 failures
```

and the report has no block for `Checkout`.

### A walk that did not reach its end

**The code.** Chapter 9 had a `LabelPurchase` whose transact kept the label
in an instance variable. Ten of its eleven examples failed, the retrace of
the default travelog among them.

**The sweep.** At the foot of that run:

```
== Journey sweep ==
LabelPurchase
  :arrive                      no trial walked this stage
  :buy                         read :order never passed through
  :buy                         enactment :buy_label never passed through
  (whole)                      the :default walk did not reach its end

1 stage, 2 edges, 1 walk unaccounted for.
```

**Why.** Each stage of a class can be walked by some example and the class
still never run from its first stage to its last. The `:default` travelog is
that run, and the sweep asks that it finished. Here it did not, and the three
lines above it come from the same failures: a failed example accounts for
nothing.

**The rewrite.** The journey's, in chapter 9. A sweep under a red suite is
read after the failures are fixed, and most of it goes with them. The line
also appears when a run leaves the retrace out, as `rspec -e "some example"`
does. That is a narrowed run, and the next section is about those.

### A default borrowed from another need

Three lines of the app's sweep do not count toward the tally.

```
  :submit                      reads :time_print_requested through :now's default, proven where :now is declared
```

<!-- snippet: examples/smallpress/app/journeys/print_run.rb @ advanced-10 -->
```ruby
  need(:time_print_requested, default_of: :now)
```

`time_print_requested` has no block of its own. It runs the block of `now`,
and the sweep says where that block is to be tried. The line is an inventory
and asks for nothing. An example that passes the sharing need through removes
it, as chapter 8's `passthrough :time_shipped` did for `Fulfillment`.

## Acting on the sweep

By default the sweep reports and the run passes. `JOURNEY_SWEEP=strict` makes
a finding that counts fail the run. On the app as chapter 9 left it:

```
$ ../../script/exec env JOURNEY_SWEEP=strict bundle exec rspec
...
1 stage, 1 edge, 0 walks unaccounted for.
...
An error occurred in an `after(:suite)` hook.
Failure/Error: raise sweep.tally

RuntimeError:
  1 stage, 1 edge, 0 walks unaccounted for.
...
259 examples, 0 failures, 1 error occurred outside of examples
```

The run exits with status 1. With the two examples of this chapter:

```
$ ../../script/exec env JOURNEY_SWEEP=strict bundle exec rspec
...
== Journey sweep ==
Cancellation
  :close                       reads :time_cancelled through :now's default, proven where :now is declared

PrintRun
  :submit                      reads :time_print_requested through :now's default, proven where :now is declared
  :await_print                 reads :time_print_checked through :now's default, proven where :now is declared

Every stage, edge, and walk accounted for.

Finished in 13.19 seconds (files took 1.06 seconds to load)
262 examples, 0 failures
```

A run of part of the suite cannot make the claim. It charts only the classes
its examples touched, and under `strict` it says so and enforces nothing:

```
$ ../../script/exec env JOURNEY_SWEEP=strict bundle exec rspec spec/journeys/print_tally_spec.rb
== Journey sweep ==
Every stage, edge, and walk accounted for.
partial run; sweep not enforced
```

The record the sweep was made from is written to `tmp/journeys/sweep.json`:
the trials, the walks that finished, and the names seen crossing. It holds
names and no values.

| Line | Counts as | Act |
|------|-----------|-----|
| `no trial walked this stage` | a stage | an example that walks the stage |
| `no trial outside a passthrough group` | a stage | an example that provides the stage's inputs |
| `read :x never passed through` | an edge | a `passthrough :x` group with the companion accompanied |
| `enactment :x never passed through` | an edge | the same, for the effect |
| `excursion :x never passed through` | an edge | the same, for the child |
| `every trial met a stand-in or archetype for :x` | an edge | provide `x`, in the group or an example |
| `the :default walk did not reach its end` | a walk | a `travelog :default` that finishes; fix the failures first |
| `passed :x through in an example body` | nothing | move it to a group or a tag |
| `reads :x through :y's default` | nothing | nothing |

## State of the app

- `PrintRun`'s spec has a `passthrough :poll_interval` group, which runs the
  need's default against the app's configuration.
- `PrintTally`'s spec walks `arrive`.
- The README has the command that runs the suite with the sweep strict.
- No journey changed. The charter refuses nothing the app does, and the sweep
  of the whole suite reads `Every stage, edge, and walk accounted for.`
- Specs: 262 examples.
