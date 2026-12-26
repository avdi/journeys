# 11. Faults and crashes in specs

A stage that charges a card can stop in three ways. An error is raised and
the journey sees it. The process dies and nothing sees it. The stage ends and
the store refuses to write what it did. Each leaves a different row behind,
and the next attempt starts from that row.

The bench has a verb for each: `fail_at`, `crash_in` and `refuse_write`. The
specs of Smallpress use the first two in one form each. This chapter takes
every form of all three, and uses them to show that an order's card is
charged once and its label bought once, wherever the stage stops.

```mermaid
sequenceDiagram
    participant S as the stage charge
    participant G as the gateway
    participant L as the ledger
    participant R as the row
    Note over S: crash_in(:charge)
    S->>G: charge_card is handed over
    Note over S,G: fail_at(:charge_card) raises here, before the action
    G-->>S: the action returns
    Note over S,G: fail_at(:charge_card, after_effect: true), crash_in(:charge, after: :charge_card)
    S->>L: charge_card is recorded
    Note over S: the charge id is asked for and filed
    Note over S: fail_at(:charge, after: :body), crash_in(:charge, after: :body)
    S->>R: the boundary is written
    Note over S,R: refuse_write(Checkout, at: :charge)
```

| | The journey reacts | The row | The ledger of the next attempt |
|---|---|---|---|
| a fault (`fail_at`) | yes: it snags or fails | written, at the stage | what the stage recorded before the fault |
| a crash (`crash_in`) | no | as the boundary before left it | as of the boundary before |
| a refused write (`refuse_write`) | in memory only | as the boundary before left it | as of the boundary before |

## Faults

### By hand, and with `fail_at`

A provided block can raise. `Checkout`'s spec says that a declined card fails
the run in that way:

<!-- snippet: examples/smallpress/spec/journeys/checkout_spec.rb @ advanced-11 -->
```ruby
  it "fails when the card is declined" do
    provide(:charge_card) { raise PaymentGateway::CardDeclined }

    run = walk(:charge, expect: be_failed)
```

A gateway that times out once and then answers needs a block that counts:

```ruby
  it "snags when the gateway times out, and charges when driven again" do
    attempts = 0
    provide(:charge_card) { (attempts += 1) == 1 ? raise(PaymentGateway::Timeout) : :charged }
    provide charge_id: "ch_123"
    retrace(to: :charge)

    run = continue(expect: be_snagged)
    expect(run).to be_at_charge

    continue(expect: :confirm)
  end
```

The example passes. The counter is the example's own machinery, and the
answer and the failure are in one block. `fail_at` takes the failure out:

<!-- snippet: examples/smallpress/spec/journeys/checkout_spec.rb @ advanced-11 -->
```ruby
  it "snags when the gateway times out, and charges when driven again" do
    retrace(to: :charge)
    fail_at(:charge_card, with: PaymentGateway::Timeout, once: true)
    provide charge_card: :charged, charge_id: "ch_123"

    run = continue(expect: be_snagged)
    expect(run).to be_at_charge

    continue(expect: :confirm)
  end
```

`fail_at(name, with:)` makes the named need or effect raise when the journey
next crosses it. `with:` is an error class or an error. The raise comes from
the bench, at the place the journey asks, so the stage's attempt classifies
it as it would the gateway's own error: a class the journey names in
`fail_on` fails the run, and any other snags it.

### Every attempt

`once: true` fires at the first crossing and is spent. Without it the fault
fires at every crossing, on every attempt. With an error the journey fails
on, one attempt is the whole story:

<!-- snippet: examples/smallpress/spec/journeys/checkout_spec.rb @ advanced-11 -->
```ruby
  it "fails, and is not charged, however often it is driven while the card is declined" do
    retrace(to: :charge)
    fail_at(:charge_card, with: PaymentGateway::CardDeclined)

    run = continue(expect: be_failed)

    expect(run.error).to eq(:card_declined)
    expect(run).not_to have_enacted(:charge_card)
  end
```

`not_to have_enacted(:charge_card)` holds because a fault on an effect
strikes before the handover is filed. Nothing is recorded and the action does
not run.

`Fulfillment`'s spec uses a standing fault with an error that snags, to drive
the same stage three times: `fail_at(:submit_print_job, with:
PrintVendor::Unavailable)` snags twice and the third attempt turns to the
second vendor ([chapter 1](01-condition-handling.md)).

### One instance

A need asked with an instance, and an effect with `unique_by:`, have one
address for each instance: `print_status["pj_7"]`, `submit_print_job[7]`.
`fail_at(name, instance, with:)` strikes one address and leaves the others.

