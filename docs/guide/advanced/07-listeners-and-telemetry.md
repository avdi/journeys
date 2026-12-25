# 7. Listeners and telemetry

This chapter lets the app watch its runs. A run fires an event at each stage
boundary and at each need, effect and child; a listener is an object that is
called with those events. The app gains two listeners: one writes a line on
the order page each time a stage of the order's runs is done, and one writes
the same boundaries to the log under the names and levels the gem defines.

## Where the app stands

The order page says where a run stands now. It asks the run, and builds a
sentence from the answer.

<!-- snippet: examples/smallpress/app/controllers/orders_controller.rb @ advanced-06 -->
```ruby
  def checkout_message(checkout)
    checkout.past?(:charge) ? "Payment received. We are sending your zines to the printer." : "We are processing your payment."
  end
```

Nothing says when the card was charged, how long the printer took, or that a
title went to the second vendor. The log of a job that drove a checkout to the
printer holds the lines ActiveJob and ActiveRecord write, and none about
stages.

## A log line, by hand

The short way is a line in the stage.

```ruby
  stage def charge
    order = self.order
    charge_card(order_id:, amount_cents: order.total_cents, card_token: order.card_token, idempotency_key: order.reference)
    charge_id = need(:charge_id, order.reference) or error!(:charge_not_found)
    record_payment(order_id:, charge_id:)
    Rails.logger.info("Checkout of order #{order_id}: card charged")
  end
```

Two orders are placed, the second with a card whose gateway times out. The
log has one line:

```
INFO Checkout of order 18: card charged
```

The stage that ran to its end wrote its line. The checkout of order 19 snagged
at `charge`: the stage left by a raise and wrote nothing, and that is the
stage a reader of the log wants to hear about. A line for it needs a `rescue`
in the stage, and then every stage of every journey needs the same two lines.

The gem already knows when a stage ends and how. It says so to anyone who
listens.

## Hearing a drive

A listener is anything that answers `call(event, journey, **payload)`. A drive
takes a list of them.

```ruby
hear = ->(event, journey, **payload) { puts "#{journey.class.name} #{event} #{payload.slice(:stage, :need, :effect)}" }

checkout.traverse(listeners: [ hear ])
```

This is every event of one order, from the checkout's first stage to the
fulfillment's last. Payload values that are live objects are left out of the
print.

```
Checkout       stage_started        stage: :embark
Checkout       stage_committed      stage: :embark
Checkout       stage_started        stage: :charge
Checkout       need_resolved        need: :order, provided: false, via: :declared, inline: false, attempt_ask_count: 1
Checkout       effect_enacted       effect: :charge_card
Checkout       need_resolved        need: :charge_id, provided: false, via: :declared, inline: false, attempt_ask_count: 1
Checkout       effect_enacted       effect: :record_payment
Checkout       stage_committed      stage: :charge
Checkout       stage_started        stage: :confirm
Checkout       effect_enacted       effect: :send_confirmation
Checkout       stage_committed      stage: :confirm
Checkout       stage_started        stage: :hand_over
Checkout       successor_nominated  child: "Fulfillment"
Checkout       succeeded_by         successor: "Fulfillment"
Checkout       stage_committed      stage: :hand_over
Checkout       stage_started        stage: :arrive
Checkout       stage_committed      stage: :arrive
Checkout       journey_finished
Fulfillment    stage_started        stage: :embark
Fulfillment    stage_committed      stage: :embark
Fulfillment    stage_started        stage: :print
Fulfillment    need_resolved        need: :order, provided: false, via: :declared, inline: false, attempt_ask_count: 1
Fulfillment    child_detached       child: "PrintRun"
Fulfillment    child_detached       child: "PrintTally"
Fulfillment    stage_committed      stage: :print
Fulfillment    stage_started        stage: :ship
Fulfillment    excursion_started    child: "Smallpress::RetryOnGuide"
Fulfillment    excursion_ended      child: "Smallpress::RetryOnGuide"
Fulfillment    need_resolved        need: :time_shipped, provided: false, via: :declared, inline: false, attempt_ask_count: 1
Fulfillment    effect_enacted       effect: :record_shipment
Fulfillment    stage_committed      stage: :ship
Fulfillment    stage_started        stage: :send_shipping_notice
Fulfillment    effect_enacted       effect: :send_shipping_notice
Fulfillment    stage_committed      stage: :send_shipping_notice
Fulfillment    stage_started        stage: :arrive
Fulfillment    stage_committed      stage: :arrive
Fulfillment    journey_finished
```

