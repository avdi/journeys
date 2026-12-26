# 5. Mail

This chapter lets one journey tell another something while both are still
running. A print run posts a letter when its title is printed, a new journey,
`PrintTally`, receives the letters and records each title as it comes, and the
status page counts the titles that are done. The chapter then finds the edge
of the feature: mail lives in one process, and a run that rests in its row
has no address.

## Where the app stands

`Fulfillment` learns what was printed when `rejoin` returns, and `rejoin`
returns when the last title is done.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ advanced-04 -->
```ruby
    case rejoin(@print_runs, on_error: :return)
    in Muster(troubled:)
      troubled.each { |trouble| answer(trouble) }
      stage :print
    in Array => print_runs
      print_runs.each { |print_run| record_printing(order_id:, line_item_id: print_run.line_item_id, vendor: print_run.vendor) }
    end
```

For an order of three titles, one of them refused by the first vendor, two
titles are printed at minute 20 and the third at minute 40. The order's line
items show no vendor until minute 40, and the status page says "Your zines
are being printed." for all of it. The parent cannot record the two at minute
20: it is inside `rejoin`, waiting.

There is a short way to fix that. `PrintRun` can record its own title in a
last stage, with one enactment. Smallpress has no pair of journeys that must
talk, and that is the honest state of most apps of its size. This chapter
takes the longer way on purpose, because the tally is the smallest
conversation the app can hold, and because the trouble it runs into is the
thing to know about mail.

## A letter

Mail is a value. The app's one letter says which title was printed, and
where.

<!-- snippet: examples/smallpress/app/journeys/print_run.rb @ advanced-05 -->
```ruby
  Printed = Data.define(:line_item_id, :vendor) do
    def initialize(line_item_id:, vendor:) = super(line_item_id:, vendor: -vendor)
  end
```

The gem checks every letter at the post with `Ractor.shareable?`: frozen all
the way down. A `Data` is frozen, an Integer is, and a String usually is not.
The vendor's name comes out of a row as an unfrozen String, and without the
`-vendor` the post fails:

```
Journeys::Journey::UnpostableMail: PrintRun::Printed is not Ractor.shareable? and cannot be posted; mail is a value
```

The rule keeps a live object from crossing between journeys. A record cannot
ride in a letter; its id can.

## A handle, and the post

A letter is posted to a *handle*. Every journey has one, `journey_handle`,
and it grants one right: to post to that journey. There is no list of handles
to look one up in. A journey can post to another only if it was handed the
handle.

`PrintRun` is handed one, and gains a last stage that uses it.

<!-- snippet: examples/smallpress/app/journeys/print_run.rb @ advanced-05 -->
```ruby
  attr_reader :line_item_id, :vendor
  attr_writer :report_to

  def initialize(line_item_id:, vendor:, report_to: nil)
    @line_item_id = line_item_id
    @vendor = vendor
    @report_to = report_to
  end
```

<!-- snippet: examples/smallpress/app/journeys/print_run.rb @ advanced-05 -->
```ruby
  stage def report
    post(Printed.new(line_item_id: @line_item_id, vendor: @vendor), to: @report_to || error!(:nowhere_to_report))
  end
```

`post` returns `nil`, never waits and never fails for the receiver's sake. The
sender holds a handle, not a promise. A letter carries no sender either: a
journey that wants an answer puts its own handle in the letter.

A handle cannot be stored, so `@report_to` cannot be written to a row with
the run's other members. The class says so.

<!-- snippet: examples/smallpress/app/journeys/print_run.rb @ advanced-05 -->
```ruby
  snapshot report_to: { persist: false }
```

A member declared `persist: false` is kept while the run is in memory and is
not written. The line says that the journey knows a restored run comes back
without its handle, and is handed one again on each pass; the writer beside
the constructor keyword is for that, and the section on the row comes back
to it. Without the line the bench stops nearly every example of `PrintRun`
([chapter 9](09-guardrails-diagnostics.md)).

## Receiving, in the stage

The receiver is a new journey. Its first version reads its mail inside the
stage.

```ruby
class PrintTally
  include Smallpress::Journeying

  snapshot :order_id, :awaited

  def initialize(order_id:, titles:)
    @order_id = order_id
    @awaited = titles
  end

  private

  stage def hear
    printed = receive(matching: PrintRun::Printed)
    record_printing(order_id: @order_id, line_item_id: printed.line_item_id, vendor: printed.vendor)
    stage :hear if (@awaited -= 1).positive?
  end

  enact def record_printing!(order_id:, line_item_id:, vendor:) = orders.find(order_id).record_printing(line_item_id, vendor)
end
```

