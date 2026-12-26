# 8. Guardrails: the cops

The gem ships seven RuboCop cops under the name `Journey/`. Each reads a
journey's source, or a spec's, and reports one way of writing code that works
today and gives up something the gem promises. This chapter turns them on for
Smallpress and takes each in turn: code a person would write, what goes wrong
with it, what the cop says, why, and the code that leaves the cop quiet.

Two of the seven find something in the app as chapter 7 left it.

## Turning them on

The app has run no RuboCop until now. It gains the gem, in the group that
has RSpec,

<!-- snippet: examples/smallpress/Gemfile @ advanced-08 -->
```ruby
  gem "rubocop", "~> 1.0", require: false
```

and a `.rubocop.yml` that loads the seven cops and switches every other cop
off.

<!-- snippet: examples/smallpress/.rubocop.yml @ advanced-08 -->
```yaml
require:
  - rubocop/cop/journey/implicit_world
  - rubocop/cop/journey/undeclared_world_read
  - rubocop/cop/journey/enactment_action
  - rubocop/cop/journey/raw_need_call
  - rubocop/cop/journey/concierge_in_default
  - rubocop/cop/journey/travel_in_journey_example
  - rubocop/cop/journey/process_clock_assignment_in_spec

AllCops:
  NewCops: disable
  SuggestExtensions: false
  DisabledByDefault: true
```

Each cop is a file of the gem, required by its path. `DisabledByDefault`
keeps this chapter to the seven; an app with a style of its own leaves that
line out.

Two cops need to be told about the app.

<!-- snippet: examples/smallpress/.rubocop.yml @ advanced-08 -->
```yaml
Journey/ImplicitWorld:
  Enabled: true
  JourneyModules: [Journeying, OrderJourney]
  Include: ["app/**/*.rb"]

Journey/UndeclaredWorldRead:
  Enabled: true
  ReadVerbs: [find_charge, find_label, find_job, status, for_order]
  Include: ["app/**/*.rb"]
```

A cop reads one file and cannot follow an `include` into another. It takes a
class for a journey when the class body includes `Journey` or
`Journey::Durable`. Smallpress's journeys include `Smallpress::Journeying` or
`Smallpress::OrderJourney`, and `JourneyModules` names those by their last
segment. `ReadVerbs` adds the query methods of the app's providers to the
verbs the second cop already knows (`find`, `where`, `count` and their kin).

The other five are enabled with an `Include` and nothing else. The first run:

```
$ ../../script/exec bundle exec rubocop
Inspecting 87 files
......C......C.........................................................................

Offenses:

app/journeys/cancellation.rb:50:3: C: Journey/EnactmentAction: Rescues: rescue in an action. A failure raises out of the handover, which then records nothing, for the stage to rescue or fail_on to classify.
  rescue ActiveRecord::RecordNotFound
  ^^^^^^
app/journeys/print_run.rb:34:15: C: Journey/ImplicitWorld: Environment: Rails.configuration reads the process environment inside a journey. Read it from the application's configuration through a companion, or take it as a constructor input the caller supplies.
    wait for: Rails.configuration.x.print_run.poll_interval
              ^^^^^^^^^^^^^^^^^^^

87 files inspected, 2 offenses detected
```

```mermaid
flowchart LR
    subgraph app [app/journeys]
        IW[ImplicitWorld]
        UW[UndeclaredWorldRead]
        EA[EnactmentAction]
        RN[RawNeedCall]
        CD[ConciergeInDefault]
    end
    subgraph spec [spec]
        TJ[TravelInJourneyExample]
        PC[ProcessClockAssignmentInSpec]
    end
    IW --- q1([a stage reads the world past its needs])
    UW --- q1
    RN --- q2([a need is asked past the provisioner])
    CD --- q3([a default reads the framework's clock])
    EA --- q4([an action does more than hand over])
    TJ --- q5([a spec moves a clock that is not its own])
    PC --- q5
```

## Journey/ImplicitWorld

A journey reads the world through its needs, its companions and the arguments
it was built with. This cop reports a read that goes round them: the clock,
randomness, the process environment, a file, the network, a global.

### The setting that was already there

**The code.** `PrintRun` waits between two questions to the vendor, for as
long as the app's configuration says.