Three things can be read from it.

Every stage attempt is a `stage_started` followed by one outcome:
`stage_committed`, `stage_snagged`, `stage_waiting` or `journey_failed`. The
pair `stage_committed` and `stage_snagged` is the walk of a run, in order.

```mermaid
stateDiagram-v2
    [*] --> attempt: stage_started
    attempt --> [*]: stage_committed
    attempt --> [*]: stage_snagged
    attempt --> [*]: stage_waiting
    attempt --> [*]: journey_failed
    note right of attempt
        need_resolved, effect_enacted,
        excursion_started, mail_posted, ...
    end note
```

The list given to the drive went on to the fulfillment. A drive keeps its
terms across a relay ([chapter 6](06-succession.md)), and its listeners are
among them.

The print runs are missing. They ran, and fired events of their own, and the
drive's listeners did not hear them: a drive's list belongs to the journey
that is driven and its successors, and not to its children.

## A listener of the app's own

A listener with a name is a class with `call`. This one writes the boundaries
of a run to a logger.

```ruby
class ProgressLog
  def initialize(logger) = @logger = logger

  def call(event, journey, stage: nil, **)
    case event
    when :stage_committed then @logger.info("#{journey.class.name} #{stage} done")
    when :stage_snagged then @logger.warn("#{journey.class.name} #{stage} snagged")
    when :journey_finished then @logger.info("#{journey.class.name} finished")
    end
  end
end
```

It is called with every event and answers for three. The `**` takes the rest
of each payload. Given to the drives of the same two orders, with jobs' terms
(`wait: false`):

```ruby
checkout.traverse(wait: false, listeners: [ ProgressLog.new(Rails.logger) ])
```

```
INFO Checkout embark done
INFO Checkout charge done
INFO Checkout confirm done
INFO Checkout hand_over done
INFO Checkout arrive done
INFO Checkout finished
INFO Fulfillment embark done
INFO Checkout embark done
WARN Checkout charge snagged
```

The snag is in the log, and no stage was edited.

## Three places to listen

The app does not drive its runs with `traverse`. It launches them, and a job
drives each one; there is no call to hand a list to. A listener can stand in
two other places.

A journey has a list of its own, `journey_listeners`. A listener appended to
it hears that one run and nothing else, not its successor and not its
children.

```ruby
checkout.journey_listeners << log
```

```
INFO Checkout embark done
INFO Checkout charge done
INFO Checkout confirm done
INFO Checkout hand_over done
INFO Checkout arrive done
INFO Checkout finished
```

The outfit has a list too. An outfit is derived, never built
([chapter 4](04-outfits-and-concurrency.md)), and a derived outfit hands its
listeners down, so a listener on the outfit the app boots with hears every
journey the app runs, children among them.

```ruby
outfit = Journeys::Journey.default_outfit
Journeys::Journey.default_outfit = outfit.with(listeners: outfit.listeners + [ log ])
```

```
INFO Checkout embark done
INFO Checkout charge done
INFO Checkout confirm done
INFO Checkout hand_over done
INFO Checkout arrive done
INFO Checkout finished
INFO Fulfillment embark done
INFO PrintRun embark done
INFO PrintRun submit done
INFO PrintTally embark done
```

The print run and the tally are heard here.

| Where | Written | Hears |
|-------|---------|-------|
| the outfit | `outfit.with(listeners: [...])` | every journey driven under it, and their children |
| one journey | `run.journey_listeners << listener` | that run |
| one drive | `run.traverse(listeners: [...])` | the run driven, and its successors |

The three add up. A listener in one place never silences a listener in
another, and all three lists are read at each event, so a listener appended
while a run is in flight hears the next event.

<!-- diagram: nested-scopes : three nested rounded boxes. The outermost is labelled "the outfit" and contains small figures for Checkout, Fulfillment, PrintRun, PrintRun and PrintTally, with an ear icon on the box's border labelled "hears all of these". Inside it a middle box labelled "one drive" surrounds Checkout and Fulfillment only, joined by an arrow labelled "relay", with an ear icon labelled "hears the run driven and its successors". Inside that the innermost box labelled "one journey" surrounds Checkout alone, with an ear icon labelled "hears this run". The PrintRun and PrintTally figures hang below Fulfillment on lines labelled "detach", outside the middle box. -->

## The status feed