`receive` takes the oldest letter in the journey's queue that `matching:`
accepts, by `===`: a class here, a Regexp or a lambda where that is wanted.
With no `matching:` it takes any letter. A letter that does not match stays
in the queue.

When no letter matches, the stage waits. `receive` is two steps, and the
first can be written alone:

```ruby
  stage def hear
    wait mail: PrintRun::Printed
    printed = receive
    # ...
```

`wait mail:` is the `wait` of the earlier chapters
([refactoring](../refactoring/05-waiting.md),
[from scratch](../from-scratch/06-waiting-and-snapshots.md)) with another
kind of wake. It passes when a matching letter is in the queue and parks the
stage when none is. It does not take the letter. Both spellings of `hear`
pass the chapter's specs.

A wait for mail has no deadline. `waiting_on` reads "mail matching
PrintRun::Printed" and its `wake_at` is `nil`.

The enactment `record_printing` moved here from `Fulfillment`, with nothing
changed but its place.

## Receiving, declared

The stage above does two jobs: it gets a letter, and it handles one. The
declared form separates them.

<!-- snippet: examples/smallpress/app/journeys/print_tally.rb @ advanced-05 -->
```ruby
  docket matching: PrintRun::Printed
  stage receive def hear!(printed)
    record_printing(order_id: @order_id, line_item_id: printed.line_item_id, vendor: printed.vendor)
    stage :hear if (@awaited -= 1).positive?
  end
```

`receive def hear!` defines the stage `hear`, which claims a matching letter
or parks, and hands the letter to `hear!`. The reason to move is the bang
method: it takes a letter as an argument, so a spec can call the handler with
one and never touch a courier.

<!-- snippet: examples/smallpress/spec/journeys/print_tally_spec.rb @ advanced-05 -->
```ruby
  it "handles a letter given to it directly" do
    run
    run.send(:hear!, printed(moss_atlas))

    expect(run).to have_enacted(:record_printing).with(order_id: order.id, line_item_id: moss_atlas, vendor: "staple-and-fold")
  end
```

That example is the one that fails under the two inline spellings.

## The parent

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ advanced-05 -->
```ruby
  snapshot :print_outages, print_runs: [ PrintRun ], print_tally: PrintTally
```

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ advanced-05 -->
```ruby
  stage def print
    @print_runs ||= order.line_item_ids.map { |line_item_id| detach(PrintRun, line_item_id:, vendor: FIRST_VENDOR) }

    @print_tally ||= detach(PrintTally, order_id:, titles: @print_runs.size)
    @print_runs.each { |print_run| print_run.report_to = @print_tally.journey_handle }

    case rejoin([ *@print_runs, @print_tally ], on_error: :return)
    in Muster(troubled:)
      troubled.each { |trouble| answer(trouble) }
      stage :print
    in Array then nil
    end
  end
```

The tally is one more member of the party. The parent asks it for its handle
and gives the handle to each run: that is all the addressing there is.

`rejoin` calls the roll in rounds. In a round it drives every member that can
move, and it calls another round as long as the last one changed anything. A
print run that finishes posts its letter; the tally, parked on mail, is
driven in the same round or the next, finds the letter, and records the
title. A member parked on mail is not waiting on the clock, so it does not
hold the parent: the parent parks on the print runs' deadline, as before, and
by then the tally has taken every letter posted so far.

```mermaid
sequenceDiagram
    participant F as Fulfillment, rejoin
    participant A as PrintRun, Moss Atlas
    participant B as PrintRun, Night Bus
    participant T as PrintTally
    participant C as courier
    Note over F: a wake, both runs loaded from the row
    F->>T: hand out T's handle to A and B
    F->>A: drive
    A->>C: post Printed to T's handle
    A-->>F: finished
    F->>B: drive
    B-->>F: still printing, waits 30 s
    F->>T: drive
    T->>C: receive, matching Printed
    C-->>T: Printed, Moss Atlas
    Note over T: record_printing, awaited is now 1
    T->>C: receive, matching Printed
    C-->>T: nothing
    T-->>F: waits for mail
    Note over F: parks on Night Bus's deadline
```