<!-- snippet: examples/smallpress/app/journeys/print_run.rb @ advanced-07 -->
```ruby
  stage def await_print
    wait for: Rails.configuration.x.print_run.poll_interval
```

<!-- snippet: examples/smallpress/config/application.rb @ advanced-07 -->
```ruby
    config.x.print_run.poll_interval = 30.seconds
```

The specs of `PrintRun` and `Fulfillment` move their clocks by 30 seconds and
expect the wake 30 seconds on. None of them says where 30 comes from. With the
one line of `config/application.rb` changed to `45.seconds`, and no journey
touched:

```
82 examples, 47 failures

  1) Fulfillment buys a label addressed to the customer, under the order's reference
     Failure/Error: run = walk(:ship, expect: :send_shipping_notice)
     Journeys::Journey::TestBench::RetraceFailed:
       travelog :default never reached :ship; waiting on after 45s
```

Forty-seven examples had an input that none of them stated. The one spec that
wanted another interval had to change the process's configuration and put it
back:

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ advanced-07 -->
```ruby
    around do |example|
      settings = Rails.configuration.x
      standing = [ settings.print_run.poll_interval, settings.print_vendor.turnaround ]
      settings.print_run.poll_interval = poll_interval
```

**The cop.**

```
app/journeys/print_run.rb:34:15: C: Journey/ImplicitWorld: Environment: Rails.configuration reads the process environment inside a journey. Read it from the application's configuration through a companion, or take it as a constructor input the caller supplies.
    wait for: Rails.configuration.x.print_run.poll_interval
              ^^^^^^^^^^^^^^^^^^^
```

**Why.** The gem promises that a spec can state every input of a run, and
that a run loaded from its row asks again for what it needs. It can keep
neither promise for a value the stage took from the process: the bench never
saw the read, and has nothing to answer it with.

**The rewrite.** The setting becomes a need, and the configuration a
companion that answers it.

<!-- snippet: examples/smallpress/app/journeys/print_run.rb @ advanced-08 -->
```ruby
  stage def await_print
    wait for: poll_interval
```

<!-- snippet: examples/smallpress/app/journeys/print_run.rb @ advanced-08 -->
```ruby
  need(:poll_interval) { settings.poll_interval }
```

<!-- snippet: examples/smallpress/app/journeys/print_run.rb @ advanced-08 -->
```ruby
  companion(:settings, queries: %i[poll_interval]) { Rails.configuration.x.print_run }
```

`Rails.configuration` is still read, inside a companion's default. That is
one of the places the cop exempts: a default holds what code outside a
journey would write.

The name is a seam, and the specs use it. The two bench groups say what the
interval is, and one example says something else.

<!-- snippet: examples/smallpress/spec/journeys/print_run_spec.rb @ advanced-08 -->
```ruby
  provide(:line_item) { create_order.line_items.sole }
  provide(:poll_interval) { 30 }
```

<!-- snippet: examples/smallpress/spec/journeys/print_run_spec.rb @ advanced-08 -->
```ruby
  it "waits for as long as it is told to" do
    provide poll_interval: 5

    run = walk(:await_print, expect: be_waiting)

    expect(run.waiting_on.wake_at).to eq(clock.now + 5)
  end
```

The `around` hook above stays. Its examples are of `type: :model`, drive the
real vendors, and change the vendor's turnaround as well, which is the
provider's setting and not the journey's.

### A stage that reads the clock

**The code.** `PrintRun` gives up on a job that has been at the printer more
than two hours. The check, written the short way:

```ruby
  def check_again
    fail!(:print_overdue) if Time.current - @requested_at > ALLOWANCE
    stage :await_print
  end
```

A spec that says the job was requested on 1 March, and asks only that the run
wait again while the job prints:

```ruby
  it "waits again while the job prints" do
    retrace(to: :waiting_for_the_printer)
    elapse 30
    provide(:print_status, "pj_123") { :printing }

    continue(expect: :await_print)
  end
```

```
  2) PrintRun waits again while the job prints
     Failure/Error: continue(expect: :await_print)
     Journeys::Journey::TestBench::ExpectationFailed:
       continue(expect: :await_print) was not met; failed
```