An order of two titles hands `submit_print_job` over twice, once for each
line item. The vendor rejects one:

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ advanced-11 -->
```ruby
      it "holds one title's rejection at submission until the other title is printed, then sends it elsewhere" do
        retrace(to: :print)
        fail_at(:submit_print_job, night_bus.id, with: PrintVendor::Rejected, once: true)
        continue(expect: be_waiting)
        elapse 30
        status(moss_atlas, :done)

        sent_elsewhere = hearing_telemetry { continue(expect: :print) }.sole
        run = continue(expect: be_waiting)

        expect(sent_elsewhere.attributes).to include(line_item_id: night_bus.id, from: "staple-and-fold", to: "perfect-bound-press")
        expect(run).to have_enacted(:submit_print_job, moss_atlas.id).once
        expect(run).to have_enacted(:submit_print_job, night_bus.id).once
      end
```

`have_enacted(:submit_print_job, night_bus.id)` reads the same address. It
counts one handover for the rejected title: the one the second vendor took.
The first was struck before it was filed.

The same for a need. The vendor answers for one job and cannot be reached
for the other:

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ advanced-11 -->
```ruby
      it "records the title that printed, and snags, when the vendor cannot be asked about the other" do
        retrace(to: :print)
        continue(expect: be_waiting)
        elapse 30
        status(moss_atlas, :done)
        fail_at(:print_status, "pj_#{night_bus.id}", with: PrintVendor::Unavailable, once: true)

        run = continue(expect: be_snagged)

        expect(run.error).to be_a(PrintVendor::Unavailable)
        expect(run).to have_enacted(:record_printing).once.with(order_id: order.id, line_item_id: moss_atlas.id, vendor: "staple-and-fold")
      end
```

`fail_at("print_status[pj_7]", with:)` is the same address written out. A
bare `fail_at(:print_status)` strikes every instance. The two are separate
addresses and both may be armed.

### After the effect

A fault on an effect strikes before the action. The failure that costs money
is the other one: the gateway takes the charge, and its answer does not
arrive. Neither form above says it. A provided answer stands in for the
action, and a fault strikes before the action runs.

`after_effect: true` moves the fault to the far side of the action. In a
`passthrough` group the action is the real one:

<!-- snippet: examples/smallpress/spec/journeys/checkout_spec.rb @ advanced-11 -->
```ruby
  passthrough :charge_card do
    accompany(:gateway) { PaymentGateway }
```

<!-- snippet: examples/smallpress/spec/journeys/checkout_spec.rb @ advanced-11 -->
```ruby
    it "charges once when the gateway takes the money and its answer is lost" do
      provide charge_id: "ch_123"
      retrace(to: :charge)
      fail_at(:charge_card, with: PaymentGateway::Timeout, once: true, after_effect: true)

      continue(expect: be_snagged)
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
      run = continue(expect: :confirm)

      expect(run).to have_enacted(:charge_card).exactly(2).times
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end
```

After the snag the gateway holds one charge and the ledger holds none: the
fault is raised after the action returns and before the ledger records the
handover. The second attempt finds nothing under `charge_card` for the order
and hands it over again. `unique_by:` does not help here. It reads the
ledger, and the ledger was never told.

A failing example prints the seams it crossed. For this one, with its last
line broken on purpose:

```
         [:charge] need:order (registry)
         [:charge] companion:gateway (registry)
         [:charge] enactment:charge_card[1] (ran)
         [:charge] fault:charge_card[1] ()
         [:charge] trial:charge (snagged)
         [:charge] need:order (registry)
         [:charge] enactment:charge_card[1] (ran)
         [:charge] need:charge_id[<a String of 9 characters>] (provided)
         [:charge] enactment:record_payment (intercepted)
         [:charge] trial:charge (committed)
```

Two handovers ran, and there is one charge. What kept the second from taking
money is the order's reference, which the stage sends as the idempotency key
and the gateway answers by. That is the claim of the example: the ledger
covers a repeat the journey knows of, and the key covers the one it does
not.

```mermaid
sequenceDiagram
    participant C as Checkout
    participant L as its ledger
    participant G as PaymentGateway
    C->>G: charge, key SP-000001
    G-->>C: taken
    Note over C: the fault: the answer is lost, the stage snags
    Note over L: nothing recorded
    C->>L: charge_card for this order?
    L-->>C: no
    C->>G: charge, key SP-000001
    G-->>C: the charge it holds under that key
    C->>L: charge_card recorded
```

### At the stage's exit

`fail_at(stage, with:, after: :body)` raises when the stage's body has
returned and before its boundary is written. Everything the body did stands:
its effects are on the ledger, since the ledger records each as its action
returns. The stage snags, the row is written with the cursor on the same
stage, and the next attempt enters a stage whose work is done.

