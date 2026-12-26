# 9. Guardrails: diagnostics at run time

A cop reads source. A diagnostic listens to a run. It is a listener of
chapter 7 with an opinion: it hears the events of a journey, and when they
show a mistake it says so, or raises. The gem ships eight. A posture is a
named set of them with a way of speaking, and a host wears one.

Smallpress wears none as chapter 8 left it. This chapter starts there, with a
mistake that nothing reports, and then puts a posture on.

## A run that never ends

**The code.** `Fulfillment` detaches one `PrintRun` for each title and a
`PrintTally`, and rejoins them. A person writing the stage for the first time
writes it this way:

```ruby
  snapshot :print_outages

  # ...

  stage def print
    @print_runs = order.line_item_ids.map { |line_item_id| detach(PrintRun, line_item_id:, vendor: FIRST_VENDOR) }

    @print_tally = detach(PrintTally, order_id:, titles: @print_runs.size)
```

A script plays the worker. Each wake builds the fulfillment from its row, as
a job does, and drives it until it waits. The vendor prints in one second,
and the journey asks every 0.3 seconds.

```ruby
Rails.configuration.x.print_vendor.turnaround = 1.second
Rails.configuration.x.print_run.poll_interval = 0.3.seconds

order = PlaceOrder.new(customer: Customer.first!, card_token: "tok_visa", quantities: { Zine.first!.id => 1 },
  start: ->(checkout) { checkout.traverse(wait: false) }).call

8.times do |wake|
  run = Fulfillment.for_order(order)
  run.traverse(wait: false)
  puts "wake #{wake + 1}: #{run.over? ? "over" : "waiting at #{run.journey_cursor}"}"
  break if run.over?
  sleep 0.4
end
puts "tracking number: #{order.reload.tracking_number.inspect}"
```

```
$ bin/rails runner wake.rb
wake 1: waiting at print
wake 2: waiting at print
wake 3: waiting at print
wake 4: waiting at print
wake 5: waiting at print
wake 6: waiting at print
wake 7: waiting at print
wake 8: waiting at print
tracking number: nil
```

The vendor finished the job after the third wake. The order does not ship,
and nothing is raised and nothing is logged.

```mermaid
sequenceDiagram
    participant W as a worker
    participant F as Fulfillment
    participant A as the first PrintRun
    participant B as the second PrintRun
    W->>F: wake 1, built from its row
    F->>A: detach
    A-->>F: waiting at await_print
    F-->>W: waiting at print, row written
    Note over A: no member holds it, and it ends with the process
    W->>F: wake 2, built from its row
    F->>B: detach
    B-->>F: waiting at await_print
    F-->>W: waiting at print, row written
```

**The diagnostic.** An outfit can wear a posture. `with(diagnostics:)`
derives an outfit that has the posture's listeners, and `outfitted` drives
what is in its block under that outfit
([chapter 4](04-outfits-and-concurrency.md)). One more wake of the stuck run,
watched:

```ruby
run = Fulfillment.for_order(Order.last)
watched = Journeys::Journey.default_outfit.with(diagnostics: :development)
Journeys::Journey.outfitted(watched) { run.traverse(wait: false) }
```

```
Fulfillment waits at :print with a detached PrintRun that no snapshot member holds, so a reload of this run detaches a fresh PrintRun, which starts from its first stage. Declare `snapshot children: [PrintRun]` and detach once: `@children ||= [detach(PrintRun, ...)]`
Fulfillment waits at :print with a detached PrintTally that no snapshot member holds, so a reload of this run detaches a fresh PrintTally, which starts from its first stage. Declare `snapshot children: [PrintTally]` and detach once: `@children ||= [detach(PrintTally, ...)]`
Fulfillment left :print holding @print_runs, which is no field and no snapshot member, so a reload of this run loses it. Declare `snapshot :print_runs`, or `snapshot print_runs: { persist: false }` for a value a stage can build again
Fulfillment left :print holding @print_tally, which is no field and no snapshot member, so a reload of this run loses it. Declare `snapshot :print_tally`, or `snapshot print_tally: { persist: false }` for a value a stage can build again
```

Two diagnostics speak. The first two lines are `unheld_waiting_child`. It
speaks when a durable journey waits and a child it is waiting behind is in no
snapshot member. The last two are `unheld_state`, which looks at the run's
instance variables and not at its children. It has a section of its own
below.