A member that waits for mail nobody will post shows up in the `Muster`, as a
`Trouble` whose reason is its `Wait`. That happens here in an ordinary pass:
a title is refused, nobody else is waiting, and the tally is still owed a
letter that the replacement run will post. `answer` has a row for it.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ advanced-05 -->
```ruby
  def answer(trouble)
    case trouble
    in Trouble(child: PrintTally, reason: Wait) then error!(:print_report_lost) if @print_runs.all?(&:over?)
    in Trouble(failed: true, reason: :print_rejected, child:) if child.vendor == FIRST_VENDOR then send_elsewhere(child)
```

While a run is still out, the tally's wait is no trouble. When every run is
over and the tally still waits, a letter is gone. The last section shows how
that can be.

The status page counts.

<!-- snippet: examples/smallpress/app/controllers/orders_controller.rb @ advanced-05 -->
```ruby
    elsif fulfillment.at?(:print) then "Your zines are being printed. #{order.titles_printed} of #{order.line_items.size} titles are done."
```

## A claim belongs to its stage

A letter taken by a stage is taken for good only when the stage commits. If
the stage snags, fails or waits, the letter goes back to the front of the
queue.

```mermaid
stateDiagram-v2
    [*] --> queued: post
    queued --> claimed: receive, in a stage
    claimed --> received: the stage commits
    claimed --> queued: the stage snags, fails or parks
    queued --> unclaimed: the receiver ends
    received --> [*]
    unclaimed --> [*]
```

<!-- snippet: examples/smallpress/spec/journeys/print_tally_spec.rb @ advanced-05 -->
```ruby
  it "takes a letter again when recording it failed" do
    run
    post printed(moss_atlas)
    fail_at(:record_printing, with: ActiveRecord::ConnectionNotEstablished, once: true)

    continue(expect: be_snagged)
    expect(run.journey_courier.held_for(run.journey_handle)).to eq([ printed(moss_atlas) ])

    continue(expect: :hear)
    expect(run.journey_courier.held_for(run.journey_handle)).to be_empty
  end
```

So a receive happens once per commit. A post is the other way about: it is
not undone when the posting stage snags, so a stage that posts and then snags
posts again when it is driven again. `report` does nothing but post, for that
reason.

## Who may claim a letter

A journey claims from its own queue. There are two more rules, and the app
uses neither, so the examples build their journeys on the spot.

<!-- snippet: examples/smallpress/spec/journeys/mail_spec.rb @ advanced-05 -->
```ruby
    it "is the excursed child, for a letter to the parent that waits behind it" do
      owner = owner_that { @child = excurse(child_class) }
      courier.post(:hello, to: owner.journey_handle)

      owner.traverse(wait: false)

      expect(owner.child.heard).to eq(:hello)
    end

    it "is never a detached child, for a letter to its parent" do
      owner = owner_that { @child ||= detach(child_class).tap { |child| rejoin(child) } }
      courier.post(:hello, to: owner.journey_handle)

      owner.traverse(wait: false, on_error: :return)

      expect(owner.child.heard).to be_nil
      expect(courier.held_for(owner.journey_handle)).to eq([ :hello ])
    end

    it "is nobody, while a stage only waits for it" do
      waiter = Class.new do
        include Journeys::Journey

        stage def look = wait(mail: Symbol)
      end.new
      courier.post(:hello, to: waiter.journey_handle)

      expect(waiter.traverse(wait: false)).to be_succeeded
      expect(courier.held_for(waiter.journey_handle)).to eq([ :hello ])
    end
```

A parent inside `excurse` is blocked, and the one child it waits for may read
its mail: the child's own queue first, then the parent's. A stage can grow
into an excursion without its senders noticing. A parent inside `rejoin` has
several children, and none of them may; five children racing for one letter
would be the gem inventing an order. The tally gets letters because they are
addressed to the tally.

The first of those examples also shows mail from outside any journey. There
is no `post` to call there. The courier is a slot of the outfit, and
`Journeys::Journey.ambient_outfit.courier.post(letter, to: handle)` is the
whole of it.

## Mail and the row

A courier keeps its queues in memory, and a handle stands for one object in
that memory. Neither is written anywhere. Chapter 3 held the print runs
across wakes by writing them to the row, and the two do not meet.

<!-- snippet: examples/smallpress/spec/journeys/mail_spec.rb @ advanced-05 -->
```ruby
    before { Fulfillment.new(order_id: order.id).traverse(wait: false) }

    it "has a new handle each time the fulfillment is loaded" do
      expect(tally_of(load_fulfillment).journey_handle).not_to equal(tally_of(load_fulfillment).journey_handle)
    end

    it "is not reached by a letter posted to the handle of an earlier load" do
      earlier = tally_of(load_fulfillment).journey_handle
      courier.post(letter, to: earlier)

      travel 31.seconds
      load_fulfillment.traverse(wait: false)

      expect(order.line_items.reload.map(&:print_vendor)).to eq([ nil, nil ])
      expect(courier.held_for(earlier)).to eq([ letter ])
    end
```