<!-- snippet: examples/smallpress/spec/journeys/checkout_spec.rb @ advanced-11 -->
```ruby
  it "does not charge again when the stage is entered again with its work done" do
    provide charge_card: :charged, charge_id: "ch_123"
    retrace(to: :charge)
    fail_at(:charge, with: IOError, once: true, after: :body)

    continue(expect: be_snagged)
    run = continue(expect: :confirm)

    expect(run).to have_enacted(:charge_card).once
    expect(run).to have_enacted(:record_payment).exactly(2).times
  end
```

The seams of the second attempt:

```
         [:charge] fault:charge ()
         [:charge] trial:charge (snagged)
         [:charge] need:order (registry)
         [:charge] replay:charge_card[1] ()
         [:charge] need:charge_id[<a String of 9 characters>] (provided)
         [:charge] enactment:record_payment (intercepted)
         [:charge] trial:charge (committed)
```

`replay:charge_card[1]` is the ledger answering for the transact. No
handover is made. `record_payment` has no `unique_by:` and is handed over
again; it writes the same charge id to the same order.

This is the form that tries a stage's dockets against each other. The fault
after the effect tries the world's own guard against a repeat, and this one
tries the journey's.

### What `fail_at` refuses

**The code.** An example that arms its fault first and then walks to the
stage:

```ruby
  it "snags when the gateway times out, and charges when driven again" do
    fail_at(:charge_card, with: PaymentGateway::Timeout, once: true)
    provide charge_card: :charged, charge_id: "ch_123"

    walk(:charge, expect: be_snagged)
  end
```

A fault armed before the journey moves would fire at the first crossing of
its name. Here that is the stage meant. In a travelog that crosses
`charge_card` on the way to a later stage, it is some stage of the replay,
and the example would fail far from the line that caused it.

**The bench.**

```
  1) Checkout snags when the gateway times out, and charges when driven again
     Failure/Error: fail_at(:charge_card, with: PaymentGateway::Timeout, once: true)

     ArgumentError:
       fail_at(:charge_card) arms the scout retrace hands back; call it after retrace — armed before, it would fire on the way to the target
```

**Why.** A fault belongs to one stretch of one run: from where the example
parked to the crossing it means. The bench can know the stretch only if the
run is parked when the fault is armed.

**The rewrite.** `retrace(to: :charge)`, then `fail_at`, then `continue`, as
in every example above.

Three more are refused where they are written, each with the form to use:

```
fail_at(:charge) names a stage; add after: :body to fault its exit, or script the need or enactment the stage crosses
fail_at(:charge_id) names a need, and after_effect: is for enactments; drop after_effect: to fault the ask
Address.coerce: an instance may not be nil; omit it for the bare name
```

### A fault nothing crosses

**The code.** The example that files the charge id through a database
failure, written with `walk`:

```ruby
    it "charges once when filing the charge id raises" do
      provide charge_id: "ch_123"
      run = walk(:charge)
      fail_at(:record_payment, with: ActiveRecord::ConnectionTimeoutError, once: true)

      expect(run).to have_enacted(:charge_card).once
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end
```

`walk(:charge)` retraces to the stage and drives it. When it returns the
stage has committed, and the fault is armed on a run that never crosses
`record_payment` again. Both expectations hold. The example says the card is
charged once through a failure, and no failure happened.

**The bench.** The example fails when it ends:

```
  1) Checkout passthrough :charge_card charges once when filing the charge id raises
     Failure/Error: Journeys::Journey.with_havens(in_memory) { example.run }

     Journeys::Journey::Diagnostics::Complaint:
       fault_unfired :record_payment — fail_at(:record_payment) never fired; nothing crossed :record_payment after it was scripted
```

**Why.** An example that scripts a failure claims the journey met it. The
bench reads each example's record when it ends, and a fault still armed is a
claim with nothing behind it. `fault_unfired` is one of the bench's own
findings ([chapter 9](09-guardrails-diagnostics.md)).

**The rewrite.** The app's example parks before the stage:

<!-- snippet: examples/smallpress/spec/journeys/checkout_spec.rb @ advanced-11 -->
```ruby
    it "charges once when filing the charge id raises" do
      provide charge_id: "ch_123"
      retrace(to: :charge)
      fail_at(:record_payment, with: ActiveRecord::ConnectionTimeoutError, once: true)

      continue(expect: be_snagged)
      run = continue(expect: :confirm)
```

## Crashes