**Why.** The gem promises that a run saved in one process goes on in another.
It keeps the promise for what the snapshot holds, and a snapshot holds the
declared members and nothing else. A child in a plain instance variable is
not in the row, so the next process cannot be given it.

**The rewrite.** This is the stage the app has: two members, each filled
once.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ advanced-08 -->
```ruby
  snapshot :print_outages, print_runs: [ PrintRun ], print_tally: PrintTally
```

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ advanced-08 -->
```ruby
    @print_runs ||= order.line_item_ids.map { |line_item_id| detach(PrintRun, line_item_id:, vendor: FIRST_VENDOR) }

    @print_tally ||= detach(PrintTally, order_id:, titles: @print_runs.size)
```

```
$ bin/rails runner wake.rb
wake 1: waiting at print
wake 2: waiting at print
wake 3: waiting at print
wake 4: over
tracking number: "1Z9D905FD32D852A24"
```

The watched wake says nothing.

The diagnostic checks that a member holds the child. It does not check that
the stage keeps the child the member holds: with both members declared and
`@print_runs =` in place of `@print_runs ||=`, the run is stuck in the same
way and both diagnostics are quiet.

An excursion is checked too, when it ends with its child waiting
([from-scratch chapter 8](../from-scratch/08-excursions.md)).

## A posture at boot

A posture worn for one wake found the mistake after the order was stuck. The
app wears one from boot.

<!-- snippet: examples/smallpress/config/initializers/journeys.rb @ advanced-09 -->
```ruby
Journeys::Journey.default_diagnostics = Rails.env.production? ? :guarded : :development
```

`default_diagnostics=` names the posture of the process's default outfit.
Every run that is given no other outfit wears it.

There are four postures.

- `production` wears no diagnostic. It is what a process has when it names
  none.
- `guarded` wears five, and counts what they find: it reports the first
  finding of a kind, the tenth, the hundredth.
- `development` wears five, and reports every finding.
- `strict` wears every diagnostic, and raises.

A finding that is not raised goes to `Diagnostics.report`, a callable that
takes it. The default writes the finding to standard error. Smallpress sends
it to the log.

<!-- snippet: examples/smallpress/config/initializers/journeys.rb @ advanced-09 -->
```ruby
Rails.application.config.after_initialize do
  Journeys::Journey::Diagnostics.report = ->(finding) { Rails.logger.warn(finding.to_s) }
```

A spec drives a journey that asks one need twice, which is the mistake of a
later section, and reads the log.

<!-- snippet: examples/smallpress/spec/initializers/journeys_spec.rb @ advanced-09 -->
```ruby
  let(:asks_twice) do
    Class.new do
      include Journeys::Journey

      def self.name = "AsksTwice"

      stage def ask = 2.times { need(:answer) { 42 } }
    end
  end
```

<!-- snippet: examples/smallpress/spec/initializers/journeys_spec.rb @ advanced-09 -->
```ruby
  it "writes a finding to the log, and the run goes on" do
    allow(Rails.logger).to receive(:warn)

    run = asks_twice.new.traverse

    expect(run).to be_succeeded
    expect(Rails.logger).to have_received(:warn).with(/AsksTwice asked :answer twice in one attempt at :ask/)
  end
```

With the posture on at boot, the stuck order of the first section is in the
log from its first wake:

```
$ bin/rails runner wake.rb
...
$ grep -c "no snapshot member" log/development.log
36
```

Nine drives of the stage, four findings each. The app as chapter 8 left it,
run the same way, logs none, and neither does its spec suite.

```mermaid
flowchart TD
    B["default_diagnostics = at boot"] --> D[the default outfit]
    D --> R1[every run given no other outfit]
    D -- "with(diagnostics: ...)" --> O[a derived outfit]
    O --> R2[the runs driven inside outfitted]
    S["the bench wears :strict"] --> R3["each example of type: :journey"]
    X["posture: on an example"] --> S
```

## The diagnostics of the development posture

`development` wears `unheld_waiting_child` and four more. Each of the four
is shown in a journey of the app, in the development environment and then in
the specs.

### effect_wrote_state

**The code.** `LabelPurchase` buys a label and holds it for its parent. The
transact that buys it has the label in hand, and can keep it:

```ruby
  stage def buy
    order = self.order
    buy_label(order_id: @order_id, to: order.customer.shipping_address, weight_grams: order.weight_grams, idempotency_key: order.reference)
    error!(:label_not_found) unless @label
  end

  # ...

  docket unique_by: :order_id, to: Symbol
  transact def buy_label!(order_id:, to:, weight_grams:, idempotency_key:)
    keep(carrier.buy_label(to:, weight_grams:, idempotency_key:))
  end

  def keep(label)
    @label = label
    :bought
  end
```

The cop `Journey/EnactmentAction` of chapter 8 reports `@label =` in an
action's body. It reads the body and not the methods the body calls, so here
it reports nothing.

An order placed in development ships. The specs do not pass:

```
11 examples, 10 failures

  1) LabelPurchase buys a label addressed to the customer, under the order's reference
     Failure/Error: run = walk(:buy, expect: :arrive)
     Journeys::Journey::TestBench::ExpectationFailed:
       continue(expect: :arrive) was not met; snagged at :buy
```

The example provides `buy_label: :bought`. The provided answer stands in for
the action, the action does not run, and `@label` is never set. The ledger
does the same in production: when a stage is attempted again after its
transact is recorded, the ledger answers `:bought` and the action is skipped.
The label is bought and the journey says `label_not_found`.

**The diagnostic.** In development, where the action ran:

```
effect_wrote_state: LabelPurchase's buy_label wrote label — a result the journey reads is a need, or a transact if repeating the effect would be harmful
```

In the specs, in the one example that lets the action through:

```
  1) LabelPurchase passthrough :buy_label buys one label from the carrier
     Failure/Error: buy_label(order_id: @order_id, to: order.customer.shipping_address, weight_grams: order.weight_grams, idempotency_key: order.reference)

     Journeys::Journey::Diagnostics::Complaint:
       effect_wrote_state: LabelPurchase's buy_label wrote label — a result the journey reads is a need, or a transact if repeating the effect would be harmful
```

**Why.** The gem promises that an action recorded in the ledger is not done
twice. It keeps the promise by skipping the action, so it can make no promise
about anything the action does besides the handover. State the action wrote
is state that a second attempt does not have. The diagnostic pictures the
journey before and after each action that runs, which is why `guarded` leaves
it off.

**The rewrite.** The app's stage. The transact returns a symbol, and the
label is a need the stage asks after it.

<!-- snippet: examples/smallpress/app/journeys/label_purchase.rb @ advanced-08 -->
```ruby
    @label = need(:bought_label, order.reference) or error!(:label_not_found)
  end

  need(:order) { orders.find(@order_id) }
  need(:bought_label) { |idempotency_key| carrier.find_label(idempotency_key) }
```

Eleven examples pass, and the log of an order placed in development has no
finding.

### need_reasked

**The code.** The same stage, with the question put twice: once to see that
there is a label, and once to keep it.

```ruby
    error!(:label_not_found) unless need(:bought_label, order.reference)
    @label = need(:bought_label, order.reference)
```

With a line printed from `ShippingCarrier.find_label`, an order in
development shows three calls where the app makes two. One of the two is the
carrier's own, inside `buy_label`.

```
ShippingCarrier.find_label("SP-000024")
ShippingCarrier.find_label("SP-000024")
ShippingCarrier.find_label("SP-000024")
```

The second question is a second request to the carrier, and its answer need
not be the first one's.

**The diagnostic.** In the log:

```
LabelPurchase asked bought_label[<a String of 9 characters>] twice in one attempt at :buy — name each ask need(:bought_label, id), assign the first answer to a local, or declare it fresh: true for a read that must be live every time
```

In the specs, nine of the eleven examples fail with it:

```
  1) LabelPurchase buys a label addressed to the customer, under the order's reference
     Failure/Error: @label = need(:bought_label, order.reference)

     Journeys::Journey::Diagnostics::Complaint:
       LabelPurchase asked bought_label[<a String of 9 characters>] twice in one attempt at :buy — name each ask need(:bought_label, id), assign the first answer to a local, or declare it fresh: true for a read that must be live every time
```

The finding names the need and not what it was asked for. A string is given
by its length, since it may be a customer's.

**Why.** The gem promises that an example provides one answer to one
question, and that the answer is what the stage worked from. Two asks of one
address in one attempt are two reads of the world that the stage treats as
one fact. The diagnostic speaks after the second read has run. It names the
mistake and does not undo the call.

**The rewrite.** Ask once and hold the answer, as the app does:

<!-- snippet: examples/smallpress/app/journeys/label_purchase.rb @ advanced-08 -->
```ruby
    @label = need(:bought_label, order.reference) or error!(:label_not_found)
```

A stage that asks about two things gives each ask its own instance,
`need(:bought_label, key)`, and a read that has to be live each time is
declared `fresh: true`. Neither is reported.

### no_shadowed_needs

**The code.** `PrintRun` declares how long it waits between two questions.
A stage can give a need a default where it asks, and this one does:

```ruby
  stage def await_print
    wait for: need(:poll_interval) { 1.minute }
```

```ruby
  need(:poll_interval) { settings.poll_interval }
```

The script of the first section sets the interval to 0.3 seconds. The stage
waits a minute:

```
$ bin/rails runner wake.rb
wake 1: waiting at print
...
wake 8: waiting at print
tracking number: nil
```

The setting is read by nothing. A person who changes it sees no change, and
the class's declaration says the setting is used.

**The diagnostic.** In the log, at each attempt of the stage:

```
PrintRun resolved :poll_interval from a block in its stage body, shadowing the declaration its own class carries — one name, one default
```

In the specs, where the group provides `poll_interval` and the block in the
stage is never run:

```
21 examples, 16 failures

  1) PrintRun waits 30 seconds before it asks the vendor
     Failure/Error: wait for: need(:poll_interval) { 1.minute }

     Journeys::Journey::Diagnostics::Complaint:
       PrintRun resolved :poll_interval from a block in its stage body, shadowing the declaration its own class carries — one name, one default
```

**Why.** The gem promises that a need has one default, and that the
declaration is where to read it. With a block at the ask and a block at the
declaration, the one at the ask wins and nothing ever runs both, so the two
drift apart without a failure.

**The rewrite.** The app's line, which asks through the reader the
declaration made:

<!-- snippet: examples/smallpress/app/journeys/print_run.rb @ advanced-08 -->
```ruby
    wait for: poll_interval
```

### unheld_state

**The code.** `PrintRun#submit` keeps the vendor's job id for the stage that
asks after the job. The stage assigns the variable, and the `snapshot` line
does not name it:

```ruby
  snapshot :line_item_id, :vendor, requested_at: Time
```

```ruby
  stage def submit
    # ...
    @job_id = need(:print_job_id, item.reference) or error!(:print_job_not_found)
```

A spec drives a run in one process, and the variable is still set when
`await_print` reads it. With the bench told to warn and not to raise
(`posture: :development`, in a later section), the 21 examples of `PrintRun`
pass. The script of the first section builds the run from its row at each
wake:

```
$ bin/rails runner wake.rb
wake 1: waiting at print
lib/journeys/errors.rb:393:in 'Journeys::Journey::UnaddressableNeed.translate': Need.coerce: an instance may not be nil; omit it for the bare name (Journeys::Journey::UnaddressableNeed)
```

The print run of the second wake was restored from the column
`fulfillments.print_runs`, which holds the members and nothing else. Its
`@job_id` was `nil`, and `await_print` asked for the status of no job. The
gem refuses a need asked at `nil`, with a `StageError`. A job that meets a
`StageError` is not retried ([chapter 11](11-faults-and-crashes-in-specs.md)),
and the order rests at `print` with its job at the vendor.

**The diagnostic.** In the log, from the drive that submitted the job:

```
PrintRun left :submit holding @job_id, which is no field and no snapshot member, so a reload of this run loses it. Declare `snapshot :job_id`, or `snapshot job_id: { persist: false }` for a value a stage can build again
```

In the specs, under the bench's own posture:

```
21 examples, 19 failures

  1) PrintRun fails when printing takes more than two hours
     Failure/Error: traverse to: :await_print

     Journeys::Journey::Diagnostics::Complaint:
       PrintRun left :submit holding @job_id, which is no field and no snapshot member, so a reload of this run loses it. Declare `snapshot :job_id`, or `snapshot job_id: { persist: false }` for a value a stage can build again
```

The whole suite has 73 failures in seven files. Fifty-one are this
complaint. The rest are examples that take an order through its row and
meet the `nil`.

**Why.** The gem promises that a run saved in one process goes on in
another, and it keeps the promise for fields and snapshot members. An
instance variable outside them is there for the rest of the drive and gone
after a reload, so the stage that reads it works in a spec and fails on a
job queue. The diagnostic looks at a run each time a stage commits or waits.
It judges a durable journey, and any journey that declares a snapshot
member, since a class that declares one is made to be held. A run is told
once about each variable. A stage that snags is not judged.

