# 17. Guardrails

[Chapter 16](16-testing.md) shows how to write a `type: :journey` spec. This
chapter is a set of short stories about the mistakes those specs catch. In each
one we write a journey that looks fine, write the spec we'd write on a normal
day, and run it. The spec fails. We read the failure, and we fix the code.

Every failure below is copied from a real run. The backtraces are cut, and each
cut is marked with a `# …` line.

## A collaborator nobody provided

Let's say we're writing a journey that renews a subscription. It charges the
customer's card through a payment gateway. Here's our first pass:

```ruby
class SubscriptionRenewal
  include Journeys::Journey

  attr_reader :receipt

  def initialize(customer_id:) = @customer_id = customer_id

  stage def charge = @receipt = need(:payment_gateway) { PaymentGateway.new }.charge(@customer_id, 1999)
end
```

In production nobody provides `:payment_gateway`, so the block builds the real
gateway. That's what we want.

Now a spec. For a start, we just want to see the journey run to the end:

```ruby
RSpec.describe SubscriptionRenewal, type: :journey do
  subject(:renewal) { described_class.new(customer_id: "cus_1") }

  it "charges the customer" do
    renewal.traverse!
    expect(renewal).to be_finished
  end
end
```

Can you see the problem?

We run it:

```
Failures:

  1) SubscriptionRenewal charges the customer
     Failure/Error: entry = @entries.fetch(name.to_sym) { raise UnmetNeed, "no test provision for #{name.inspect}" }

     Journeys::Journey::UnmetNeed:
       no test provision for :payment_gateway
     # … (29 backtrace lines)
```

The spec never says which gateway to use. When a `type: :journey` spec drives a
journey with a bare `traverse!`, a need that nothing provided raises
`UnmetNeed`, even when it has a default block. So the block that builds the
real `PaymentGateway` never ran, and the spec never reached a real card.

Let's give the spec a gateway, and check the receipt it hands back:

```ruby
RSpec.describe SubscriptionRenewal, type: :journey do
  subject(:renewal) { described_class.new(customer_id: "cus_1") }

  before { provide(:payment_gateway) { double("PaymentGateway", charge: "rcpt_1") } }

  it "charges the customer" do
    renewal.traverse!
    expect(renewal.receipt).to eq("rcpt_1")
  end
end
```

It passes.

## A stand-in that gets asked something

Let's say we're writing a journey that builds one line of a receipt. It asks a
pricing service for the order's total:

```ruby
class ReceiptLine
  include Journeys::Journey

  attr_reader :line

  def initialize(order_id:) = @order_id = order_id

  stage def render = @line = "Order #{@order_id}: #{need(:pricing).total_for(@order_id)}"
end
```

This time we write the spec the way chapter 16 shows: retrace to the stage,
then `continue` to run it.

```ruby
RSpec.describe ReceiptLine, type: :journey do
  subject(:receipt_line) { described_class.new(order_id: 42) }

  it "renders the receipt line" do
    receipt_line = retrace(to: :render)
    receipt_line.continue
    expect(receipt_line.line).to start_with("Order 42")
  end
end
```

Can you see the problem?

We run it:

```
Failures:

  1) ReceiptLine renders the receipt line
     Failure/Error: raise Complaint, message if mode == :raise

     Journeys::Journey::Diagnostics::Complaint:
       stand_in_asked :pricing at :render
     # … (17 backtrace lines)
```

Nothing provided `:pricing`. When a `retrace` hands us a stage and we
`continue`, that stage runs isolated, and an unprovided need comes
back as a stand-in. A stand-in answers any message with another stand-in, and
notes what it was asked. Here it was asked `total_for`, so `@line` never held a
real total. Our assertion only looked at the start of the line, so it passed. After the example, the test read the stand-in's notes and
failed the example.

Let's provide the pricing service and check the whole line:

```ruby
RSpec.describe ReceiptLine, type: :journey do
  subject(:receipt_line) { described_class.new(order_id: 42) }

  provide(:pricing) { double("Pricing", total_for: "$19.99") }

  it "renders the receipt line" do
    receipt_line = retrace(to: :render)
    receipt_line.continue
    expect(receipt_line.line).to eq("Order 42: $19.99")
  end
end
```

It passes.

## A provision nobody reads

Let's say we're writing a journey that imports contacts. It parses a CSV, then
saves the rows:

```ruby
class ContactImport
  include Journeys::Journey

  def initialize(csv:) = @csv = csv

  stage def parse = @rows = need(:csv_parser) { CSV }.parse(@csv)
  stage def save = save_contacts(rows: @rows)

  enact def save_contacts!(rows:) = Contact.insert_all(rows)
end
```

In the spec for `:save`, we'd rather not depend on how `CSV` treats our input,
so we provide a parser that returns a known row:

```ruby
RSpec.describe ContactImport, type: :journey do
  subject(:contact_import) { described_class.new(csv: "Ada,ada@example.com") }

  it "saves every row it parsed" do
    provide(:csvparser) { double("CSV", parse: [%w[Ada ada@example.com]]) }
    contact_import = retrace(to: :save)
    contact_import.continue
    expect(contact_import).to have_enacted(:save_contacts).with(rows: [%w[Ada ada@example.com]])
  end
end
```

Can you see the problem?

We run it:

```
Failures:

  1) ContactImport saves every row it parsed
     Failure/Error: raise Complaint, message if mode == :raise

     Journeys::Journey::Diagnostics::Complaint:
       provision_unread :csvparser at nil
     # … (17 backtrace lines)
```

We provided `:csvparser`. The journey reads `:csv_parser`. On the way to
`:save`, the `:parse` stage ran with the walk open, so its default ran and the
real `CSV` parsed our string. It returned the same row our double would have,
so the assertion passed. The double did nothing. The `at nil` means our
`provide` ran before any stage did.

The fix is one line in the spec:

```ruby
RSpec.describe ContactImport, type: :journey do
  subject(:contact_import) { described_class.new(csv: "Ada,ada@example.com") }

  it "saves every row it parsed" do
    provide(:csv_parser) { double("CSV", parse: [%w[Ada ada@example.com]]) }
    contact_import = retrace(to: :save)
    contact_import.continue
    expect(contact_import).to have_enacted(:save_contacts).with(rows: [%w[Ada ada@example.com]])
  end
end
```

It passes.

## One name with two defaults

Let's say we're writing a journey that sends a welcome notice. We started with a
plain subject line, declared at the top of the class. Later we wanted the new
member's name in it, so we wrote the new subject right where the stage reads
it:

```ruby
class WelcomeNotice
  include Journeys::Journey

  need(:subject_line) { "Welcome aboard" }

  def initialize(name:, address:)
    @name = name
    @address = address
  end

  stage def compose = @subject = need(:subject_line) { "Welcome aboard, #{@name}" }
  stage def deliver = send_welcome(to: @address, subject: @subject)

  enact def send_welcome!(to:, subject:) = Notifier.welcome(to:, subject:)
end
```

Can you see the problem?

Our spec checks the notice that goes out:

```ruby
RSpec.describe WelcomeNotice, type: :journey do
  subject(:welcome_notice) { described_class.new(name: "Ada", address: "ada@example.com") }

  it "greets the new member by name" do
    welcome_notice = retrace(to: :deliver)
    welcome_notice.continue
    expect(welcome_notice).to have_enacted(:send_welcome)
      .with(to: "ada@example.com", subject: "Welcome aboard, Ada")
  end
end
```

We run it:

```
Failures:

  1) WelcomeNotice greets the new member by name
     Failure/Error: raise Complaint, message if mode == :raise

     Journeys::Journey::Diagnostics::Complaint:
       WelcomeNotice resolved :subject_line from a block in its stage body, shadowing the declaration its own class carries — one name, one default

       Stand-ins asked:
         (none)
       Seams crossed:
         [:compose] need:subject_line (default)
     # … (50 backtrace lines)
```

`:subject_line` now has two defaults. The block in `compose` always wins, so
the one at the top of the class never reaches a notice. Someone who changes
that one later will see no change at all.

Let's keep one default, on the declaration, and have the stage read it:

```ruby
class WelcomeNotice
  include Journeys::Journey

  need(:subject_line) { "Welcome aboard, #{@name}" }

  def initialize(name:, address:)
    @name = name
    @address = address
  end

  stage def compose = @subject = subject_line
  stage def deliver = send_welcome(to: @address, subject: @subject)

  enact def send_welcome!(to:, subject:) = Notifier.welcome(to:, subject:)
end
```

Two lines changed: the declaration's block, and `compose`, which now calls the
`subject_line` reader the declaration defines. The spec passes as it stands.

## One question asked twice

Let's say we're writing a journey that builds a morning digest: one summary per
message. The summary is a need, so a spec can answer it without calling a
model. We loop over the messages and ask for each summary:

```ruby
class MorningDigest
  include Journeys::Journey

  attr_reader :summaries

  def initialize(message_ids:) = @message_ids = message_ids

  stage def summarize = @summaries = @message_ids.map { need(:summary) }

  need(:summary) {|id| "summary of #{id}" }
end
```

Can you see the problem?

Our spec checks that every message got a summary:

```ruby
RSpec.describe MorningDigest, type: :journey do
  subject(:digest) { described_class.new(message_ids: [101, 102]) }

  it "summarizes each message" do
    provide(:summary) { "a summary" }
    digest = walk(:summarize)
    expect(digest.summaries.size).to eq(2)
  end
end
```

We run it:

```
Failures:

  1) MorningDigest summarizes each message
     Failure/Error: raise Complaint, message if mode == :raise

     Journeys::Journey::Diagnostics::Complaint:
       MorningDigest asked :summary twice in one attempt at :summarize — name each ask need(:summary, id), assign the first answer to a local, or declare it fresh: true for a read that must be live every time

       Stand-ins asked:
         (none)
       Seams crossed:
         [:embark] leg:embark (committed)
         [:summarize] need:summary (provided)
         [:summarize] need:summary (provided)
     # … (15 backtrace lines)
```

Both asks have the same address, bare `:summary`, so they are one question
asked twice. In production the default's `id` is `nil` for both, so neither
summary is about the message it sits beside. A spec that answers the name once
can't tell the two messages apart either.

Let's name each ask by the message it is about:

```ruby
stage def summarize = @summaries = @message_ids.map {|id| need(:summary, id) }
```

Now each message has its own address, `summary[101]` and `summary[102]`, and
the default gets its id. The spec answers each address on its own:

```ruby
it "summarizes each message" do
  provide(:summary, 101) { "first summary" }
  provide(:summary, 102) { "second summary" }
  digest = walk(:summarize)
  expect(digest.summaries).to eq(["first summary", "second summary"])
end
```

It passes. A retry of `summarize` is a new attempt, so it asks both addresses
again, and that is not a finding.

## An effect missing from the manifest

Let's say we're writing a checkout journey. It charges the card. Later we add a
receipt, and we write it straight into the stage:

```ruby
class OrderCheckout
  include Journeys::Journey

  def initialize(amount:) = @amount = amount

  stage def complete
    charge_card(amount: @amount)
    enact(:send_receipt, amount: @amount) { ReceiptMailer.deliver(amount: @amount) }
  end

  enact def charge_card!(amount:) = PaymentProcessor.charge(amount:)
end
```

Can you see the problem?

Our spec checks both effects:

```ruby
RSpec.describe OrderCheckout, type: :journey do
  subject(:order_checkout) { described_class.new(amount: 42) }

  it "charges the card and sends a receipt" do
    order_checkout = retrace(to: :complete)
    order_checkout.continue
    expect(order_checkout).to have_enacted(:charge_card).with(amount: 42)
    expect(order_checkout).to have_enacted(:send_receipt).with(amount: 42)
  end
end
```

We run it:

```
Failures:

  1) OrderCheckout charges the card and sends a receipt
     Failure/Error: raise Complaint, message if mode == :raise

     Journeys::Journey::Diagnostics::Complaint:
       OrderCheckout handed over :send_receipt, which its class never declares — a manifest is worth having only when it is complete

       Stand-ins asked:
         (none)
       Seams crossed:
         [:complete] enactment:charge_card (intercepted)
         [:complete] enactment:send_receipt (intercepted)
     # … (30 backtrace lines)
```

`charge_card` is declared on the class. `send_receipt` is not. A reader who
looks at the class's declarations to learn what this journey does to the world
would never see the receipt. Once a class declares any effect, the test holds
it to declaring all of them.

Let's declare the receipt next to the charge, and call the method the
declaration defines:

```ruby
class OrderCheckout
  include Journeys::Journey

  def initialize(amount:) = @amount = amount

  stage def complete
    charge_card(amount: @amount)
    send_receipt(amount: @amount)
  end

  enact def charge_card!(amount:) = PaymentProcessor.charge(amount:)
  enact def send_receipt!(amount:) = ReceiptMailer.deliver(amount:)
end
```

The spec passes as it stands. Calling `send_receipt` rather than
`enact(:send_receipt, …)` also means a typo in the name is a `NoMethodError`
([chapter 5](05-enactments.md)).

## A snapshot that doesn't come back the same

Let's say we're writing a journey that tracks a download. The class works in
whole percents, but we want the snapshot to store a fraction:

```ruby
class DownloadProgress
  include Journeys::Journey

  attr_reader :percent_complete

  snapshot percent_complete: {
    capture: ->(percent) { percent / 100.0 },
    restore: ->(fraction) { fraction }
  }

  def initialize = @percent_complete = 0

  stage def download = @percent_complete = 42
end
```

Can you see the problem?

Our spec walks the one stage and checks the number:

```ruby
RSpec.describe DownloadProgress, type: :journey do
  subject(:download_progress) { described_class.new }

  it "records how far the download got" do
    download_progress = retrace(to: :download)
    download_progress.continue
    expect(download_progress.percent_complete).to eq(42)
  end
end
```

We run it:

```
Failures:

  1) DownloadProgress records how far the download got
     Failure/Error: raise Complaint, message if mode == :raise

     Journeys::Journey::Diagnostics::Complaint:
       DownloadProgress does not round-trip through its own snapshot at :arrive — capture, restore, and re-capture should agree:
         {
           cursor: :arrive,
           log: [
             "embark",
             "download"
           ],
           error: nil,
           failed: false,
           members: {
       -     percent_complete: 0.42
       +     percent_complete: 0.0042
           },
           version: 1,
           enacted: #<Journeys::Journey::EnactedLedger:0x00007024c148a570 {
             @entries={}
           }>,
           wait: nil
         }

       Stand-ins asked:
         (none)
       Seams crossed:
         (none)
     # … (24 backtrace lines)
```