This is why `print` hands the tally's handle to the runs on every pass, and
why `report_to` has a writer. A run restored from the row has the members it
was stored with and no handle; the tally restored beside it has a handle
minted a moment ago. The parent introduces them again.

It works because of when things happen in a job. A run posts and the tally
claims inside one `rejoin`, in one process. By the time the fulfillment goes
back to its row there is no letter in flight. What the row carries is the
tally's count, `awaited`, which is an ordinary member.

### When it does not work

A letter that is in flight when the process ends is lost. One way to have
one: the tally claims a letter, `record_printing` raises, the claim goes back
to the queue, and the fulfillment snags. The row is written with the print
run finished and the tally still owed. The job's retry loads new objects. The
letter sits in a queue no handle reaches, and the run that posted it is over
and will not post again.

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ advanced-05 -->
```ruby
    it "snags, with both runs finished and the tally still owed two letters" do
      perform_enqueued_jobs(at: Time.current)

      expect(stored_run).to be_snagged
      expect(held_print_runs.map { |held| held["cursor"] }).to eq(%w[finished finished])
      expect(JSON.parse(row.print_tally)).to include("cursor" => "hear", "members" => include("awaited" => 2))
    end

    it "cannot post the letters again in the job's retry, and says so" do
      perform_enqueued_jobs(at: Time.current)

      perform_enqueued_jobs

      expect(stored_run).to be_snagged
      expect(stored_run.error).to eq("print_report_lost")
      expect(order.line_items.reload.map(&:print_vendor)).to eq([ nil, nil ])
    end
```

That is the row of `answer` that reads `error!(:print_report_lost)`. Without
it the stage would name itself and call the roll again, with nothing changed,
for as long as it was driven. With it
the order rests snagged, and someone must record the titles by hand. The
`print` of chapter 3 had no such state: it read the runs, which were in the
row. Recording through mail bought a count on the status page and paid for it
here.

### A run that waits for mail alone

The other half of the question is a durable run whose own stage waits for a
letter. Smallpress has none, so the examples make one, `Inbox`, with one
stage that receives a Symbol.

<!-- snippet: examples/smallpress/spec/journeys/mail_spec.rb @ advanced-05 -->
```ruby
    it "parks with no wake, and no job is booked for it" do
      inbox = Inbox.new.tap(&:launch)

      perform_enqueued_jobs

      expect(Inbox.find(inbox.id)).to be_waiting
      expect(Inbox.find(inbox.id).waiting_on).to have_attributes(to_s: "mail matching Symbol", wake_at: nil)
      expect(enqueued_jobs).to be_empty
    end

    it "is not woken by a letter to the run that launched it, nor to a copy loaded since" do
      inbox = Inbox.new.tap(&:launch)
      perform_enqueued_jobs

      courier.post(:hello, to: inbox.journey_handle)
      courier.post(:hello, to: Inbox.find(inbox.id).journey_handle)
      Journeys::JourneyJob.perform_now("Inbox", inbox.id)

      expect(Inbox.find(inbox.id)).to be_waiting
    end

    it "takes a letter posted to the object that is then driven, in the same process" do
      inbox = Inbox.new.tap(&:launch)
      perform_enqueued_jobs
      loaded = Inbox.find(inbox.id)

      courier.post(:hello, to: loaded.journey_handle)

      expect(loaded.traverse(wait: false)).to be_succeeded
      expect(Inbox.find(inbox.id)).to be_succeeded
    end
```

The job writes the run to its row, waiting, and books nothing, because a
wait for mail has no time to book. Nothing will drive that run again. A
letter to any handle but that of the object about to be driven goes nowhere.
A restored run also answers `awaiting_mail?` with false; what it is waiting
on survives only as the text in `waiting_on`.

The last example is the one way in, and it is narrow: load the run, post to
the handle of the object in hand, and drive that object, all in one process.
The news itself has to cross to that process some durable way, in a job's
arguments or a row. Then the letter is only the last inch.