The spec's clock says thirty seconds have passed. The stage read the
machine's clock, which is months after 1 March, and the run failed as overdue.
The example would pass on the day it was written, with a request time taken
from the same machine.

**The cop.**

```
app/journeys/print_run.rb:48:30: C: Journey/ImplicitWorld: Time: Time.current reads the process clock inside a journey. Name the instant as a need with as: Time, asked by the stage that uses it (an enactment receives it through its docket payload:).
    fail!(:print_overdue) if Time.current - @requested_at > ALLOWANCE
                             ^^^^^^^^^^^^
```

**Why.** An instant a journey decides by is an input like any other. While
the stage reads the process clock, a spec cannot state it, and two attempts
at the same stage cannot be told what time it was.

**The rewrite** is the code the app has: each instant is a need with a name,
whose default is another need's.

<!-- snippet: examples/smallpress/app/journeys/print_run.rb @ advanced-08 -->
```ruby
  def check_again
    fail!(:print_overdue) if time_print_checked - @requested_at > ALLOWANCE
    stage :await_print
  end
```

<!-- snippet: examples/smallpress/app/journeys/print_run.rb @ advanced-08 -->
```ruby
  need(:time_print_requested, default_of: :now)
  need(:time_print_checked, default_of: :now)
```

<!-- snippet: examples/smallpress/spec/journeys/print_run_spec.rb @ advanced-08 -->
```ruby
  it "fails when printing takes more than two hours" do
    retrace(to: :waiting_for_the_printer)
    elapse 30
    provide(:print_status, "pj_123") { :printing }
    provide(:time_print_checked) { requested_at + 2.hours + 1.second }

    run = continue(expect: be_failed)

    expect(run.error).to eq(:print_overdue)
  end
```

### What it reads, and where it does not look

| Category | Reported |
|----------|----------|
| Time | `Time.now`, `Time.current`, `Date.today`, `sleep`, `2.hours.ago` |
| Randomness | `rand`, `Random`, `SecureRandom`, `.sample`, `.shuffle` |
| Environment | `ENV`, `Rails.env`, `Rails.configuration`, `Rails.cache`, `Rails.root` |
| Files | `File.read`, `Dir.glob`, `system`, backticks |
| Network | `Net::HTTP`, `URI.open`, sockets |
| Globals | `Thread.current`, `Fiber[]` |
| Sql | `RANDOM()` in a string |

`Telltales:` in the configuration adds to a category, and `RowStamps:` names
the timestamp columns of a row (`.created_at`, `.updated_at`) to report under
Time. A need's default may
read the clock, randomness and globals; a companion's default may read
anything but the clock, which it may hand on as a lambda for its collaborator
to call. `initialize` may read a global. Every other method of a journey
class is in scope, private helpers and enactment bodies among them.

The cop sees the text of one class. A clock read by a model the journey
calls, such as `Order#record_payment`, is out of its sight.

## Journey/TravelInJourneyExample

**The code.** The author of the stage above, with `Time.current` still in it,
wants an example of the overdue job, and moves the clock the way a Rails spec
does.

```ruby
  it "fails when printing takes more than two hours" do
    retrace(to: :waiting_for_the_printer)
    provide(:print_status, "pj_123") { :printing }

    run = travel_to(requested_at + 2.hours + 31.seconds) { continue(expect: be_failed) }

    expect(run.error).to eq(:print_overdue)
  end
```

```
  1) PrintRun fails when printing takes more than two hours
     Failure/Error: run = travel_to(requested_at + 2.hours + 31.seconds) { continue(expect: be_failed) }
     ArgumentError:
       `travel_to` moves the process clock, which is not a journey example's to move. State the time with `provide`, or move the example's clock with `elapse`; a claim about process time belongs in a non-journey group (ADR-0040 §6).
```

The bench refuses the call when the example runs.

**The cop** says the same before anything runs.

```
spec/journeys/print_run_spec.rb:67:11: C: Journey/TravelInJourneyExample: travel_to moves the process clock, which is not a journey example's to move. State the time with provide, or move the example's clock with elapse; a claim about process time belongs in a non-journey group (ADR-0040 §6).
    run = travel_to(requested_at + 2.hours + 31.seconds) { continue(expect: be_failed) }
          ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
```