It accepts five things: a field; a snapshot member; a member declared
`persist: false`; the variable of a need declared on the class in the `@`
form, `need(:@rate) { }`, which the need fills again when it is asked; and a
variable that holds `nil`. Everything else is reported. A stage that keeps a
need's answer under the need's own name, as `@job_id = need(:job_id, key)`
would, holds state like any other.

**The rewrite.** The app's declaration.

<!-- snippet: examples/smallpress/app/journeys/print_run.rb @ advanced-08 -->
```ruby
  snapshot :line_item_id, :vendor, :job_id, requested_at: Time
```

#### A value that cannot be stored

**The code.** `PrintRun` has a second variable of this kind, and the app had
it from [chapter 5](05-mail.md): the handle its report is posted to.

```ruby
  def initialize(line_item_id:, vendor:, report_to: nil)
    @line_item_id = line_item_id
    @vendor = vendor
    @report_to = report_to
  end
```

A handle stands for an object in one process and cannot be written to a row.
`Fulfillment` knows it, and hands each print run the tally's handle again on
every pass of `print`. With no declaration for `@report_to`, an order placed
in development ships.

**The diagnostic.** The specs:

```
259 examples, 57 failures

  1) PrintRun submits one title to the print vendor, under the line item's reference
     Failure/Error: traverse to: :submit

     Journeys::Journey::Diagnostics::Complaint:
       PrintRun left :embark holding @report_to, which is no field and no snapshot member, so a reload of this run loses it. Declare `snapshot :report_to`, or `snapshot report_to: { persist: false }` for a value a stage can build again
```

Twenty are in `print_run_spec.rb` and 37 in `fulfillment_spec.rb`.

**Why.** The diagnostic cannot tell a variable the journey will miss after a
reload from one it is ready to do without. Both are a value that the row
does not hold. The class has to say which this is.

**The rewrite.** The second declaration the message offers, which is the
app's line.

<!-- snippet: examples/smallpress/app/journeys/print_run.rb @ advanced-08 -->
```ruby
  snapshot report_to: { persist: false }
```

A member declared `persist: false` is not written. A restored run has `nil`
in it, and the class has said that it can get the value again: here, from
its parent. `report` still guards the case where it was not handed one, with
`error!(:nowhere_to_report)`.

## The three that development does not wear

### undeclared_edges

Every journey of Smallpress is chartered, and a chartered class raises for an
enactment it does not declare (chapter 10). This diagnostic is the same check
for a class with no charter, so the example is a journey outside the app, and
the smallest that shows it.

**The code.**

```ruby
class Reminder
  include Journeys::Journey

  def initialize(order_id:) = @order_id = order_id

  stage def remind
    enact(:send_reminder, order_id: @order_id) { |order_id:| puts "reminder for order #{order_id}" }
    note_reminder(order_id: @order_id)
  end

  docket unique_by: :order_id
  enact def note_reminder!(order_id:) = puts("noted for order #{order_id}")
end
```

The class declares one enactment and hands over two. Its declarations are
where a reader and the sweep look for the effects of the journey,
and one effect is not there. `development` does not wear this diagnostic, and
a run under it says nothing:

```
$ ruby reminder.rb development
reminder for order 1
noted for order 1
```

**The diagnostic.** `guarded` and `strict` wear it.

```
$ ruby reminder.rb guarded
Reminder handed over :send_reminder, which its class never declares — a manifest is worth having only when it is complete; declare it with `enact def send_reminder!` or `transact def send_reminder!`
reminder for order 1
noted for order 1
```

**Why.** A class that declares no enactment has made no claim, and is left
alone. A class that declares some claims a list, and the gem cannot tell a
reader that the list is whole unless every handover is checked against it.

**The rewrite.** `enact def send_reminder!(order_id:)`, and a stage that
calls `send_reminder(order_id: @order_id)`. Run again under `guarded`, the
two lines of the journey are printed and nothing else.

### Warn, tally, raise

The same file shows the three ways a posture speaks. `development` warns:
every finding is reported. `guarded` tallies. Twelve orders under it:

```
$ ruby reminder.rb guarded 12
Reminder handed over :send_reminder, which its class never declares — a manifest is worth having only when it is complete; declare it with `enact def send_reminder!` or `transact def send_reminder!`
Reminder handed over :send_reminder, which its class never declares — a manifest is worth having only when it is complete; declare it with `enact def send_reminder!` or `transact def send_reminder!` (8 more since last report)
undeclared_edges: Reminder at remind (undeclared) repeated 2 more time(s) before the process exited
```

The first finding is reported, then the tenth with a count of those between,
and the rest when the process ends. Findings are counted by the diagnostic,
the journey class, the stage, and the declared need or effect, so the number
of lines a process can write is set by its code and not by its traffic. That
is why `guarded` is the posture for production: a mistake on a path that
every order takes costs the log a handful of lines.

`strict` raises.

```
$ ruby reminder.rb strict
lib/journeys/diagnostics.rb:116:in 'Journeys::Journey::Diagnostics.complain': Reminder handed over :send_reminder, which its class never declares — a manifest is worth having only when it is complete; declare it with `enact def send_reminder!` or `transact def send_reminder!` (Journeys::Journey::Diagnostics::Complaint)
```

A `Complaint` is a `StageError`: one of the errors that mean the machinery
was misused, and not that the business went wrong.

```mermaid
flowchart LR
    L[a diagnostic hears an event] --> F[a Finding]
    F --> M{the mode of the posture}
    M -- raise --> C[a Complaint, raised in the stage]
    M -- warn --> R[Diagnostics.report]
    M -- tally --> T[the count for this kind of finding]
    T -- "the 1st, the 10th, the 100th" --> R
    R --> O[standard error, or where the app sends it]
```

### step_cap

**The code.** `PrintRun` asks the vendor, and goes round to ask again. The
wait at the head of the stage is what spaces the questions. Without it:

```ruby
  stage def await_print
    case need(:print_status, @job_id)
    when :done then nil
    when :rejected then fail!(:print_rejected)
    else check_again
    end
  end
```

The script of the first section, with a count of the calls to the vendor:

```
wake 1: over
tracking number: "1Z1CE9DAE87EAD08A0"
PrintVendor.status: 1341 calls
```

The order shipped. The journey asked the vendor 1,341 times in the second the
job took, and a job that takes a day is asked for a day.

**The diagnostic.** An example that provides a vendor still printing and
drives the journey on:

```ruby
  it "parks between one question and the next" do
    provide submit_print_job: :submitted, print_job_id: job_id, time_print_requested: requested_at
    provide(:print_status, job_id) { :printing }
    provide(:time_print_checked) { requested_at + 30 }
    walk(:submit, expect: :await_print)

    run = traverse

    expect(run).to be_waiting
  end
```

```
  1) PrintRun parks between one question and the next
     Failure/Error: run = traverse

     Journeys::Journey::StepCapExceeded:
       PrintRun exceeded 100 stage attempts; last stages: await_print → await_print → await_print → await_print → await_print → await_print → await_print → await_print → await_print → await_print → await_print → await_print
```

Without the cap the example does not fail. It does not end.

**Why.** The gem cannot tell a loop that will end from one that will not. It
can count. The diagnostic counts the stage attempts of a whole tree of
journeys and raises past the cap, with the last stages in the message. Only
`strict` wears it. A journey that takes mail for a month attempts its stage
many times and is right to, and on a process's default outfit the count would
be of every run in the process.

**The rewrite.** The app's stage, which waits first:

<!-- snippet: examples/smallpress/app/journeys/print_run.rb @ advanced-08 -->
```ruby
  stage def await_print
    wait for: poll_interval
```

The cap is 100. An example changes it for itself with `step_cap`:

```ruby
    walk(:submit, expect: :await_print)
    step_cap 5
```

```
     Journeys::Journey::StepCapExceeded:
       PrintRun exceeded 5 stage attempts; last stages: embark → submit → await_print → await_print → await_print
```

### snapshot_round_trip

`journeys/rspec` registers this one, so it exists where the specs run and
`strict` picks it up there. Smallpress writes no capture of its own, so the
example adds one. It is the smallest that fires.

**The code.** A snapshot member can say how it is written and how it is read
back. `PrintRun` holds the time it asked for the printing, and here writes it
as text, with a time to fall back on when there is none:

```ruby
  snapshot :line_item_id, :vendor, :job_id,
    requested_at: { capture: ->(time) { time&.iso8601 }, restore: ->(text) { Time.zone.parse(text.to_s) || Time.current } }
```