So a vendor's webhook, which arrives in a web process while the fulfillment
is in its row, is not a letter. Smallpress asks the vendor on a timer, from
inside the run, and the answer comes through a need. Cancelling an order from
the web is not a letter either: `Cancellation` is a durable journey of its
own that ends the fulfillment through its row
([refactoring](../refactoring/08-cancellation.md),
[from scratch](../from-scratch/09-a-second-journey.md)). Mail is for journeys
that are in flight together.

## The specs

`PrintTally` has a spec on the bench. The bench has a verb for mail: `post`
delivers a letter to the journey under test, through the real courier.

<!-- snippet: examples/smallpress/spec/journeys/print_tally_spec.rb @ advanced-05 -->
```ruby
  travelog :default do
    traverse to: :hear
    checkpoint :listening
    post printed(moss_atlas)
    post printed(night_bus)
    traverse
  end

  let(:run) { retrace(to: :listening) }

  it "waits for mail when none has come" do
    run
    continue(expect: be_waiting)

    expect(run).to be_awaiting_mail
    expect(run.waiting_on.to_s).to eq("mail matching PrintRun::Printed")
    expect(run.waiting_on.wake_at).to be_nil
  end

  it "records the title a letter names, and waits for the next" do
    run
    post printed(moss_atlas)

    continue(expect: :hear)

    expect(run).to have_enacted(:record_printing).once.with(order_id: order.id, line_item_id: moss_atlas, vendor: "staple-and-fold")
    expect(continue).to be_waiting
  end
```

<!-- snippet: examples/smallpress/spec/journeys/print_tally_spec.rb @ advanced-05 -->
```ruby
  it "leaves mail of another kind in its queue, and goes on waiting" do
    run
    post :hello

    continue(expect: be_waiting)

    expect(run.journey_courier.held_for(run.journey_handle)).to eq([ :hello ])
  end
```

`PrintRun`'s spec gives the run a handle made on the spot and reads the
courier's queue for it.

<!-- snippet: examples/smallpress/spec/journeys/print_run_spec.rb @ advanced-05 -->
```ruby
  given { { line_item_id: line_item.id, vendor: "staple-and-fold", report_to: tally } }

  let(:tally) { Journeys::Journey::Handle.new("PrintTally") }
```

<!-- snippet: examples/smallpress/spec/journeys/print_run_spec.rb @ advanced-05 -->
```ruby
  it "posts what it printed, and where, to the handle it was given" do
    run = walk(:report, expect: :arrive)

    expect(run.journey_courier.held_for(tally)).to eq([ PrintRun::Printed.new(line_item_id: line_item.id, vendor: "staple-and-fold") ])
    expect(run.traverse).to be_succeeded
  end
```

The specs of `Fulfillment` did not need mail put into them. The runs post and
the tally receives inside the bench's drive, and `record_printing` is seen
on the parent as before, one title earlier than it was:

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ advanced-05 -->
```ruby
      it "goes on waiting while one title is still at the printer, with the other recorded" do
        retrace(to: :print)
        continue(expect: be_waiting)
        elapse 30
        status(moss_atlas, :done)
        status(night_bus, :printing)
        provide time_print_checked: requested_at + 30

        run = continue(expect: be_waiting)

        expect(run).to be_at_print
        expect(run).to have_enacted(:record_printing).once.with(order_id: order.id, line_item_id: moss_atlas.id, vendor: "staple-and-fold")
      end
```

Through the row, with three titles, the count is in the tally's member and
the vendors are on the line items while the third title is still out:

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ advanced-05 -->
```ruby
      travel PrintVendor.turnaround + 1.second
      expect(wake).to be_waiting
      expect(order.line_items.reload.map(&:print_vendor)).to eq([ "staple-and-fold", nil, "staple-and-fold" ])
      expect(JSON.parse(row.print_tally)).to include("cursor" => "hear", "members" => include("awaited" => 1))
```

## State of the app

- Journeys: `PrintTally` is new, with the one stage `hear`, the members
  `order_id` and `awaited`, and the enactment `record_printing`, which left
  `Fulfillment`. `PrintRun` has the letter `Printed`, the constructor keyword
  and writer `report_to`, the unstored member `report_to`, and a last stage
  `report`. `Fulfillment` detaches a
  tally beside the print runs, holds it in the member `print_tally`, and has
  one more row in `answer`.
- A fulfillment can now rest snagged on `:print_report_lost`. Nothing in the
  app repairs that.
- Tables: `fulfillments.print_tally` is new.
- `Order#titles_printed` is new, and the status page shows it while the order
  is at the printer.
- Specs: 229 examples. `print_tally_spec.rb` and `mail_spec.rb` are new.