**Why.** A journey example has one clock, the bench's. Waits come due by it
and `elapse` moves it. `travel_to` moves a second clock, the process's, and an
example with two clocks passes or fails by which one each line of the journey
happened to read.

**The rewrite** is the example at the end of the last section: `elapse` for
the wait, `provide` for the instant.

The cop reports `travel_to`, `travel` and `freeze_time` under any group or
example tagged `type: :journey`, and `Journey.clocked`, which the bench does
not refuse at run time. `MovingHelpers:` lists an app's own wrappers round
the Rails helpers. The app's `type: :model` and request specs use `travel`
freely. They are not journey examples, and the process clock is theirs.

## Journey/UndeclaredWorldRead

`ImplicitWorld` knows a list of telltales. This cop reports the reads that
list cannot hold: a query on a record class, and a query on a companion made
from the body of a stage.

### A record

**The code.** `Checkout#charge` needs the order. The class it comes from is
right there.

```ruby
  stage def charge
    order = Order.find(order_id)
    charge_card(order_id:, amount_cents: order.total_cents, card_token: order.card_token, idempotency_key: order.reference)
```

Every example of `Checkout` that puts its order in the table goes on passing.
This one states an order and puts nothing in the table:

<!-- snippet: examples/smallpress/spec/journeys/checkout_spec.rb @ advanced-08 -->
```ruby
  it "charges what the order came to, whatever the table says" do
    provide order: Order.new(id: 7, total_cents: 2400, card_token: "tok_amex")
    provide charge_card: :charged, charge_id: "ch_123"

    run = walk(:charge, given: { order_id: 7 }, expect: :confirm)

    expect(run).to have_enacted(:charge_card).with(order_id: 7, amount_cents: 2400, card_token: "tok_amex", idempotency_key: "SP-000007")
  end
```

```
  1) Checkout charges what the order came to, whatever the table says
     Failure/Error: run = walk(:charge, given: { order_id: 7 }, expect: :confirm)
     Journeys::Journey::TestBench::ExpectationFailed:
       continue(expect: :confirm) was not met; snagged at :charge
       Stand-ins asked:
         (none)
       Seams crossed:
         [nil] provision:order ()
         [nil] provision:charge_card ()
         [nil] provision:charge_id ()
         [:embark] trial:embark (committed)
         [:charge] trial:charge (snagged)
```

The order was provided and nothing asked for it. The stage went to the table,
found no row 7, and snagged.

**The cop.**

```
app/journeys/checkout.rb:15:13: C: Journey/UndeclaredWorldRead: Records: Order.find reads rows from a plain method body. Make the read a need asked by the stage that uses it, answered by a companion, or hand the result straight to an enact or excurse.
    order = Order.find(order_id)
            ^^^^^^^^^^
```

**Why.** The same promise as before: every input can be stated. A read the
journey does not name is one a spec can only supply by arranging the world,
and one that no listener hears and no sweep counts.

**The rewrite** is the app's own line, and the example above passes against
it.

<!-- snippet: examples/smallpress/app/journeys/checkout.rb @ advanced-08 -->
```ruby
  stage def charge
    order = self.order
```

<!-- snippet: examples/smallpress/app/journeys/smallpress/order_journey.rb @ advanced-08 -->
```ruby
    need(:order) { orders.find(order_id) }
```

### A companion

**The code.** `Cancellation#refund` asks the gateway for the charge. The
gateway is a declared companion, and `find_charge` is on its list of queries.

```ruby
  stage def refund
    charge_id = gateway.find_charge(order.reference)
    refund_charge(order_id:, charge_id:) if charge_id
  end
```

```
38 examples, 25 failures

  1) Cancellation records the cancellation and tells the customer
     Failure/Error: charge_id = gateway.find_charge(order.reference)
     Journeys::Journey::UnmetCompanion:
       companion :gateway for Cancellation: nothing on this isolated scout answers it; register bench.companion(:gateway) { … } in JourneyTestBenchSupport.configure, or accompany(:gateway) { … }
```

Each of the 25 provided `charge_id`. Each now needs a gateway.

**The cop.**