A snagged run is still in memory, and its row was written at the snag. A
crashed run is neither. The process is gone, no boundary was written, and the
run is whatever the row held before the stage began.

### By hand, and with `crash_in`

A crash can be written with a stub: an exception that nothing rescues, raised
in the middle of the stage, and then a second drive from the row.

```ruby
  it "charges once when the process dies with the charge id unfiled" do
    run = launch
    died = Class.new(Exception)
    allow(Order).to receive(:find).and_wrap_original do |find, id|
      find.call(id).tap { |found| allow(found).to receive(:record_payment).and_raise(died) }
    end

    expect { Journeys::JourneyJob.perform_now("Checkout", run.id) }.to raise_error(died)
    expect(stored_run).to be_at_charge
    RSpec::Mocks.space.proxy_for(Order).reset

    Journeys::JourneyJob.perform_now("Checkout", run.id)

    expect(stored_run).to be_succeeded
    expect(PaymentGateway::Charge.succeeded.count).to eq(1)
  end
```

It passes. The stub reaches into `Order`, has to be taken off by hand before
the second process, and can die only where a method of the app can be made to
raise. `crash_in` names the place:

<!-- snippet: examples/smallpress/spec/journeys/checkout_spec.rb @ advanced-11 -->
```ruby
        retrace(to: :charge)

        resumed = crash_in(:charge, after: point).resume
        resumed.continue

        expect(resumed).to be_at_confirm
        expect(PaymentGateway::Charge.succeeded.count).to eq(1)
```

`crash_in(stage, after:)` drives the parked stage and kills it at the point
named. It returns a crash. `crash.resume` finds the run from its row, as the
next process would, and hands back that journey.

### The points of a crash

`after:` takes three kinds of value.

| `after:` | The stage dies | What is lost |
|---|---|---|
| none | before its body starts | nothing: the body did not run |
| an effect's name | when the first handover of that name has run, and before the ledger records it | that ledger entry, and every line of memory the stage wrote |
| `:body` | when its body has returned | every ledger entry of the stage |

`Checkout` is crashed at all three, and at each of its two effects:

<!-- snippet: examples/smallpress/spec/journeys/checkout_spec.rb @ advanced-11 -->
```ruby
    CRASH_POINTS = {
      "before the stage has done anything" => nil,
      "when the gateway has taken the money" => :charge_card,
      "when the charge id is filed on the order" => :record_payment,
      "when the stage has done all its work" => :body
    }.freeze

    CRASH_POINTS.each do |moment, point|
      it "charges once when the process dies #{moment}" do
        provide charge_id: "ch_123"
        retrace(to: :charge)

        resumed = crash_in(:charge, after: point).resume
        resumed.continue

        expect(resumed).to be_at_confirm
        expect(PaymentGateway::Charge.succeeded.count).to eq(1)
      end
    end
```

The charges at the gateway when the process dies, and when the resumed run
has left the stage:

| Dies | Charges at the crash | The dead run's ledger has `charge_card` | Charges after the resumed stage |
|---|:---:|:---:|:---:|
| before the stage has done anything | 0 | no | 1 |
| when the gateway has taken the money | 1 | no | 1 |
| when the charge id is filed | 1 | yes | 1 |
| when the stage has done all its work | 1 | yes | 1 |

In the last two rows the dead run had recorded the charge. The resumed run
has not: its ledger is the row's, and the row was written before the stage.
A ledger entry is safe from a crash once a boundary has carried it to the
row, and not before. Between the two, the idempotency key is the only guard.

![Timeline of the stage charge: four crash points, before the stage, after charge_card, after record_payment and after the body; each leads back to the start of charge in the next process](../diagrams/timeline-advanced-11-crash-points.svg)

```mermaid
sequenceDiagram
    participant P1 as the first process
    participant R as the row
    participant G as PaymentGateway
    participant P2 as the next process
    Note over R: stage charge, ledger empty
    P1->>G: charge, key SP-000001
    G-->>P1: taken
    Note over P1: dies. Nothing is written
    P2->>R: find
    R-->>P2: stage charge, ledger empty
    P2->>G: charge, key SP-000001
    G-->>P2: the charge it holds
    P2->>R: stage confirm, charge_card on the ledger
```

### The run that died

The journey that was crashed is kept on the crash, and refuses to be driven:

<!-- snippet: examples/smallpress/spec/journeys/checkout_spec.rb @ advanced-11 -->
```ruby
    it "is driven no further by the process that died" do
      run = retrace(to: :charge)

      crash = crash_in(:charge, after: :charge_card)

      expect(crash.journey).to equal(run)
      expect { run.continue }.to raise_error(Journeys::Journey::TestBench::DeadJourney)
      expect(crash.resume).to be_at_charge
    end
```