The order page's listener stands on the outfit. It hears the boundaries of
the runs that belong to an order, and writes a row for each.

<!-- snippet: examples/smallpress/app/listeners/status_feed.rb @ advanced-07 -->
```ruby
class StatusFeed
  HEARD = %i[stage_committed stage_snagged journey_finished journey_failed journey_abandoned].freeze
  UNREMARKABLE_STAGES = %i[embark arrive].freeze

  def call(event, journey, stage: nil, error: nil, reason: error, **)
    return unless HEARD.include?(event) && journey.respond_to?(:order_id)
    return if UNREMARKABLE_STAGES.include?(stage)

    StatusEvent.create!(order_id: journey.order_id, journey: journey.class.name, event:, stage:, reason: published(reason))
  end

  private

  # An error that is not a declared reason may quote what the run was handed.
  def published(reason) = reason.is_a?(Symbol) ? reason : nil
end
```

The journey is in hand at each event, so the listener asks it for the order.
A print run has no `order_id`, and the feed passes over it.

`stage_snagged` and `journey_failed` carry the error as `error:`, and
`journey_abandoned` carries its reason as `reason:`. The feed keeps a reason
only when it is a Symbol, which is a name the app declared with `fail_on`,
`fail!` or `abandon!`. A snag's error is whatever was raised, and its message
is prose from a provider. A payload is the live value and not a copy: a
listener reads names out of it and keeps nothing else.

`stage_waiting` is not in the list. A fulfillment that waits on the printer is
woken every 30 seconds and waits again, and each wake would be a row.

<!-- snippet: examples/smallpress/db/migrate/20261101000001_create_status_events.rb @ advanced-07 -->
```ruby
    create_table :status_events do |t|
      t.references :order, null: false, foreign_key: true
      t.string :journey, null: false
      t.string :event, null: false
      t.string :stage
      t.string :reason
      t.datetime :created_at, null: false
    end
```

<!-- snippet: examples/smallpress/app/models/status_event.rb @ advanced-07 -->
```ruby
  def summary
    [ journey, stage, WORDS.fetch(event), reason && "(#{reason.humanize.downcase})" ].compact.join(" ")
  end
```

It is registered when the app has booted.

<!-- snippet: examples/smallpress/config/initializers/journeys.rb @ advanced-07 -->
```ruby
Rails.application.config.after_initialize do
  # ...
  outfit = Journeys::Journey.default_outfit
  heard_by = [ StatusFeed.new, Journeys::Journey::TelemetryListener.new(telemetry:) ]
  Journeys::Journey.default_outfit = outfit.with(listeners: outfit.listeners + heard_by)
end
```

The feed of an order of two titles, one of which the first vendor refused:

```
22:06:39 Checkout charge done
22:06:39 Checkout confirm done
22:06:39 Checkout hand_over done
22:06:39 Checkout finished
22:06:42 Fulfillment print done
22:06:46 Fulfillment print done
22:06:46 Fulfillment ship done
22:06:46 Fulfillment send_shipping_notice done
22:06:46 Fulfillment finished
```

`print` is done twice. The stage commits when it redirects to itself to send
the refused title elsewhere ([chapter 3](03-detachments.md)), and commits
again when both titles are printed. The feed shows what the run did.

The page lists the rows under the sentence it already had, and asks the
browser to load it again while a run of the order is in flight.

<!-- snippet: examples/smallpress/app/views/orders/show.html.erb @ advanced-07 -->
```erb
<% if @live %><% content_for(:head) { tag.meta("http-equiv": "refresh", content: 5) } %><% end %>

<h1>Order <%= @order.reference %></h1>

<p class="status"><%= @status_message %></p>

<ol class="feed">
  <% @order.status_events.each do |event| %>
    <li><%= event.created_at.strftime("%H:%M:%S") %> <%= event.summary %></li>
  <% end %>
</ol>
```

<!-- snippet: examples/smallpress/app/controllers/orders_controller.rb @ advanced-07 -->
```ruby
    @live = [ @run, @cancellation ].compact.any? { |run| !run.over? }
```

The specs of the feed take an order through its jobs and read the rows. They
register nothing: the listener is on the outfit the test environment boots
with.