```
app/journeys/cancellation.rb:17:17: C: Journey/UndeclaredWorldRead: Companions: gateway.find_charge reads the world through a companion from a plain method body. A companion is a collaborator, not a free pass to read the world: make the read a need asked by the stage that uses it, or hand the result straight to an enact or excurse.
    charge_id = gateway.find_charge(order.reference)
                ^^^^^^^^^^^^^^^^^^^
```

**Why.** A companion is how a fact is answered. The fact is the need. A
stage that asks the companion has a fact with no name, and a spec has to
supply the whole collaborator to supply one answer.

**The rewrite** is the app's line.

<!-- snippet: examples/smallpress/app/journeys/cancellation.rb @ advanced-08 -->
```ruby
  stage def refund
    charge_id = need(:charge_id, order.reference)
    refund_charge(order_id:, charge_id:) if charge_id
  end
```

<!-- snippet: examples/smallpress/app/journeys/cancellation.rb @ advanced-08 -->
```ruby
  need(:charge_id) { |idempotency_key| gateway.find_charge(idempotency_key) }
```

### Where it does not look

A read is quiet inside a need's or a companion's default, inside an enactment
or transact body, and where its result is handed straight to an enactment as
an argument. `orders.find(order_id)` in `enact def record_payment!` is such a
read.

The cop knows a companion by the `companion(:name)` line in the class it is
reading. `orders` is declared in `Smallpress::Journeying`, in another file,
and `orders.find(order_id)` in a stage of `Checkout` is not reported. The
bench refuses that call, in an example that accompanies `orders`
([chapter 10](10-guardrails-charter-and-sweep.md)).

## Journey/EnactmentAction

An enactment hands something to the world, and the ledger records that it was
handed over. This cop reads the body of each `enact` and `transact` and
reports what is more than a handover. It has six categories.

### The rescue that was already there

**The code.** `Cancellation` voids the shipping label. The carrier raises
`ActiveRecord::RecordNotFound` for a label it holds no active copy of, which
is what a run meets when its process died after the void and before the stage
ended. The transact took that as done.

<!-- snippet: examples/smallpress/app/journeys/cancellation.rb @ advanced-07 -->
```ruby
  docket unique_by: :order_id, to: Symbol
  transact def void_label!(order_id:, label_id:)
    carrier.void_label(label_id).then { :voided }
  rescue ActiveRecord::RecordNotFound
    :already_void
  end
```

The carrier raises the same error for a label id it has never sold. With a
real label on file and a mistyped id provided for it, the run goes past
`void`:

```
enacted?: true; active labels: 1
```

The ledger says the run handed a void to the carrier. The carrier refused the
call, and the label is still active.

**The cop.**

```
app/journeys/cancellation.rb:50:3: C: Journey/EnactmentAction: Rescues: rescue in an action. A failure raises out of the handover, which then records nothing, for the stage to rescue or fail_on to classify.
  rescue ActiveRecord::RecordNotFound
  ^^^^^^
```

**Why.** A ledger entry means "we handed this over, and when". The gem
cannot mean that by it while an action may catch a refusal and return as if
nothing had happened: the entry is written, a transact's answer is kept, and
every later attempt gets that answer back without asking the carrier again.

**The rewrite.** The action is one call. What a refusal means is decided in
the journey, by the method that asked for the handover.

<!-- snippet: examples/smallpress/app/journeys/cancellation.rb @ advanced-08 -->
```ruby
  stage def void
    label = need(:label, order.reference)
    void_unless_already_void(label) if label
  end

  def void_unless_already_void(label)
    void_label(order_id:, label_id: label.id)
  rescue ActiveRecord::RecordNotFound
    nil
  end
```

<!-- snippet: examples/smallpress/app/journeys/cancellation.rb @ advanced-08 -->
```ruby
  docket unique_by: :order_id, to: Symbol
  transact def void_label!(order_id:, label_id:) = carrier.void_label(label_id).then { :voided }
```

The run still goes past `void` when the carrier refuses. The ledger no longer
says otherwise.