**The code.** An example that goes on with the variable it has:

```ruby
      run = retrace(to: :charge)
      crash_in(:charge, after: :charge_card)
      run.continue

      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
```

`run` is the journey of the dead process. It holds what that process held in
memory, which is more than the row. Driven on, it would show what happens
when no crash took place.

**The bench.**

```
     Failure/Error: run.continue

     Journeys::Journey::TestBench::DeadJourney:
       this Checkout died in crash_in; drive the journey its crash's `resume` hands back
```

**Why.** The claim of a crash example is about the run the next process
finds. The bench cannot stop an example reading the dead journey, and
`crash.journey` is there for that. It can stop the dead journey acting:
a drive, `abandon!` and a letter posted to it all raise.

**The rewrite.** `resumed = crash_in(...).resume`, and every line after it
speaks of `resumed`. `resume` finds the run once; asked again it hands back
the same journey.

### A crash in a child

**The code.** The label is bought by `LabelPurchase`, in its stage `buy`. The
example that kills the purchase is first written where the purchase is:

```ruby
RSpec.describe LabelPurchase, type: :journey do
  # ...

  it "buys one label when the process dies with the label bought" do
    provide buy_label: :bought
    retrace(to: :buy)

    crash_in(:buy, after: :buy_label).resume.continue

    expect(ShippingCarrier::Label.count).to eq(1)
  end
```

**The bench.**

```
  1) LabelPurchase buys one label when the process dies with the label bought
     Failure/Error: crash_in(:buy, after: :buy_label).resume.continue

     ArgumentError:
       crash_in needs a durable journey; LabelPurchase has no row
```

**Why.** A crash is the loss of everything that is not in a row.
`LabelPurchase` is held in memory by the stage that excurses it
([chapter 2](02-guides.md)), so all of it is lost, and there is no run of it
to resume. The run that resumes is its parent's.

**The rewrite.** The example is `Fulfillment`'s. `after:` takes the name of
an effect that a child hands over as readily as one of the stage's own: the
first handover of that name, in the parent or in a child it excurses, is the
one that kills the process.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ advanced-11 -->
```ruby
    CRASH_POINTS = {
      "before the stage has done anything" => nil,
      "when its child has bought the label" => :buy_label,
      "when the shipment is filed on the order" => :record_shipment,
      "when the stage has done all its work" => :body
    }.freeze

    CRASH_POINTS.each do |moment, point|
      it "buys one label when the process dies #{moment}" do
        provide bought_label: purchased_label, time_shipped: shipped_at
        retrace(to: :ship)

        resumed = crash_in(:ship, after: point).resume
        resumed.continue

        expect(resumed).to be_at_send_shipping_notice
        expect(ShippingCarrier::Label.count).to eq(1)
      end
    end
```

The resumed stage excurses a new `LabelPurchase`, which starts from its first
stage with an empty ledger and buys again. The carrier answers the second
purchase with the first label, by the order's reference. The fault after the
effect is put to the child in the same way:

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ advanced-11 -->
```ruby
    it "buys one label when the carrier sells it and its answer is lost" do
      provide bought_label: purchased_label, time_shipped: shipped_at
      retrace(to: :ship)
      fail_at(:buy_label, with: Timeout::Error, once: true, after_effect: true)
```

### What `crash_in` refuses

**The code.** Two examples that cannot crash where they say.

```ruby
      walk(:charge)
      crash_in(:charge, after: :charge_card)
```

```ruby
      retrace(to: :charge)
      crash_in(:charge, after: :send_confirmation)
```

The first has run the stage before it asks for the crash. The second names
an effect of another stage. Either, if `crash_in` let the stage run and
returned, would resume a run that never died.

**The bench.**

```
     ArgumentError:
       crash_in(:charge) needs the scout parked on :charge, but the journey is at :confirm; park with retrace(to: :charge) — walk(:charge) runs the stage
```

```
     Journeys::Journey::TestBench::ExpectationFailed:
       crash_in(:charge, after: :send_confirmation) never crashed; it fires on the first handover of :send_confirmation to land through the scout's enactor, by this journey or a child it excursed
```

A stage name the class does not have is refused too, with the stages it has:
`unknown stage :chagre for Checkout; it declares [:embark, :charge,
:confirm, :hand_over, :arrive]`.

**Why.** As for a fault nothing crosses: the example claims a death, and the
bench will not let it pass without one. The second refusal is raised before
the stage's outcome is applied, so nothing is written and the journey is
dead all the same.

**The rewrite.** Park with `retrace(to:)`, and name an effect the parked
stage hands over.