`capture` turns 42 into 0.42. `restore` hands 0.42 straight back, so a download
restored from its snapshot would think it was 0.42 percent done. Our own
assertion couldn't see that, because the object in memory was never restored.
Each time the journey comes to rest, the test captures a snapshot, restores
from it, and captures again. The two captures should match, and here 0.42 came
back as 0.0042.

`restore` has to undo what `capture` did:

```ruby
class DownloadProgress
  include Journeys::Journey

  attr_reader :percent_complete

  snapshot percent_complete: {
    capture: ->(percent) { percent / 100.0 },
    restore: ->(fraction) { (fraction * 100).round }
  }

  def initialize = @percent_complete = 0

  stage def download = @percent_complete = 42
end
```

The `restore:` line is the only change. The spec passes.

## A snapshot travelog that names the wrong member

Let's say we want to test that a welcome message gets delivered, without
composing it first. Here's the journey:

```ruby
class WelcomeSequence
  include Journeys::Journey

  snapshot :message

  def initialize(recipient:) = @recipient = recipient

  stage def compose = @message = need(:greeting) { "Welcome, #{@recipient}!" }
  stage def deliver = record_message(body: @message)

  enact def record_message!(body:) = Outbox.push(body)
end
```

A snapshot travelog ([chapter 16](16-testing.md)) starts the journey at
`:deliver` with the state we give it:

```ruby
RSpec.describe WelcomeSequence, type: :journey do
  subject(:welcome_sequence) { described_class.new(recipient: "Ada") }

  travelog :ready_to_deliver, at: :deliver, snapshot: { greeting: "Welcome back, Ada!" }

  it "delivers the composed greeting" do
    welcome_sequence = retrace(travelog: :ready_to_deliver)
    welcome_sequence.continue
    expect(welcome_sequence).to have_enacted(:record_message).with(body: "Welcome back, Ada!")
  end
end
```

Can you see the problem?

We run it:

```
Failures:

  1) WelcomeSequence retraces :ready_to_deliver to its end
     Failure/Error:
       raise ArgumentError,
             "#{journey_class} declares no snapshot member #{undeclared.first.inspect}; " \
             "it declares #{declared.inspect}"

     ArgumentError:
       WelcomeSequence declares no snapshot member :greeting; it declares [:message]

       Stand-ins asked:
         (none)
       Seams crossed:
         (none)
     # … (16 backtrace lines)

  2) WelcomeSequence delivers the composed greeting
     Failure/Error:
       raise ArgumentError,
             "#{journey_class} declares no snapshot member #{undeclared.first.inspect}; " \
             "it declares #{declared.inspect}"

     ArgumentError:
       WelcomeSequence declares no snapshot member :greeting; it declares [:message]

       Stand-ins asked:
         (none)
       Seams crossed:
         (none)
     # … (18 backtrace lines)
```

We used the need's name, `greeting`. The snapshot member is `message`. Had the
journey accepted `greeting:`, it would have started `:deliver` with `@message`
unset. The first failure is the example the test generates for each travelog,
which walks it to its end.

The fix is the key in the travelog:

```ruby
RSpec.describe WelcomeSequence, type: :journey do
  subject(:welcome_sequence) { described_class.new(recipient: "Ada") }

  travelog :ready_to_deliver, at: :deliver, snapshot: { message: "Welcome back, Ada!" }

  it "delivers the composed greeting" do
    welcome_sequence = retrace(travelog: :ready_to_deliver)
    welcome_sequence.continue
    expect(welcome_sequence).to have_enacted(:record_message).with(body: "Welcome back, Ada!")
  end
end
```

It passes.

## A stage name with a typo

Let's say we're writing a journey that processes an upload. It scans the file
for viruses, then makes a thumbnail:

```ruby
class UploadProcessing
  include Journeys::Journey

  def initialize(file:) = @file = file

  stage def scan_for_viruses = @clean = need(:scanner) { VirusScanner.new }.clean?(@file)
  stage def make_thumbnail = @thumbnail = need(:thumbnailer) { Thumbnailer.new }.call(@file)
end
```

Our spec checks that a clean scan moves on to the thumbnail:

```ruby
RSpec.describe UploadProcessing, type: :journey do
  subject(:upload_processing) { described_class.new(file: "cat.png") }

  provide(:scanner) { double("VirusScanner", clean?: true) }

  it "moves on to the thumbnail once the scan passes" do
    upload_processing = retrace(to: :scan_for_viruses)
    upload_processing.continue
    expect(upload_processing).to be_at(:make_thumbnails)
  end
end
```

Can you see the problem?

We run it:

```
Failures:

  1) UploadProcessing moves on to the thumbnail once the scan passes
     Failure/Error: raise StageError, "unknown stage #{sym.inspect} for #{self.class}" unless journey_known_stage?(sym)

     Journeys::Journey::StageError:
       unknown stage :make_thumbnails for UploadProcessing

       Stand-ins asked:
         (none)
       Seams crossed:
         [:scan_for_viruses] need:scanner (registry)
         [:scan_for_viruses] leg:scan_for_viruses (committed)
     # … (14 backtrace lines)
```

The stage is `make_thumbnail`, singular. `be_at` asks the journey
`at?(:make_thumbnails)`, and a name that isn't on the journey's list of stages
raises rather than answering `false`.

The fix is the name:

```ruby
RSpec.describe UploadProcessing, type: :journey do
  subject(:upload_processing) { described_class.new(file: "cat.png") }

  provide(:scanner) { double("VirusScanner", clean?: true) }

  it "moves on to the thumbnail once the scan passes" do
    upload_processing = retrace(to: :scan_for_viruses)
    upload_processing.continue
    expect(upload_processing).to be_at(:make_thumbnail)
  end
end
```

It passes.

## A destructive journey whose tests pass but never walk it

A podcast host's `AccountPurge` erases an account. It ends the subscription,
uninstalls the account's feed hooks, abandons its runs, deletes its notes,
listener feedback and run episodes, anonymizes its runs, feature usage,
subscription events, quota entries and cancellation cascades, and deletes its quota
account. Counting the framework's own `:embark` and `:arrive`, that's eleven stages.

The purge's spec file has a `type: :model` group that runs the purge for real against
the database. Next to it, a `type: :journey` group checks what the purge hands over:

```ruby
RSpec.describe Podhost::AccountPurge, type: :journey do
  subject(:seam_journey) { described_class.new(account_id: "seam_account") }

  let(:time_anonymized_at) { Time.utc(2026, 10, 20, 12) }
  let(:time_feature_usage_anonymized_at) { Time.utc(2026, 10, 20, 12, 1) }
  let(:time_subscription_anonymized_at) { Time.utc(2026, 10, 20, 12, 2) }
  let(:time_quota_anonymized_at) { Time.utc(2026, 10, 20, 12, 3) }
  let(:time_cascade_anonymized_at) { Time.utc(2026, 10, 20, 12, 4) }

  before do
    provide time_anonymized_at:, time_feature_usage_anonymized_at:, time_subscription_anonymized_at:,
            time_quota_anonymized_at:, time_cascade_anonymized_at:,
            subscription_event: Podhost::SubscriptionEvent.new(account_id: "seam_account", action: "cancelled")
  end

  it "anonymizes subscription events at their stamp" do
    seam_journey.traverse!
    expect(seam_journey).to have_enacted(:anonymize_subscription_events)
      .with(account_id: "seam_account", anonymized_at: time_subscription_anonymized_at)
  end

  it "anonymizes the account's quota entries at their stamp" do
    seam_journey.traverse!
    expect(seam_journey).to have_enacted(:anonymize_quota_entries)
      .with(account_id: "seam_account", anonymized_at: time_quota_anonymized_at)
  end

  # The quota account is per-account configuration rather than a metric, so it goes.
  it "deletes the quota account itself" do
    seam_journey.traverse!
    expect(seam_journey).to have_enacted(:delete_quota_account).with(account_id: "seam_account")
  end

  it "clears the show preferences as part of the cancellation cascade" do
    seam_journey.traverse!
    expect(seam_journey).to have_enacted(:clear_show_preferences)
  end
end
```

Four examples. They pass, and each one checks a real payload.

Can you see the problem?