<!-- snippet: examples/smallpress/spec/journeys/cancellation_spec.rb @ advanced-08 -->
```ruby
    it "writes down no void that the carrier refused" do
      provide(label: ShippingCarrier::PurchasedLabel.new(id: "lbl_mistyped", tracking_number: "1ZTRACK"))

      run = walk(:void, expect: :close)

      expect(run).not_to be_enacted(:void_label, order_id: order.id)
      expect(ShippingCarrier::Label.active.count).to eq(1)
    end
```

The example of the process that died after the void passes as it did.

### The other five categories

These are not in the app. Each is an action a person might write for
Smallpress, run through the cop in a scratch file.

**StateWrites.** The label purchase keeps what the carrier returned.

```ruby
  docket unique_by: :order_id, to: Symbol
  transact def buy_label!(order_id:, to:, weight_grams:, idempotency_key:)
    @label = carrier.buy_label(to:, weight_grams:, idempotency_key:)
    :bought
  end
```

```
app/journeys/scratch_actions.rb:6:5: C: Journey/EnactmentAction: StateWrites: an action wrote @label: a result the journey reads is a need, or a transact if repeating the effect would be harmful.
app/journeys/scratch_actions.rb:7:5: C: Journey/EnactmentAction: Statements: an action is one handover, in at most 1 statement; this one has more. A stage that does more is a stage def calling an enact def, and argument shaping belongs in the docket's payload:.
```

On a second attempt the transact answers `:bought` from the ledger and does
not run, and `@label` is `nil`.
[Chapter 9](09-guardrails-diagnostics.md) runs this one. The app reads the
label back with the need `bought_label`.

**Emits.** The confirmation says that it was sent.

```ruby
  enact def send_confirmation!(order_id:)
    mailer.confirmation(orders.find(order_id)).deliver_later.tap { emit("order.confirmed", order_id:) }
  end
```

```
app/journeys/scratch_actions.rb:12:68: C: Journey/EnactmentAction: Emits: emit in an action. An emit about the result belongs in the stage, which reads the result as a need or a transact; one about the handover is a listener on :effect_enacted.
```

The event `effect_enacted` already says it, to every listener
([chapter 7](07-listeners-and-telemetry.md)).

**Loops.** One enactment records every title printed.

```ruby
  enact def record_printings!(order_id:, printed:)
    printed.each { |title| orders.find(order_id).record_printing(title.line_item_id, title.vendor) }
  end
```

```
app/journeys/scratch_actions.rb:16:13: C: Journey/EnactmentAction: Loops: each loops in an action. A loop over effects lives in a stage, which hands each item to a one-line enactment, or one call hands the whole set over in one round trip.
```

A failure at the third title leaves two written and no ledger entry, and the
next attempt writes them again.

**RunEndings.** The charge decides that the run is over.

```ruby
  transact def charge_card!(order_id:, amount_cents:, card_token:, idempotency_key:)
    gateway.charge(amount_cents:, card_token:, idempotency_key:) ? :charged : fail!(:card_declined)
  end
```

```
app/journeys/scratch_actions.rb:21:79: C: Journey/EnactmentAction: RunEndings: fail! in an action. Only a stage decides how the run ends.
```

The app declares `fail_on PaymentGateway::CardDeclined, reason: :card_declined`
and lets the error leave the action.

**Statements.** The shipment is recorded and the customer told, in one
action.

```ruby
  enact def record_shipment!(order_id:, label_id:, tracking_number:, shipped_at:)
    order = orders.find(order_id)
    order.record_shipment(label_id:, tracking_number:, shipped_at:)
    mailer.shipped(order).deliver_later
  end
```

```
app/journeys/scratch_actions.rb:26:5: C: Journey/EnactmentAction: Statements: an action is one handover, in at most 1 statement; this one has more. A stage that does more is a stage def calling an enact def, and argument shaping belongs in the docket's payload:.
```

One ledger entry cannot say which of two effects happened. The app has two
enactments, in two stages. `MaxStatements:` raises the limit.

The cop reads the body and nothing the body calls. A helper that sets an
instance variable on the action's behalf is seen at run time, by the
diagnostic `effect_wrote_state`.

## Journey/RawNeedCall

Smallpress has no `need def`, so this lesson writes one first. It is the
smallest example the app allows.

**The code.** A need's default can be a method
(the [from-scratch track](../from-scratch/03-needs-companions-and-the-bench.md)).
`LabelPurchase` reads its order:

```ruby
  need def order! = orders.find(@order_id)
```

`need def order!` declares the need `order`. The method `order!` is its
default, and the macro adds the reader `order`, which asks the need. The
stage's first line is `order = self.order`, because a bare `order` on the
right of that assignment is the local variable. The bang method is there, and
reads better:

```ruby
  stage def buy
    order = order!
```

The app runs as before. Its specs do not:

```
11 examples, 11 failures

  1) LabelPurchase holds the label it bought when it has finished
     Failure/Error: need def order! = orders.find(@order_id)
     Journeys::Journey::UnmetCompanion:
       companion :orders for LabelPurchase: nothing on this isolated scout answers it; register bench.companion(:orders) { … } in JourneyTestBenchSupport.configure, or accompany(:orders) { … }
```

Every example provides `order`. The stage did not ask for it.

**The cop.**

```
app/journeys/label_purchase.rb:15:13: C: Journey/RawNeedCall: order! is the default of need def order!; calling it skips the provisioner. Ask order.
    order = order!
            ^^^^^^
```

**Why.** The bang is the last rung of the ladder a need is answered by, the
one that runs when nothing else has an answer. Called directly, it is a plain
method: nothing is provided in its place, no `need_resolved` is fired, and a
diagnostic that counts asks counts none.

**The rewrite.** `order = self.order`, with which the eleven examples pass.

## Journey/ConciergeInDefault

**The code.** A journey has a clock at hand. `journey_concierge.now` is the
time the framework schedules waits by, and on the bench `elapse` moves it. The
app's one clock need could read it, so that a spec that elapses thirty seconds
sees `now` move by thirty seconds.

```ruby
    need(:now) { journey_concierge.now }
```

An example that lets the default run, and asks that a shipment be filed under
about the present time:

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ advanced-08 -->
```ruby
  passthrough :time_shipped do
    it "files the shipment under the time it shipped" do
      retrace(to: :ship)
      provide buy_label: :bought, bought_label: purchased_label

      run = continue

      expect(run).to have_enacted(:record_shipment).with(order_id: order.id, label_id: "lbl_123", tracking_number: "1ZTRACK", shipped_at: be_within(1.minute).of(Time.current))
    end
  end
```

```
       expected Fulfillment to have enacted :record_shipment with(order_id: 1, label_id: "lbl_123", tracking_number: "1ZTRACK", shipped_at: ...), but found none. Recorded:
         (order_id: 1, label_id: "lbl_123", tracking_number: "1ZTRACK", shipped_at: 2000-01-01 00:00:30 UTC)
```

The order shipped thirty seconds into the year 2000, which is where the
bench's clock starts.

**The cop.**

```
app/journeys/smallpress/journeying.rb:7:18: C: Journey/ConciergeInDefault: journey_concierge is framework machinery in a default. A default holds what non-journey code would write: Time.current.
    need(:now) { journey_concierge.now }
                 ^^^^^^^^^^^^^^^^^
```

**Why.** The concierge's clock is for waits. In production it happens to
agree with the wall clock; on the bench it is a counter, and a host may set
it apart for its own reasons. A domain time taken from it is right only while
the two agree, and the gem does not promise that they do.

**The rewrite** is the line the app has, and the example passes.

<!-- snippet: examples/smallpress/app/journeys/smallpress/journeying.rb @ advanced-08 -->
```ruby
    need(:now) { Time.current }
```

The cop reports `journey_concierge`, `Journey.clock` and `Journey.now` in the
default of a need or a companion. In a stage the last two are
`ImplicitWorld`'s.

## Journey/ProcessClockAssignmentInSpec

**The code.** `Journeys::Journey.clock` is the framework's clock for the
whole process. An example in the `type: :model` group of `Fulfillment` wants
a fixed time for a wake, and sets it.

```ruby
  it "books its wake 30 seconds after it parks" do
    Journeys::Journey.clock = -> { Time.utc(2026, 3, 1, 9, 0) }

    launch
    perform_enqueued_jobs

    expect(row.wake_at).to eq(Time.utc(2026, 3, 1, 9, 0, 30))
  end
```