<!-- snippet: examples/smallpress/spec/listeners/status_feed_spec.rb @ advanced-07 -->
```ruby
  it "records a failure with its declared reason" do
    order = create_order(card_token: "tok_declined")
    Checkout.new(order_id: order.id).launch
    perform_enqueued_jobs

    expect(feed_of(order)).to eq([ "Checkout charge failed (card declined)" ])
  end

  it "records a snag, and leaves out an error that is not a declared reason" do
    order = create_order(card_token: "tok_flaky")
    Checkout.new(order_id: order.id).launch
    perform_enqueued_jobs

    expect(feed_of(order)).to eq([ "Checkout charge held up" ])
  end
```

## A listener describes, and does not decide

A listener's return value is thrown away. It cannot stop a stage, change an
outcome, or retry anything; code that changes what a run does is a guide
([chapter 2](02-guides.md)). The other half of the rule is that a listener
which breaks does not break the run.

```mermaid
sequenceDiagram
    participant S as the stage
    participant J as the journey
    participant H as the haven
    participant F as StatusFeed
    participant T as TelemetryListener
    S-->>J: returns
    J->>H: write the row, cursor at the next stage
    H-->>J: written
    J->>F: stage_committed
    F--xJ: raises
    Note over J: reported, and not raised
    J->>T: stage_committed
    Note over J: the drive goes on
```

The row of a durable run is written first, by a listener of the gem's own
that is not one of the three lists. Then each listener is called in turn, and
an error raised by one is caught, reported, and kept from the run and from
the listeners after it.

<!-- snippet: examples/smallpress/spec/listeners/status_feed_spec.rb @ advanced-07 -->
```ruby
  context "when a line of the feed cannot be written" do
    before do
      allow(StatusEvent).to receive(:create!).and_call_original
      allow(StatusEvent).to receive(:create!).with(hash_including(stage: :charge)).and_raise(ActiveRecord::StatementInvalid, "database is locked")
    end

    it "is reported, and the run goes on without the line" do
      order = create_order

      expect { Checkout.new(order_id: order.id).traverse(wait: false) }
        .to output("quarantined listener StatusFeed raised on :stage_committed: ActiveRecord::StatementInvalid\n").to_stderr

      expect(Checkout.for_order(order)).to be_succeeded
      expect(feed_of(order)).to eq([ "Checkout confirm done", "Checkout hand_over done", "Checkout finished" ])
    end
  end
```

The card was charged, the row says so, and the page is one line short. Were
the error raised into the stage, `charge` would snag after the gateway had
taken the money, and the retry would run the stage again for the sake of a
line on a page.

The report goes to stderr and names the listener, the event and the class of
the error, and not its message. A listener that fails on every event is
reported the first time and then counted:

```
quarantined listener StatusFeed raised ActiveRecord::StatementInvalid 3 more time(s) before the process exited
```

`Journeys::Journey::QuarantinedListener.report = ->(error, **context) { ... }`
sends the reports somewhere else, such as an error tracker.

## The same log, from the gem

`ProgressLog` is the same in every app: the boundaries of a run, the name of
its class, a level. It is also short of things a log of runs needs. It does
not say which checkout. It logs a snag without its error, or with it, and the
error may hold a card number. The gem has this listener written,
`Journeys::Journey::TelemetryListener`, and `ProgressLog` is not in the app.

The gem's listener does not write to a logger. It hands each event to a
*telemetry adapter*, an object with `emit(name, level:, **attributes)`, and
the app supplies the adapter. Smallpress's writes a line.

<!-- snippet: examples/smallpress/app/listeners/log_telemetry.rb @ advanced-07 -->
```ruby
class LogTelemetry
  def initialize(logger) = @logger = logger

  def emit(name, level: :info, exception: nil, handled: true, **attributes)
    @logger.public_send(level, [ name, *attributes.compact.map { |key, value| "#{key}=#{value}" }, exception&.class ].compact.join(" "))
  end
end
```

<!-- snippet: examples/smallpress/config/initializers/journeys.rb @ advanced-07 -->
```ruby
  telemetry = LogTelemetry.new(Rails.logger)
  Journeys::Telemetry.adapter_source = -> { telemetry }

  outfit = Journeys::Journey.default_outfit
  heard_by = [ StatusFeed.new, Journeys::Journey::TelemetryListener.new(telemetry:) ]
```

The adapter is a constructor argument, and that is the seam a spec uses: it
builds the listener over a logger it can read, and hands it to one drive.

<!-- snippet: examples/smallpress/spec/listeners/log_telemetry_spec.rb @ advanced-07 -->
```ruby
  let(:log) { StringIO.new }
  let(:telemetry) { described_class.new(ActiveSupport::Logger.new(log)) }
```