A bench crash is a raise that nothing rescues. It is not a kill: an `ensure`
in a stage runs, where a killed process would run none.

## Refused writes

The third way to stop is at the write. The stage ran, its outcome was applied
in memory, and the store would not take the row. The process is alive and is
told so.

### By hand, and with `refuse_write`

By hand it is a stub on the record class, which has to tell the write it
means from the ones before it:

```ruby
  it "rests on the charge, and charges once in the job's retry" do
    run = launch
    allow_any_instance_of(Checkout::Record).to receive(:save!).and_wrap_original do |save, *args|
      save.receiver.stage == "confirm" ? raise(ActiveRecord::ConnectionFailed) : save.call(*args)
    end

    perform_enqueued_jobs
    expect(stored_run).to be_at_charge
    RSpec::Mocks.space.reset_all

    perform_enqueued_jobs
    expect(stored_run).to be_succeeded
    expect(PaymentGateway::Charge.succeeded.count).to eq(1)
  end
```

The stub knows that the haven saves with `save!` and that the row's `stage`
is already `"confirm"` when the write that commits `charge` is made. The
verb says the same with the journey's own names:

<!-- snippet: examples/smallpress/spec/journeys/checkout_spec.rb @ advanced-11 -->
```ruby
  context "when the store refuses the write that follows the charge" do
    it "rests on the charge, and charges once in the job's retry" do
      run = launch
      refuse_write(Checkout, at: :charge, into: :confirm, with: ActiveRecord::ConnectionFailed, once: true)

      perform_enqueued_jobs
      expect(stored_run).to be_at_charge
      expect(stored_run.enacted?(:charge_card, order_id: order.id)).to be(false)
      expect(Journeys::JourneyJob).to have_been_enqueued.with("Checkout", run.id)

      perform_enqueued_jobs
      expect(stored_run).to be_succeeded
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end
```

`refuse_write(subject, at:, with:)` refuses a write of a stored run. `at:` is
the stage the row stands on, and `into:` the stage the write would move it
to. With `into:` left out, every write at the stage is refused: the commit, a
snag's, a wait's. `once:` is as for `fail_at`, and `times: 3` refuses three.

The subject is a durable class, for every run of it, or one run. The verbs
work in any kind of example and need no bench. This one is of
`type: :model`, and the run it refuses is the one a job finds.

Against the app as chapter 10 left it, the example fails at its first job:

```
  1) Checkout when the store refuses the write that follows the charge rests on the charge, and charges once in the job's retry
     Failure/Error: perform_enqueued_jobs

     Journeys::Journey::StoreError:
       Checkout could not be stored: ActiveRecord::ConnectionFailed
```

The haven turned the database's error into a `StoreError` and the drive let
it out. The job does not retry it. The initializer retries every
`StandardError`, and a `StoreError` is not one: it is a `StageError`, with
the other errors that a stage's `rescue` must not swallow
([from-scratch chapter 1](../from-scratch/01-a-journey-and-its-stages.md)).
With a real queue the job is dead, the card is charged, and the checkout
rests on `charge` until a person drives it.

The app's initializer names the store's refusal beside the rest:

<!-- snippet: examples/smallpress/config/initializers/journeys.rb @ advanced-11 -->
```ruby
Journeys::JourneyJob.retry_on StandardError, attempts: 5, wait: :polynomially_longer
Journeys::JourneyJob.retry_on Journeys::Journey::StoreError, attempts: 5, wait: :polynomially_longer
```

With it the example passes. The retried job finds the row on `charge` with an
empty ledger, charges under the same key, and goes on.

```mermaid
sequenceDiagram
    participant Q as the queue
    participant J as JourneyJob
    participant C as Checkout
    participant H as the haven
    Q->>J: perform Checkout, id
    J->>C: traverse
    Note over C: charge runs: the card is charged
    C->>H: write: stage confirm
    H-->>C: StoreError
    C-->>J: StoreError
    J->>Q: retry_on: enqueue again
    Q->>J: perform Checkout, id
    J->>H: find
    H-->>J: stage charge, ledger empty
    Note over C: charge runs again, under the same key
```

What the haven makes of the store's error decides who answers it. The
ActiveRecord haven turns `ActiveRecord::StaleObjectError` into a
`StaleStoreError`: another process wrote the row first. `JourneyJob` retries
that one itself, in the gem.

<!-- snippet: examples/smallpress/spec/journeys/checkout_spec.rb @ advanced-11 -->
```ruby
    it "is retried when another process wrote the row first" do
      run = launch
      refuse_write(run, at: :charge, with: ActiveRecord::StaleObjectError, once: true)

      2.times { perform_enqueued_jobs }

      expect(stored_run).to be_succeeded
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end
```