Run alone it passes. Run before the example that follows it in the file:

```
$ rspec spec/journeys/fulfillment_spec.rb:387 spec/journeys/fulfillment_spec.rb:396 --order defined --format documentation

Fulfillment
  books its wake 30 seconds after it parks
```

Nothing more is printed. The second example was stopped by hand after 25
seconds. The framework's clock stands at nine o'clock on 1 March for the rest
of the process, the print run's wait never comes due, and the example's loop
over due jobs does not end.

**The cop.**

```
spec/journeys/fulfillment_spec.rb:388:5: C: Journey/ProcessClockAssignmentInSpec: Journeys::Journey.clock= sets the process-wide clock, which every later example in the process reads. Restore it from Journey.process_clock in an around hook or an ensure, or move a journey example's clock with elapse (ADR-0040 §6).
    Journeys::Journey.clock = -> { Time.utc(2026, 3, 1, 9, 0) }
    ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
```

**Why.** `clock=` is a setting of the process, and RSpec restores nothing it
did not set. An example that leaves it changed decides the time for every
example after it, in an order that changes with the seed.

**The rewrite.** In a group that is not a journey group the process clock is
the one to move, and Rails puts it back.

```ruby
  it "books its wake 30 seconds after it parks" do
    travel_to Time.utc(2026, 3, 1, 9, 0) do
      launch
      perform_enqueued_jobs

      expect(row.wake_at).to eq(Time.utc(2026, 3, 1, 9, 0, 30))
    end
  end
```

An example that must set the framework's clock apart from the process's
restores it. The cop is quiet for an assignment under an `around` hook, or
inside an `ensure`, that puts back what `Journey.process_clock` held.

```ruby
    around do |example|
      seeded = Journeys::Journey.process_clock
      example.run
    ensure
      Journeys::Journey.clock = seeded
    end
```

With both in the file, the three examples pass in order and the cop reports
nothing. The app keeps neither: its example of the wake uses `freeze_time`,
and was there before this chapter.

## Holding what cannot be fixed today

An app that turns the cops on late has more than two offences. Three of the
cops (`ImplicitWorld`, `UndeclaredWorldRead` and `EnactmentAction`) take a
`Held:` map: for a category and a file, the number of offences that may
stay.

```yaml
Journey/EnactmentAction:
  Held:
    Rescues:
      app/journeys/cancellation.rb: 1
```

The count is exact. One more offence in the file reports them all; one fewer
reports the allowance as stale and names the number to set, so a held file
can only get better. Smallpress holds nothing.

## The run that is quiet

```
$ ../../script/exec bundle exec rubocop
Inspecting 87 files
.......................................................................................

87 files inspected, no offenses detected
```

| Cop | Reads | Reports |
|-----|-------|---------|
| `ImplicitWorld` | a journey class | the clock, randomness, the environment, files, the network, globals |
| `UndeclaredWorldRead` | a journey class | a query on a record class, or on a companion from a plain method |
| `EnactmentAction` | `enact` and `transact` bodies | a state write, an emit, a loop, a rescue, a run ending, a second statement |
| `RawNeedCall` | a journey class | a call to the `name!` of a `need def name!` |
| `ConciergeInDefault` | need and companion defaults | `journey_concierge`, `Journey.clock`, `Journey.now` |
| `TravelInJourneyExample` | `type: :journey` groups | `travel_to`, `travel`, `freeze_time`, `Journey.clocked` |
| `ProcessClockAssignmentInSpec` | specs | `Journey.clock =` that nothing restores |

## State of the app

- `.rubocop.yml` is new, and `rubocop` is in the Gemfile. The seven
  `Journey/*` cops run over `app/` and `spec/` and report nothing.
- `PrintRun` has the need `poll_interval` and the companion `settings`. No
  stage of the app reads `Rails.configuration`.
- `Cancellation`'s transact `void_label` is one call. The rescue of a label
  that is already void is in `void_unless_already_void`, a method of the
  journey.
- Specs: 257 examples. The bench groups of `PrintRun` and `Fulfillment`
  provide `poll_interval`. The sweep at the end of the run has a new line,
  `PrintRun :await_print  read :poll_interval never passed through`, which
  chapter 10 takes up.