<!-- snippet: examples/smallpress/spec/listeners/log_telemetry_spec.rb @ advanced-07 -->
```ruby
    it "redacts a snag's error" do
      order = create_order(card_token: "tok_flaky")

      Checkout.new(order_id: order.id).traverse(wait: false, listeners: [ Journeys::Journey::TelemetryListener.new(telemetry:, level_threshold: :warn) ])

      expect(log.string.lines.size).to eq(1)
      expect(log.string).to match(/^journey\.errored .*stage=charge PaymentGateway::Timeout$/)
    end
```

The development log of the order whose feed is above, in part:

```
journey.stage_completed source=Journeys::Journey::TelemetryListener journey=Checkout journey_id=5 root_journey=Checkout root_journey_id=5 stage=charge
journey.stage_completed source=Journeys::Journey::TelemetryListener journey=Checkout journey_id=5 root_journey=Checkout root_journey_id=5 stage=confirm
journey.stage_completed source=Journeys::Journey::TelemetryListener journey=Checkout journey_id=5 root_journey=Checkout root_journey_id=5 stage=hand_over
journey.finished source=Journeys::Journey::TelemetryListener journey=Checkout journey_id=5 root_journey=Checkout root_journey_id=5
journey.stage_completed source=Journeys::Journey::TelemetryListener journey=PrintRun root_journey=Fulfillment root_journey_id=17 stage=submit
journey.waiting source=Journeys::Journey::TelemetryListener journey=PrintRun root_journey=Fulfillment root_journey_id=17 stage=await_print waiting_for=redacted wake_at=2026-12-25 22:06:42 +0000
journey.failed source=Journeys::Journey::TelemetryListener journey=PrintRun root_journey=Fulfillment root_journey_id=17 family=defect stage=submit reason=print_rejected
journey.waiting source=Journeys::Journey::TelemetryListener journey=PrintTally root_journey=Fulfillment root_journey_id=17 stage=hear waiting_for=redacted
journey.stage_completed source=Journeys::Journey::TelemetryListener journey=Fulfillment journey_id=17 root_journey=Fulfillment root_journey_id=17 stage=print
```

The listener maps six events and passes over the rest.

| Event | Emitted as | Level |
|-------|------------|-------|
| `stage_committed` | `journey.stage_completed` | debug |
| `stage_waiting` | `journey.waiting` | info |
| `stage_snagged` | `journey.errored` | warn |
| `journey_finished` | `journey.finished` | info |
| `journey_failed` | `journey.failed` | by the reason's family |
| `journey_abandoned` | `journey.abandoned` | by the reason's family |

Each line names its run twice. `journey` and `journey_id` are the run the
event is about: its class, and its row's id when it has a row. `root_journey`
and `root_journey_id` are the run whose drive caused the event. A `PrintRun`
has no row and no id, and its root is the fulfillment that detached it, so
every line of one order's printing is found by `root_journey_id=17`.

```mermaid
flowchart TD
    F["Fulfillment 17<br/>journey=Fulfillment journey_id=17"]
    P1["PrintRun<br/>journey=PrintRun"]
    P2["PrintRun<br/>journey=PrintRun"]
    T["PrintTally<br/>journey=PrintTally"]
    L["Smallpress::RetryOnGuide"]
    B["LabelPurchase"]
    F --> P1
    F --> P2
    F --> T
    F --> L --> B
    R(["every event below carries<br/>root_journey=Fulfillment root_journey_id=17"])
    R -.- F
```

The listener is configured by what it leaves out.

- `redacted_keys:` replaces a value with `:redacted`. The default is
  `%i[error waiting_for]`: a snag's error and a wait's description. An
  exception is passed to the adapter apart from the attributes, for its class
  and its backtrace, and `LogTelemetry` writes its class.
- `muted_stages:` drops every event of the stages named.
- `level_threshold:` drops events below a level. The spec above sets `:warn`
  and gets one line from a checkout that snags.

## An event of the app's own

The six events are the machinery's. A journey also has `emit`, for a thing
only the app knows happened. `Fulfillment` says when it gives up on the first
vendor for a title.

<!-- snippet: examples/smallpress/app/journeys/fulfillment.rb @ advanced-07 -->
```ruby
  def send_elsewhere(print_run)
    emit("print.sent_elsewhere", line_item_id: print_run.line_item_id, from: print_run.vendor, to: SECOND_VENDOR)
    @print_runs[@print_runs.index(print_run)] = detach(PrintRun, line_item_id: print_run.line_item_id, vendor: SECOND_VENDOR)
  end
```