### The write that ends a run

`refuse_write` never refuses an ending. A run ends by one of three writes:
arrival, a declared failure, `abandon!`. `refuse_ending(subject, with:)`
refuses those, at any stage or at the one `at:` names.

Arrival is the ending of `arrive`, the last stage of every itinerary. For a
fulfillment it follows the shipping notice:

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ advanced-11 -->
```ruby
    it "tells the customer once when the write that ends the run is refused" do
      refusal = refuse_ending(Fulfillment, with: ActiveRecord::ConnectionFailed, once: true)

      perform_enqueued_jobs(at: Time.current)
      expect(refusal.refusals.sole).to have_attributes(write: :ending, stage: :arrive)
      expect(row).to have_attributes(stage: "arrive", ended_at: nil)

      perform_enqueued_jobs
      expect(stored_run).to be_succeeded
      expect(shipping_notices).to eq(1)
    end
```

Each verb answers the script it armed. `refusals` lists what the script
refused: the run's id, the kind of write, the stage, and the class of the
error raised.

The notice is sent once because its stage committed before the ending was
tried. The row stood on `arrive` with `send_shipping_notice` on its ledger,
and the retried job had only the ending left to write.

The write that follows the shipment is a boundary, and loses more:

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ advanced-11 -->
```ruby
    it "buys one label when the write that follows the shipment is refused" do
      refuse_write(Fulfillment, at: :ship, into: :send_shipping_notice, with: ActiveRecord::ConnectionFailed, once: true)

      perform_enqueued_jobs(at: Time.current)
      expect(stored_run).to be_at_ship
      expect(order.reload.tracking_number).to be_present

      perform_enqueued_jobs
      expect(stored_run).to be_succeeded
      expect(ShippingCarrier::Label.count).to eq(1)
    end
```

The order has its tracking number and the run does not know it shipped. The
retry ships it again under the same reference.

### An ending that loses a relay

**The code.** A checkout's ending follows `hand_over`, the stage that
relays to the fulfillment ([chapter 6](06-succession.md)). The example
written for it expects what the fulfillment's example found: the retry
finishes the work.

```ruby
  context "when the store refuses the write that ends the checkout" do
    it "hands the order over in the job's retry" do
      launch
      refuse_ending(Checkout, with: ActiveRecord::ConnectionFailed, once: true)

      perform_enqueued_jobs
      expect(Checkout::Record.sole).to have_attributes(stage: "arrive", ended_at: nil)

      perform_enqueued_jobs
      expect(stored_run).to be_succeeded
      expect(Fulfillment.for_order(order)).to be_at_print
    end
  end
```

**What happens.**

```
  1) Checkout when the store refuses the write that ends the checkout hands the order over in the job's retry
     Failure/Error: expect(Fulfillment.for_order(order)).to be_at_print
       expected nil to respond to `at_print?`
```

The retried job finished the checkout. There is no fulfillment and no job
for one. The order is paid, and nothing will print it.

**Why.** `relay` nominates a successor in the memory of the run that
called it. `hand_over` committed, and the row was written with the cursor
on `arrive`. The row does not hold the nomination. The retry loaded a
checkout on `arrive` with no successor, and `arrive` does not relay. A
process that dies between the commit of `hand_over` and the first write of
the fulfillment leaves the same row: on the bench,
`crash_in(:arrive).resume` hands back a checkout that finishes with a
`journey_successor` of `nil`.

No guardrail fires, and the gem does not close this hole. A relay between
two durable journeys is safe from a crash or a refused write up to the
commit of the relaying stage, and not from there to the successor's first
write.

**What an app can do.** The app does not have this example, since it
cannot be made to pass. Chapter 6 gives two answers: start the successor
from an enactment, which stores its row before the stage commits, or run a
periodic check for orders whose checkout handed over and that have no
fulfillment.

### The first write

A run's first write comes before it has an id, when it is launched.
`refuse_lodging(klass, with:)` refuses it. It takes a class and not a run.

`PlaceOrder` saves the order and launches its checkout. As chapter 10 left
it:

```ruby
  def call
    order = build_order
    return order unless order.save

    @start.call(Checkout.new(order_id: order.id))
    order
  end
```

<!-- snippet: examples/smallpress/spec/services/place_order_spec.rb @ advanced-11 -->
```ruby
  it "keeps no order whose checkout the store will not take" do
    refuse_lodging(Checkout, with: ActiveRecord::ConnectionFailed)

    order = place_order

    expect(order).not_to be_persisted
    expect(order.errors.full_messages).to eq([ "We could not take your order. Please try again." ])
    expect(Order.count).to eq(0)
    expect(Journeys::JourneyJob).not_to have_been_enqueued
  end
```