A run saved before `submit` has no `requested_at`. Read back, it has one: the
moment it was read. The run that goes on is not the run that was saved, and
each process that loads it gives it another time.

**The diagnostic.** Every example of `PrintRun` fails at its first stage:

```
21 examples, 21 failures

  1) PrintRun retraces :default to its end
     Failure/Error: traverse to: :submit

     Journeys::Journey::Diagnostics::Complaint:
       PrintRun does not round-trip through its own snapshot at :submit — capture, restore, and re-capture should agree. The usual cause is a member's capture:/restore: pair that are not true inverses of each other:
       captured: {cursor: :submit, log: ["embark"], error: nil, failed: false, members: {line_item_id: 1, vendor: "staple-and-fold", job_id: nil, requested_at: nil}, version: 1, enacted: {}, wait: nil}
       restored: {cursor: :submit, log: ["embark"], error: nil, failed: false, members: {line_item_id: 1, vendor: "staple-and-fold", job_id: nil, requested_at: "2026-12-25T22:46:15Z"}, version: 1, enacted: {}, wait: nil}
```

**Why.** The gem promises that a run loaded from its snapshot is the run
that was saved. It writes and reads a member with the two blocks the class
gave, and it cannot know that one undoes the other. So at each place a run
rests, the diagnostic takes the snapshot, builds a journey from it, takes
that journey's snapshot, and compares the two.

**The rewrite.** The app's declaration, which names the member's class and
leaves both directions to the gem:

<!-- snippet: examples/smallpress/app/journeys/print_run.rb @ advanced-08 -->
```ruby
  snapshot :line_item_id, :vendor, :job_id, requested_at: Time
```

The check compares two snapshots. A pair that loses the same thing every
time passes it: with `capture: ->(time) { time&.to_date&.iso8601 }` and a
`restore` that parses the date, the time of day is gone after one load, the
two snapshots agree, and the 21 examples pass.

## What the bench wears

A group of `type: :journey` wears `strict`. That is why each mistake above
was a failed example before it was a line in a log: every diagnostic is on,
and each raises.

An example about what a posture reports names another in its metadata. The
twice-asked label, under `development`:

```ruby
  it "holds the label it bought when it has finished", posture: :development do
```

The example passes, and the finding is one line in `log/test.log`.

The bench has findings of its own, which it reads from an example's record
when the example ends. They are not on the registry, and no posture of an
app wears them. The example of `step_cap`, run against the app's stage,
meets one:

```
  1) PrintRun parks between one question and the next
     Journeys::Journey::Diagnostics::Complaint:
       provision_unread print_status[<a String of 6 characters>] — nothing ever read it
```

The stage waits before it asks, so the provided status was never read, and
an example that provides what nothing reads is stating an input the run does
not have. Five of the bench's seven raise in this way: `stand_in_asked`,
`provision_unread`, `transact_replayed`, `accompany_unread` and
`fault_unfired`. Two warn: `archetype_answered` and `untagged_passthrough`.

## The postures and what they wear

| Diagnostic | Speaks when | `production` | `guarded` | `development` | `strict` |
|------------|-------------|:---:|:---:|:---:|:---:|
| `step_cap` | a tree of journeys passes 100 stage attempts | | | | raises |
| `no_shadowed_needs` | a stage asks a declared need with a block of its own | | tallies | warns | raises |
| `undeclared_edges` | a class that declares enactments hands over another | | tallies | | raises |
| `need_reasked` | one address is asked twice in one attempt | | tallies | warns | raises |
| `effect_wrote_state` | an action that ran wrote journey state | | | warns | raises |
| `unheld_waiting_child` | a durable journey waits behind a child no member holds | | tallies | warns | raises |
| `unheld_state` | a stored run leaves a stage holding a variable that is no field and no member | | tallies | warns | raises |
| `snapshot_round_trip` | a snapshot, restored and taken again, differs | | | | raises, where `journeys/rspec` is loaded |

## State of the app

- `config/initializers/journeys.rb` names a posture: `guarded` in production,
  `development` elsewhere. Findings go to the Rails log.
- `spec/initializers/journeys_spec.rb` is new.
- No journey changed. Under `development` the app logs no finding, and under
  the bench's `strict` its specs raise none.
- Specs: 259 examples.