```
print.sent_elsewhere source=Fulfillment journey=Fulfillment journey_id=17 root_journey=Fulfillment root_journey_id=17 line_item_id=56 from=staple-and-fold to=perfect-bound-press
```

`emit` adds the same names of the run and its root, and `source` is the class
that emitted. It goes to the adapter that
`Journeys::Telemetry.adapter_source` answers with. The source is a callable
and is asked at each event, so an app whose adapter differs by request
answers with the one in force. Until a source is set, events go to an adapter
that drops them.

An `emit` is not an enactment. It is not in the ledger, and a stage that runs
twice emits twice. It is for a count on a dashboard, and not for anything that
must happen once.

A spec hears an `emit` by answering the source with an adapter that keeps
what it is given.

<!-- snippet: examples/smallpress/spec/support/telemetry.rb @ advanced-07 -->
```ruby
  def hearing_telemetry(recorder = Recorder.new)
    standing = Journeys::Telemetry.adapter
    Journeys::Telemetry.adapter_source = -> { recorder }
    yield
    recorder.emitted
  ensure
    Journeys::Telemetry.adapter_source = -> { standing }
  end
```

<!-- snippet: examples/smallpress/spec/journeys/fulfillment_spec.rb @ advanced-07 -->
```ruby
    it "says that it sent the title elsewhere" do
      retrace(to: :print)
      fail_at(:submit_print_job, with: PrintVendor::Rejected, once: true)

      emitted = hearing_telemetry { continue(expect: :print) }

      expect(emitted.map(&:name)).to eq([ "print.sent_elsewhere" ])
      expect(emitted.sole.attributes).to include(
        journey: "Fulfillment", line_item_id: line_item.id, from: "staple-and-fold", to: "perfect-bound-press"
      )
    end
```

## The events

| Event | Fired when | Payload |
|-------|------------|---------|
| `stage_started` | a stage attempt begins | `stage:` |
| `stage_committed` | a stage ends and the cursor moves | `stage:` |
| `stage_snagged` | a stage raises, or calls `error!` | `stage:`, `error:` |
| `stage_waiting` | a stage parks on a `wait` | `stage:`, `wait:` |
| `journey_failed` | a stage ends the run with `fail!` or a `fail_on` error | `stage:`, `error:` |
| `journey_abandoned` | `abandon!` ends the run | `stage:`, `reason:` |
| `journey_finished` | the run arrives | |
| `need_resolved` | a need is answered | `need:`, `address:`, `via:`, `provided:`, `inline:`, `attempt_ask_count:` |
| `effect_enacted` | an enactment or transact is handed over | `effect:`, `args:`, `kwargs:` |
| `effect_elided` | an enactment is skipped because the ledger has it | `effect:`, `discriminator:` |
| `transact_replayed` | a transact answers from the ledger | `effect:`, `discriminator:` |
| `excursion_started`, `excursion_ended` | a child is driven by `excurse` | `child:`, `address:` |
| `excursion_rejoined` | a waiting child is driven again | `child:`, `address:` |
| `child_detached` | `detach` hands a child over | `child:` |
| `child_retried` | a `retries:` guide drives its child again | `child:`, `attempt:` |
| `successor_nominated`, `succeeded_by` | `relay` names a successor; the relay takes effect | `child:`; `successor:` |
| `mail_posted`, `mail_unclaimed` | a letter is posted; a letter has no receiver | `to:` or `handle:`, `mail_class:` |
| `mail_awaited`, `mail_received` | a stage waits for a letter; a letter is claimed | `matching:`; `mail_class:`, `matching:` |

`address:`, `args:`, `kwargs:` and `child:` are live objects of the run. A
listener reads a name from one during the event. It does not keep, log or
forward the object.

## State of the app

- Listeners: `StatusFeed` and `LogTelemetry` are new, in `app/listeners/`.
  Both are put on the outfit the app boots with, the second behind the gem's
  `TelemetryListener`.
- `Fulfillment` emits `print.sent_elsewhere` when it sends a title to the
  second vendor.
- Tables: `status_events` is new. `Order` has many of them.
- The order page lists the order's status events, and reloads every five
  seconds while a run of the order is in flight.
- Specs: 253 examples. `spec/listeners/` is new.