```
  1) PlaceOrder keeps no order whose checkout the store will not take
     Failure/Error: @start.call(Checkout.new(order_id: order.id))

     Journeys::Journey::StoreError:
       Checkout could not be stored: ActiveRecord::ConnectionFailed
     # ./app/services/place_order.rb:13:in 'PlaceOrder#call'
```

The customer is shown an error page, and the table has an order with no run.
Nothing will charge it, print it or cancel it, and its status page fails,
since the page asks the order's run where it stands.

The service answers the refusal:

<!-- snippet: examples/smallpress/app/services/place_order.rb @ advanced-11 -->
```ruby
  def call
    order = build_order
    start_checkout_of(order) if order.save
    order
  end
```

<!-- snippet: examples/smallpress/app/services/place_order.rb @ advanced-11 -->
```ruby
  def start_checkout_of(order)
    @start.call(Checkout.new(order_id: order.id))
  rescue Journeys::Journey::StoreError
    order.destroy!
    order.errors.add(:base, "We could not take your order. Please try again.")
  end
```

A refused lodging has written nothing and enqueued nothing, so the order is
all there is to take back. The form is shown again with the message.

### A refusal that never fires

**The code.** The example of the refused commit, with its two stages the
wrong way round:

```ruby
      refuse_write(Checkout, at: :confirm, into: :charge, with: ActiveRecord::ConnectionFailed, once: true)

      perform_enqueued_jobs

      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
```

No write of a checkout moves it from `confirm` to `charge`. The job runs
clean, the card is charged once, and the example passes having refused
nothing.

**The bench.**

```
     Journeys::Journey::Diagnostics::Complaint:
       refusal_unfired refuse_write(Checkout, at: :confirm, into: :charge, once: true) never fired; no matching write reached it, and a run written under a registry built from nothing is beyond its reach
```

A script told `times: 2` that refused one write is reported in the same way:
`refused 1 of 2 writes`.

**Why.** As for `fault_unfired`. The verbs are checked when they are called
for what can be checked then, and a stage the class does not have is refused
on the spot. Whether a write will come that matches is known only when the
example ends.

**The rewrite.** `at: :charge, into: :confirm`: where the row stands, then
where the write takes it.

The message's last clause is about havens. The verbs reach a run through the
registry of havens that each example is given. A registry built from nothing
inside an example, `Journeys::Journey::HavenRegistry.new(...)`, is outside
it. The app's bench support builds from the standing one,
`Journeys::Journey.havens.with(...)`, and is reached.

## Which verb

| The story | The verb |
|---|---|
| a read cannot be had | `fail_at(:need, with:)` |
| one read of several cannot be had | `fail_at(:need, instance, with:)` |
| an effect is refused before it happens | `fail_at(:effect, with:)` |
| an effect happens and its answer is lost | `fail_at(:effect, with:, after_effect: true)` |
| a stage is entered again with its work done | `fail_at(:stage, with:, after: :body)` |
| the process dies before, during or after a stage's work | `crash_in(:stage)`, `crash_in(:stage, after: :effect)`, `crash_in(:stage, after: :body)` |
| the store refuses a stage's write | `refuse_write(subject, at:, into:, with:)` |
| the store refuses the write that ends a run | `refuse_ending(subject, with:)` |
| the store refuses a new run | `refuse_lodging(klass, with:)` |

| | `once: true` | `times: n` | Never fired |
|---|:---:|:---:|---|
| `fail_at` | yes | | `fault_unfired` |
| `crash_in` | | | `ExpectationFailed`, raised by the call |
| `refuse_write`, `refuse_ending`, `refuse_lodging` | yes | yes | `refusal_unfired` |

## State of the app

- `Checkout`'s spec crashes `charge` at four points, loses the gateway's
  answer after the charge, and enters the stage again with its work done.
  Each counts one charge.
- `Fulfillment`'s spec crashes `ship` at four points, one of them in its
  child, and loses the carrier's answer. Each counts one label. Two examples
  fault one title of two.
- `config/initializers/journeys.rb` retries a `StoreError`. A refused commit
  after the charge, a refused commit after the shipment and a refused ending
  are each retried by the job, with one charge, one label and one notice.
- `PlaceOrder` destroys an order whose checkout the store will not take, and
  the form is shown again.
- One case is not covered: a checkout that is stopped between the commit of
  `hand_over` and the fulfillment's first write leaves a paid order with no
  fulfillment.
- No journey changed.
- Specs: 281 examples.