Let's run the whole suite with the sweep in strict mode. The sweep compares
what every `type: :journey` example walked against every stage and effect each
journey declares ([chapter 16](16-testing.md#the-sweep)):

```
$ JOURNEY_SWEEP=strict bundle exec rspec
# … (21815 lines: the suite's own output)
# … (60 lines: the sweep's heading and its findings for other journeys)
Podhost::AccountPurge
  :embark                           no leg walked this stage
  :end_subscription                 no leg walked this stage
  :uninstall_feed_hooks             no leg walked this stage
  :abandon_runs                     no leg walked this stage
  :derived_data_deletion            no leg walked this stage
  :delete_run_episodes              no leg walked this stage
  :run_anonymization                no leg walked this stage
  :feature_usage_anonymization      no leg walked this stage
  :clear_show_preferences           no leg walked this stage
  :subscription_and_quota_disposal  no leg walked this stage
  :arrive                           no leg walked this stage
  :uninstall_feed_hooks             enactment :uninstall_feed_hooks never passed through
  :abandon_runs                     enactment :abandon_runs never passed through
  :delete_run_episodes              enactment :delete_run_episodes never passed through
  :clear_show_preferences           enactment :clear_show_preferences never passed through
  :derived_data_deletion            enactment :delete_listener_surveys never passed through
  :derived_data_deletion            enactment :delete_listener_feedback never passed through
  :derived_data_deletion            enactment :delete_note_sources never passed through
  :derived_data_deletion            enactment :delete_note_records never passed through
  :derived_data_deletion            enactment :delete_note_sweep_visits never passed through
  :run_anonymization                enactment :anonymize_episode_imports never passed through
  :run_anonymization                enactment :anonymize_feed_reconciliations never passed through
  :run_anonymization                enactment :anonymize_feed_reconciliation_summaries never passed through
  :run_anonymization                enactment :anonymize_transcription_requests never passed through
  :run_anonymization                enactment :anonymize_transcription_requests_naming_purged_runs never passed through
  :run_anonymization                enactment :delete_purged_run_episodes never passed through
  :feature_usage_anonymization      enactment :anonymize_feature_usage never passed through
  :subscription_and_quota_disposal  enactment :anonymize_subscription_events never passed through
  :subscription_and_quota_disposal  enactment :anonymize_quota_entries never passed through
  :subscription_and_quota_disposal  enactment :delete_quota_account never passed through
  :subscription_and_quota_disposal  enactment :end_cancellation_cascade never passed through
  :subscription_and_quota_disposal  enactment :anonymize_cancellation_cascades never passed through
  (whole)                           the :default walk did not reach its end
  :run_anonymization                reads :time_anonymized_at through :now's default, proven where :now is declared
  :feature_usage_anonymization      reads :time_feature_usage_anonymized_at through :now's default, proven where :now is declared
  :subscription_and_quota_disposal  reads :time_subscription_anonymized_at through :now's default, proven where :now is declared
  :subscription_and_quota_disposal  reads :time_quota_anonymized_at through :now's default, proven where :now is declared
  :subscription_and_quota_disposal  reads :time_cascade_anonymized_at through :now's default, proven where :now is declared
# … (650 lines: findings for other journeys and a spec skeleton per finding)

An error occurred in an `after(:suite)` hook.
Failure/Error: raise sweep.tally

RuntimeError:
  33 stages, 62 edges, 1 walk unaccounted for.
# ./lib/journeys/rspec/journey_sweep.rb:213:in `enforce'
# ./lib/journeys/rspec/journey_sweep.rb:138:in `finish'
# ./lib/journeys/rspec/journey_sweep.rb:231:in `block (2 levels) in <top (required)>'

Finished in 5 minutes 56 seconds (files took 7.22 seconds to load)
14739 examples, 0 failures, 5 pending, 1 error occurred outside of examples
```

Every example passed, and every stage of the purge reads `no leg walked this
stage`. A bare `traverse!` runs the journey, but it records no legs. A leg is
recorded for every stage a scout runs isolated, and a `retrace`'s replay is isolated
unless it says `integrated: true`; this group never built a scout at all. So the
group meant to check the account-erasure path stage by stage never checked a
single stage.

Let's give each stage with logic of its own an example that claims what it did:
a `retrace` to the stage, a `continue`, and an assertion on what the stage
enacted or excursed. The spec for the purge's sibling class already has
this shape. `:embark` gets no
example: the replay that reaches `:end_subscription`, the first stage with logic
of its own, already credits it with a leg. `:arrive` gets one: it is the one
example that concludes `:arrive`, and it claims the purge finishes.

A scout also lets the travelog can the `SubscriptionCancellation` excursion that
`:end_subscription` drives. Only that child reads `:subscription_event`, so the
provision goes: proving the cancellation is the cancellation's own spec's job. The
stamps become group-level `provide` blocks, which define the `let` each example
reads, and they stay distinct, so a stage reading another stage's stamp fails its
`.with`. Here is the group after the rewrite; the file's `require` lines and its
`type: :model` group stay as they were:

```ruby
RSpec.describe Podhost::AccountPurge, type: :journey do
  subject(:account_purge) do
    described_class.new(account_id: "seam_account", preference_store:, feed_hooks:)
  end

  let(:preference_store) { Podhost::Fakes::PreferenceStore.new(account_id: "seam_account") }
  let(:feed_hooks) { Podhost::Fakes::FeedHooksAdapter.new }

  # Distinct, so a stage reading another's stamp fails its `.with`.
  provide(:time_anonymized_at) { Time.utc(2026, 10, 20, 12) }
  provide(:time_feature_usage_anonymized_at) { Time.utc(2026, 10, 20, 12, 1) }
  provide(:time_subscription_anonymized_at) { Time.utc(2026, 10, 20, 12, 2) }
  provide(:time_quota_anonymized_at) { Time.utc(2026, 10, 20, 12, 3) }
  provide(:time_cascade_anonymized_at) { Time.utc(2026, 10, 20, 12, 4) }

  travelog :default do
    current_scout.can(:subscription_cancellation) { :canned }
    traverse
  end

  it "ends the subscription" do
    account_purge = retrace(to: :end_subscription)
    account_purge.continue
    expect(account_purge).to have_excursed(:subscription_cancellation).including(within_purge: true)
  end

  it "uninstalls the account's feed hooks" do
    account_purge = retrace(to: :uninstall_feed_hooks)
    account_purge.continue
    expect(account_purge).to have_enacted(:uninstall_feed_hooks).with(account_id: "seam_account")
  end

  it "abandons in-flight runs" do
    account_purge = retrace(to: :abandon_runs)
    account_purge.continue
    expect(account_purge).to have_enacted(:abandon_runs).with(account_id: "seam_account")
  end

  it "deletes derived data" do
    account_purge = retrace(to: :derived_data_deletion)
    account_purge.continue
    expect(account_purge).to have_enacted(:delete_note_records).with(account_id: "seam_account")
  end

  it "deletes run episodes" do
    account_purge = retrace(to: :delete_run_episodes)
    account_purge.continue
    expect(account_purge).to have_enacted(:delete_run_episodes).with(account_id: "seam_account")
  end

  it "anonymizes runs" do
    account_purge = retrace(to: :run_anonymization)
    account_purge.continue
    expect(account_purge).to have_enacted(:anonymize_episode_imports)
      .with(account_id: "seam_account", anonymized_at: time_anonymized_at)
  end

  it "anonymizes feature usage" do
    account_purge = retrace(to: :feature_usage_anonymization)
    account_purge.continue
    expect(account_purge).to have_enacted(:anonymize_feature_usage)
      .with(account_id: "seam_account", anonymized_at: time_feature_usage_anonymized_at)
  end

  it "clears the show preferences" do
    account_purge = retrace(to: :clear_show_preferences)
    account_purge.continue
    expect(account_purge).to have_enacted(:clear_show_preferences)
  end

  it "anonymizes subscription, quota and cascades, and deletes the quota account" do
    account_purge = retrace(to: :subscription_and_quota_disposal)
    account_purge.continue
    expect(account_purge).to have_enacted(:anonymize_subscription_events)
      .with(account_id: "seam_account", anonymized_at: time_subscription_anonymized_at)
    expect(account_purge).to have_enacted(:anonymize_quota_entries)
      .with(account_id: "seam_account", anonymized_at: time_quota_anonymized_at)
    expect(account_purge).to have_enacted(:delete_quota_account).with(account_id: "seam_account")
    expect(account_purge).to have_enacted(:anonymize_cancellation_cascades)
      .with(owner: "seam_account", at: time_cascade_anonymized_at)
  end

  it "arrives" do
    account_purge = retrace(to: :arrive)
    account_purge.continue
    expect(account_purge).to be_finished
  end
end
```

Each of the four assertions stays, on its own stage. A scout starts isolated
([ADR-0030](../adr/0030-a-scout-starts-isolated.md)), so a retrace to `:arrive`
intercepts every deletion before it without the travelog having to say so.

We run the file. Every example passes, and the report's block for the purge is
now this:

```
Podhost::AccountPurge
  :uninstall_feed_hooks             enactment :uninstall_feed_hooks never passed through
  :abandon_runs                     enactment :abandon_runs never passed through
  :delete_run_episodes              enactment :delete_run_episodes never passed through
  :clear_show_preferences           enactment :clear_show_preferences never passed through
  :derived_data_deletion            enactment :delete_listener_surveys never passed through
  :derived_data_deletion            enactment :delete_listener_feedback never passed through
  :derived_data_deletion            enactment :delete_note_sources never passed through
  :derived_data_deletion            enactment :delete_note_records never passed through
  :derived_data_deletion            enactment :delete_note_sweep_visits never passed through
  :run_anonymization                enactment :anonymize_episode_imports never passed through
  :run_anonymization                enactment :anonymize_feed_reconciliations never passed through
  :run_anonymization                enactment :anonymize_feed_reconciliation_summaries never passed through
  :run_anonymization                enactment :anonymize_transcription_requests never passed through
  :run_anonymization                enactment :anonymize_transcription_requests_naming_purged_runs never passed through
  :run_anonymization                enactment :delete_purged_run_episodes never passed through
  :feature_usage_anonymization      enactment :anonymize_feature_usage never passed through
  :subscription_and_quota_disposal  enactment :anonymize_subscription_events never passed through
  :subscription_and_quota_disposal  enactment :anonymize_quota_entries never passed through
  :subscription_and_quota_disposal  enactment :delete_quota_account never passed through
  :subscription_and_quota_disposal  enactment :end_cancellation_cascade never passed through
  :subscription_and_quota_disposal  enactment :anonymize_cancellation_cascades never passed through
  :run_anonymization                reads :time_anonymized_at through :now's default, proven where :now is declared
  :feature_usage_anonymization      reads :time_feature_usage_anonymized_at through :now's default, proven where :now is declared
  :subscription_and_quota_disposal  reads :time_subscription_anonymized_at through :now's default, proven where :now is declared
  :subscription_and_quota_disposal  reads :time_quota_anonymized_at through :now's default, proven where :now is declared
  :subscription_and_quota_disposal  reads :time_cascade_anonymized_at through :now's default, proven where :now is declared
```

Every stage has a leg, and the `:default` walk reaches its end. What remains is
every seam no example let through, and five lines of inventory. Each stamp is
declared `default_of: :now`, so it has no block of its own to prove. The sweep
credits its read to `:now`'s block, which `Podhost::Journeying` declares and
its own spec proves, and lists the read as `shared_default`, which strict mode
never counts ([chapter 16](16-testing.md#the-sweep)). The stamps need no
`passthrough` example.

An effect does. A `passthrough` leg lets its real code run, which is worth doing
where that code goes through a fake a spec can stand up:

```ruby
describe "uninstalling feed hooks" do
  passthrough :uninstall_feed_hooks do
    it "removes the hooks for real, against the fake hook store" do
      feed_hooks.install_hook(account_id: "seam_account", kind: "websub",
                              url: "https://hub.example.com/seam")
      account_purge = retrace(to: :uninstall_feed_hooks)
      account_purge.continue
      expect(feed_hooks.hooks_for(account_id: "seam_account")).to be_empty
    end
  end
end
```

The file opens `clear_show_preferences` and `delete_note_records` the same way,
as the sibling class's spec does. The block for the file
as it stands:

```
Podhost::AccountPurge
  :abandon_runs                     enactment :abandon_runs never passed through
  :delete_run_episodes              enactment :delete_run_episodes never passed through
  :derived_data_deletion            enactment :delete_listener_surveys never passed through
  :derived_data_deletion            enactment :delete_listener_feedback never passed through
  :derived_data_deletion            enactment :delete_note_sources never passed through
  :derived_data_deletion            enactment :delete_note_sweep_visits never passed through
  :run_anonymization                enactment :anonymize_episode_imports never passed through
  :run_anonymization                enactment :anonymize_feed_reconciliations never passed through
  :run_anonymization                enactment :anonymize_feed_reconciliation_summaries never passed through
  :run_anonymization                enactment :anonymize_transcription_requests never passed through
  :run_anonymization                enactment :anonymize_transcription_requests_naming_purged_runs never passed through
  :run_anonymization                enactment :delete_purged_run_episodes never passed through
  :feature_usage_anonymization      enactment :anonymize_feature_usage never passed through
  :subscription_and_quota_disposal  enactment :anonymize_subscription_events never passed through
  :subscription_and_quota_disposal  enactment :anonymize_quota_entries never passed through
  :subscription_and_quota_disposal  enactment :delete_quota_account never passed through
  :subscription_and_quota_disposal  enactment :end_cancellation_cascade never passed through
  :subscription_and_quota_disposal  enactment :anonymize_cancellation_cascades never passed through
  :run_anonymization                reads :time_anonymized_at through :now's default, proven where :now is declared
  :feature_usage_anonymization      reads :time_feature_usage_anonymized_at through :now's default, proven where :now is declared
  :subscription_and_quota_disposal  reads :time_subscription_anonymized_at through :now's default, proven where :now is declared
  :subscription_and_quota_disposal  reads :time_quota_anonymized_at through :now's default, proven where :now is declared
  :subscription_and_quota_disposal  reads :time_cascade_anonymized_at through :now's default, proven where :now is declared
```

The enactment lines that remain name effects that no `type: :journey` example
lets run for real. They write to the database directly, with nothing a spec can
swap in, and the `type: :model` group in the same file runs them for real.
Strict mode still counts them; a `passthrough` leg for an effect clears its line
([chapter 16](16-testing.md)).

## Where these checks stop

- **`have_posted_mail` sees only the class of mail a stage posted.** The
  courier's `:mail_posted` event carries the recipient and the mail's class,
  not the mail. A Class matcher still matches by ancestry, but a lambda or
  archetype that reads the mail's fields is tested against the class alone.
  Mail the example posted through the bench's own `post` keeps the mail
  itself.
- **The sweep fails a build only under `JOURNEY_SWEEP=strict`, and only on a
  whole, unfiltered run.** A host's CI runs its whole suite with the
  flag set. On a run of one file or one tag, strict mode prints
  `partial run; sweep not enforced` and fails nothing.
- **A bare `retrace`, target or none, is isolated the whole way through.**
  A scout starts isolated ([ADR-0030](../adr/0030-a-scout-starts-isolated.md)).
  Proving the whole pipeline stands up against real collaborators, end to end,
  needs `retrace(integrated: true)` said explicitly; a retrace with a target is
  isolated on the way there too, so the purge's travelog above needs nothing beyond
  `traverse` to keep every stage but the one under test intercepted.
