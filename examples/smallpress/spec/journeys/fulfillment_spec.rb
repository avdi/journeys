RSpec.describe Fulfillment, type: :journey do
  provide(:order) { create_order(total_cents: 1600) }
  provide(:line_item) { order.line_items.sole }
  provide(:poll_interval) { 30 }
  provide(:weight_on_the_scale) { order.weight_grams }
  given { { order_id: order.id } }

  let(:requested_at) { Time.utc(2026, 3, 1, 9, 0) }
  let(:job_id) { "pj_123" }
  let(:purchased_label) { ShippingCarrier::PurchasedLabel.new(id: "lbl_123", tracking_number: "1ZTRACK") }
  let(:shipped_at) { Time.utc(2026, 3, 1, 9, 30) }

  travelog :default do
    traverse to: :print
    provide submit_print_job: :submitted, print_job_id: job_id, time_print_requested: requested_at
    continue
    checkpoint :waiting_for_the_printer
    elapse 30
    provide print_status: :done
    traverse to: :ship
    provide buy_label: :bought, bought_label: purchased_label, time_shipped: shipped_at
    traverse
  end

  describe "printing" do
    it "detaches a print run for the order's title, and waits while the print run waits" do
      run = retrace(to: :waiting_for_the_printer)

      expect(run).to be_waiting
      expect(run).to be_at_print
      expect(run).to have_enacted(:submit_print_job)
      expect(run.waiting_on.wake_at).to eq(clock.now + 30)
    end

    it "moves on to the check of the parcel when the print run finishes" do
      retrace(to: :waiting_for_the_printer)
      elapse 30
      provide print_status: :done

      continue(expect: :check_quality)
    end

    it "records the vendor that printed the order" do
      run = retrace(to: :ship)

      expect(run).to have_enacted(:record_printing).with(order_id: order.id, line_item_id: line_item.id, vendor: "staple-and-fold")
    end

    it "turns to the second vendor when the first rejects the job" do
      retrace(to: :print)
      fail_at(:submit_print_job, with: PrintVendor::Rejected, once: true)

      run = continue(expect: :print)

      expect(run).not_to have_enacted(:start_cancellation)
    end

    it "says that it sent the title elsewhere" do
      retrace(to: :print)
      fail_at(:submit_print_job, with: PrintVendor::Rejected, once: true)

      emitted = hearing_telemetry { continue(expect: :print) }

      expect(emitted.map(&:name)).to eq([ "print.sent_elsewhere" ])
      expect(emitted.sole.attributes).to include(
        journey: "Fulfillment", line_item_id: line_item.id, from: "staple-and-fold", to: "perfect-bound-press"
      )
    end

    it "prints at the second vendor, and records that it did" do
      retrace(to: :print)
      fail_at(:submit_print_job, with: PrintVendor::Rejected, once: true)
      provide submit_print_job: :submitted, print_job_id: job_id, time_print_requested: requested_at, print_status: :done
      continue(expect: :print)

      continue(expect: be_waiting)
      elapse 30
      run = continue(expect: :check_quality)

      expect(run).to have_enacted(:record_printing).with(order_id: order.id, line_item_id: line_item.id, vendor: "perfect-bound-press")
    end

    it "fails for the print run's reason, and starts a cancellation, when the second vendor rejects the job too" do
      retrace(to: :print)
      provide(:submit_print_job) { raise PrintVendor::Rejected }
      continue(expect: :print)

      run = continue(expect: be_failed)

      expect(run.error).to eq(:print_rejected)
      expect(run).to have_enacted(:start_cancellation).with(order_id: order.id)
    end

    it "does not turn to the second vendor when the first is overdue" do
      retrace(to: :waiting_for_the_printer)
      elapse 30
      provide(:print_status) { :printing }
      provide(:time_print_checked) { requested_at + 2.hours + 1.second }

      run = continue(expect: be_failed)

      expect(run.error).to eq(:print_overdue)
      expect(run).to have_enacted(:start_cancellation).with(order_id: order.id)
    end

    it "snags twice while the first vendor is down, then turns to the second" do
      retrace(to: :print)
      fail_at(:submit_print_job, with: PrintVendor::Unavailable)

      2.times { continue(expect: be_snagged) }

      continue(expect: :print)
    end

    it "stays with the first vendor when it goes down after taking the job" do
      retrace(to: :waiting_for_the_printer)
      elapse 30
      fail_at(:print_status, with: PrintVendor::Unavailable)

      3.times do
        continue(expect: be_snagged)
        continue(expect: be_waiting)
        elapse 30
      end
    end

    context "with two titles" do
      provide(:order) { create_order_of(create_zine, create_zine(title: "Night Bus")) }

      let(:moss_atlas) { order.line_items.first }
      let(:night_bus) { order.line_items.last }

      before do
        [ moss_atlas, night_bus ].each do |item|
          provide(:line_item, item.id) { item }
          provide(:print_job_id, item.reference) { "pj_#{item.id}" }
        end
        provide submit_print_job: :submitted, time_print_requested: requested_at
      end

      def status(item, answer) = provide(:print_status, "pj_#{item.id}") { answer }

      def submission_of(item)
        { line_item_id: item.id, order_reference: order.reference, items: [ item.print_item ], idempotency_key: item.reference }
      end

      it "detaches a print run for each title, and waits once for both" do
        retrace(to: :print)

        run = continue(expect: be_waiting)

        expect(run).to have_enacted(:submit_print_job).with(**submission_of(moss_atlas))
        expect(run).to have_enacted(:submit_print_job).with(**submission_of(night_bus))
        expect(run.waiting_on.wake_at).to eq(clock.now + 30)
      end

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

      it "records a vendor for each title when both are printed" do
        retrace(to: :print)
        continue(expect: be_waiting)
        elapse 30
        status(moss_atlas, :done)
        status(night_bus, :done)

        run = continue(expect: :check_quality)

        expect(run).to have_enacted(:record_printing).with(order_id: order.id, line_item_id: moss_atlas.id, vendor: "staple-and-fold")
        expect(run).to have_enacted(:record_printing).with(order_id: order.id, line_item_id: night_bus.id, vendor: "staple-and-fold")
      end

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

      it "sends a rejected title to the second vendor, and keeps the title that printed" do
        retrace(to: :print)
        continue(expect: be_waiting)
        elapse 30
        status(moss_atlas, :done)
        status(night_bus, :rejected)
        continue(expect: :print)

        continue(expect: be_waiting)
        elapse 30
        status(night_bus, :done)
        run = continue(expect: :check_quality)

        expect(run).to have_enacted(:record_printing).with(order_id: order.id, line_item_id: moss_atlas.id, vendor: "staple-and-fold")
        expect(run).to have_enacted(:record_printing).with(order_id: order.id, line_item_id: night_bus.id, vendor: "perfect-bound-press")
        expect(run).not_to have_enacted(:start_cancellation)
      end
    end
  end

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

    it "buys the label for the weight on the scale" do
      provide weight_on_the_scale: 102, buy_label: :bought, bought_label: purchased_label, time_shipped: shipped_at

      run = walk(:ship)

      expect(run).to have_enacted(:buy_label).including(weight_grams: 102)
    end
  end

  it "buys a label addressed to the customer, under the order's reference" do
    provide buy_label: :bought, bought_label: purchased_label, time_shipped: shipped_at

    run = walk(:ship, expect: :send_shipping_notice)

    expect(run).to have_enacted(:buy_label).with(
      order_id: order.id, to: order.customer.shipping_address, weight_grams: 96, idempotency_key: order.reference
    )
  end

  it "files the label and its tracking number on the order" do
    provide buy_label: :bought, bought_label: purchased_label, time_shipped: shipped_at

    run = walk(:ship, expect: :send_shipping_notice)

    expect(run).to have_enacted(:record_shipment)
      .with(order_id: order.id, label_id: "lbl_123", tracking_number: "1ZTRACK", shipped_at: shipped_at)
  end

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

  it "tells the customer once the order has shipped" do
    run = retrace

    expect(run).to be_succeeded
    expect(run).to have_enacted(:send_shipping_notice).with(order_id: order.id)
  end

  it "has told the customer nothing before the label is bought" do
    run = retrace(to: :ship)

    expect(run).not_to have_enacted(:send_shipping_notice)
  end

  passthrough :order do
    accompany(:orders) { Order }

    it "reads the order by its id, to ship it" do
      provide buy_label: :bought, bought_label: purchased_label, time_shipped: shipped_at

      run = walk(:ship)

      expect(run).to have_enacted(:buy_label).with(
        order_id: order.id, to: order.customer.shipping_address, weight_grams: 96, idempotency_key: order.reference
      )
    end
  end

  passthrough :weight_on_the_scale do
    accompany(:scale) { PackingScale }

    it "weighs the parcel at the packing desk" do
      PackingScale.simulate_missing_copy

      run = walk(:check_quality, expect: be_failed)

      expect(run.error).to eq(:parcel_short)
    end
  end

  passthrough enact: :submit_print_job do
    accompany(:print_vendor) { PrintVendor }

    it "submits one job when the process dies before the print run has parked" do
      provide print_job_id: job_id, time_print_requested: requested_at
      retrace(to: :print)

      crash_in(:print, after: :submit_print_job).resume.continue

      expect(PrintVendor::Job.count).to eq(1)
    end
  end

  it "launches a cancellation of the order when both vendors reject the job", passthrough: :start_cancellation do
    accompany(:cancellations) { Cancellation }
    retrace(to: :print)
    provide(:submit_print_job) { raise PrintVendor::Rejected }
    continue(expect: :print)

    continue(expect: be_failed)

    expect(Journeys::JourneyJob).to have_been_enqueued.with("Cancellation", Cancellation.for_order(order).id)
  end

  passthrough :record_printing do
    accompany(:orders) { Order }

    it "records which vendor printed the order" do
      retrace(to: :ship)

      expect(line_item.reload.print_vendor).to eq("staple-and-fold")
    end
  end

  passthrough enact: :buy_label do
    accompany(:carrier) { ShippingCarrier }

    it "buys one label when recording the shipment raises" do
      provide bought_label: purchased_label, time_shipped: shipped_at
      retrace(to: :ship)
      fail_at(:record_shipment, with: ActiveRecord::ConnectionTimeoutError, once: true)

      continue(expect: be_snagged)
      run = continue(expect: :send_shipping_notice)

      expect(run).to have_enacted(:buy_label).exactly(2).times
      expect(ShippingCarrier::Label.count).to eq(1)
    end

    it "buys one label when the carrier sells it and its answer is lost" do
      provide bought_label: purchased_label, time_shipped: shipped_at
      retrace(to: :ship)
      fail_at(:buy_label, with: Timeout::Error, once: true, after_effect: true)

      continue(expect: be_snagged)
      run = continue(expect: :send_shipping_notice)

      expect(run).to have_enacted(:buy_label).exactly(2).times
      expect(ShippingCarrier::Label.count).to eq(1)
    end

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
  end

  passthrough :record_shipment do
    accompany(:orders) { Order }

    it "files the shipment on the order" do
      provide buy_label: :bought, bought_label: purchased_label, time_shipped: shipped_at

      walk(:ship)

      expect(order.reload).to have_attributes(label_id: "lbl_123", tracking_number: "1ZTRACK", shipped_at: shipped_at)
    end
  end

  passthrough :time_shipped do
    it "files the shipment under the time it shipped" do
      retrace(to: :ship)
      provide buy_label: :bought, bought_label: purchased_label

      run = continue

      expect(run).to have_enacted(:record_shipment).with(order_id: order.id, label_id: "lbl_123", tracking_number: "1ZTRACK", shipped_at: be_within(1.minute).of(Time.current))
    end
  end

  passthrough :send_shipping_notice do
    accompany(:orders) { Order }
    accompany(:mailer) { OrderMailer }

    it "emails the shipping notice" do
      expect { walk(:send_shipping_notice) }.to have_enqueued_mail(OrderMailer, :shipped).with(order)
    end
  end
end

RSpec.describe Fulfillment, type: :model do
  let(:zine) { create_zine }
  let(:order) { create_order(zine: zine, total_cents: 1600) }

  def held_print_runs
    JSON.parse(row.print_runs)
  end

  def launch
    Fulfillment.new(order_id: order.id).tap(&:launch)
  end

  def stored_run
    Fulfillment.for_order(order)
  end

  def row
    Fulfillment::Record.find_by!(order_id: order.id)
  end

  it "submits the print job, and waits for the printer" do
    freeze_time do
      run = launch

      work_off_due_jobs

      expect(stored_run).to be_waiting
      expect(stored_run).to be_at_print
      expect(row.wake_at).to eq(30.seconds.from_now)
      expect(held_print_runs.sole).to include("cursor" => "await_print", "members" => include("job_id" => PrintVendor::Job.sole.reference))
      expect(Journeys::JourneyJob).to have_been_enqueued.with("Fulfillment", run.id).at(30.seconds.from_now)
    end
  end

  it "asks the vendor every 30 seconds, about the same job, until it is done" do
    launch
    work_off_due_jobs

    3.times do
      travel 31.seconds
      work_off_due_jobs
      expect(stored_run).to be_waiting
    end

    travel PrintVendor.turnaround
    work_off_due_jobs

    expect(stored_run).to be_succeeded
    expect(PrintVendor::Job.count).to eq(1)
    expect(row.print_runs).to be_nil
  end

  it "holds its print run across wakes, each in a run loaded afresh" do
    run = launch
    work_off_due_jobs

    3.times do
      travel 31.seconds
      reloaded = Fulfillment.find(run.id).traverse(wait: false)
      expect(reloaded).to be_waiting
      expect(held_print_runs.sole.fetch("log")).to include("submit")
    end

    travel PrintVendor.turnaround
    expect(Fulfillment.find(run.id).traverse(wait: false)).to be_succeeded
    expect(PrintVendor::Job.count).to eq(1)
  end

  it "ships a printed order and tells the customer" do
    launch
    work_off_due_jobs
    travel PrintVendor.turnaround + 1.minute

    work_off_due_jobs

    label = ShippingCarrier::Label.sole
    expect(order.reload).to have_attributes(label_id: label.reference, tracking_number: label.tracking_number)
    expect(ActionMailer::Base.deliveries.last.subject).to eq("Your order #{order.reference} is on its way")
    expect(stored_run.enacted?(:send_shipping_notice, order_id: order.id)).to be(true)
  end

  context "when the carrier limits its rate" do
    before do
      launch
      work_off_due_jobs
      travel PrintVendor.turnaround + 1.minute
    end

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
  end

  context "when the store refuses a write" do
    before do
      launch
      work_off_due_jobs
      travel PrintVendor.turnaround + 1.minute
    end

    def shipping_notices = ActionMailer::Base.deliveries.count { |mail| mail.subject.end_with?("is on its way") }

    it "buys one label when the write that follows the shipment is refused" do
      refuse_write(Fulfillment, at: :ship, into: :send_shipping_notice, with: ActiveRecord::ConnectionFailed, once: true)

      perform_enqueued_jobs(at: Time.current)
      expect(stored_run).to be_at_ship
      expect(order.reload.tracking_number).to be_present

      perform_enqueued_jobs
      expect(stored_run).to be_succeeded
      expect(ShippingCarrier::Label.count).to eq(1)
    end

    it "tells the customer once when the write that ends the run is refused" do
      refusal = refuse_ending(Fulfillment, with: ActiveRecord::ConnectionFailed, once: true)

      perform_enqueued_jobs(at: Time.current)
      expect(refusal.refusals.sole).to have_attributes(write: :ending, stage: :arrive)
      expect(row).to have_attributes(stage: "arrive", ended_at: nil)

      perform_enqueued_jobs
      expect(stored_run).to be_succeeded
      expect(shipping_notices).to eq(1)
    end
  end

  it "can be cancelled from the moment it is launched, until it is over" do
    run = launch
    expect(run).to be_cancellable

    work_off_due_jobs
    expect(stored_run).to be_cancellable

    travel PrintVendor.turnaround + 1.minute
    work_off_due_jobs
    expect(stored_run).not_to be_cancellable
  end

  it "is found again by its order" do
    run = launch

    expect(stored_run).to eq(run)
    expect(Fulfillment.for_order(create_order)).to be_nil
  end

  context "when the first vendor rejects the job" do
    let(:zine) { create_zine(title: "Misprint", page_count: 10) }

    it "sends the job to the second vendor, and waits for it" do
      launch

      work_off_due_jobs

      expect(stored_run).to be_waiting
      expect(stored_run).to be_at_print
      expect(PrintVendor.jobs.count).to eq(0)
      expect(PerfectBoundPress.jobs.count).to eq(1)
      expect(enqueued_jobs.map { |job| job["arguments"].first }).to eq([ "Fulfillment" ])
    end

    it "holds its second print run across wakes, each in a run loaded afresh, and ships" do
      run = launch
      work_off_due_jobs

      travel 31.seconds
      expect(Fulfillment.find(run.id).traverse(wait: false)).to be_waiting
      expect(held_print_runs.sole).to include("cursor" => "await_print", "members" => include("vendor" => "perfect-bound-press"))

      travel PrintVendor.turnaround
      expect(Fulfillment.find(run.id).traverse(wait: false)).to be_succeeded
      expect(PerfectBoundPress.jobs.count).to eq(1)
      expect(order.line_items.reload.sole.print_vendor).to eq("perfect-bound-press")
    end
  end

  context "when both vendors reject the job" do
    let(:zine) { create_zine(title: "Errata Slip", page_count: 7) }

    it "ends failed, and starts a cancellation" do
      launch

      perform_enqueued_jobs

      expect(stored_run).to be_failed
      expect(stored_run.error).to eq(:print_rejected)
      expect(Journeys::JourneyJob).to have_been_enqueued.with("Cancellation", Cancellation.for_order(order).id)
    end
  end

  context "when the first vendor rejects the job after taking it" do
    it "sends the job to the second vendor at the next poll" do
      launch
      work_off_due_jobs
      PrintVendor.reject(PrintVendor.jobs.sole.reference)

      travel 31.seconds
      work_off_due_jobs

      expect(stored_run).to be_waiting
      expect(stored_run).to be_at_print
      expect(PerfectBoundPress.jobs.count).to eq(1)
    end
  end

  context "when the first vendor stays down" do
    it "snags twice, each time in a run loaded afresh, then sends the job to the second vendor" do
      PrintVendor.simulate_outage(calls: 5)
      launch

      2.times do
        perform_enqueued_jobs
        expect(stored_run).to be_snagged
        expect(stored_run).to be_at_print
      end

      perform_enqueued_jobs
      expect(stored_run).to be_waiting
      expect(stored_run).to be_at_print
      expect(row.print_outages).to eq("3")
      expect(PrintVendor.jobs.count).to eq(0)
      expect(PerfectBoundPress.jobs.count).to eq(1)
    end
  end

  context "with three titles, one of which the first vendor rejects" do
    let(:order) { create_order_of(create_zine, create_zine(title: "Misprint", page_count: 10), create_zine(title: "Night Bus", page_count: 40)) }

    def wake
      Fulfillment.find(stored_run.id).traverse(wait: false)
    end

    it "submits a job for each title the vendor takes, in one job of its own, and parks once" do
      launch

      work_off_due_jobs

      expect(stored_run).to be_waiting
      expect(PrintVendor.jobs.pluck(:order_reference)).to eq([ order.reference, order.reference ])
      expect(held_print_runs.map { |held| [ held["cursor"], held["failed"] ] })
        .to eq([ [ "await_print", false ], [ "submit", true ], [ "await_print", false ] ])
      expect(enqueued_jobs.map { |job| job["arguments"] }).to eq([ [ "Fulfillment", stored_run.id ] ])
    end

    it "holds the refusal, with its reason, until the other titles are printed" do
      launch
      work_off_due_jobs

      travel 31.seconds
      expect(wake).to be_waiting

      expect(PerfectBoundPress.jobs.count).to eq(0)
      expect(Fulfillment.find(stored_run.id).instance_variable_get(:@print_runs).map(&:error)).to eq([ nil, :print_rejected, nil ])
    end

    it "sends the rejected title to the second vendor, keeps the two that printed, and ships all three" do
      launch
      work_off_due_jobs

      travel PrintVendor.turnaround + 1.second
      expect(wake).to be_waiting
      expect(order.line_items.reload.map(&:print_vendor)).to eq([ "staple-and-fold", nil, "staple-and-fold" ])
      expect(JSON.parse(row.print_tally)).to include("cursor" => "hear", "members" => include("awaited" => 1))
      expect(held_print_runs.map { |held| [ held["cursor"], held.dig("members", "vendor") ] })
        .to eq([ [ "finished", "staple-and-fold" ], [ "await_print", "perfect-bound-press" ], [ "finished", "staple-and-fold" ] ])

      travel PrintVendor.turnaround + 1.second
      expect(wake).to be_succeeded

      expect(order.line_items.reload.map(&:print_vendor)).to eq(%w[staple-and-fold perfect-bound-press staple-and-fold])
      expect(PrintVendor.jobs.count).to eq(2)
      expect(PerfectBoundPress.jobs.count).to eq(1)
      expect(ShippingCarrier::Label.count).to eq(1)
    end
  end

  context "with five titles, driven to its end in one process" do
    let(:order) { create_order_of(*[ "Moss Atlas", "Night Bus", "Soup", "Tide Tables", "Borrowed Tools" ].map { |title| create_zine(title:) }) }
    let(:poll_interval) { 0.2.seconds }
    let(:fiber_outfit) { Journeys::Journey.fiber_outfit }

    around do |example|
      settings = Rails.configuration.x
      standing = [ settings.print_run.poll_interval, settings.print_vendor.turnaround ]
      settings.print_run.poll_interval = poll_interval
      settings.print_vendor.turnaround = poll_interval / 2
      example.run
    ensure
      settings.print_run.poll_interval, settings.print_vendor.turnaround = standing
    end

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
  end

  context "when a title is printed and recording it fails" do
    let(:order) { create_order_of(create_zine, create_zine(title: "Night Bus")) }

    before do
      launch
      work_off_due_jobs
      travel PrintVendor.turnaround + 1.second
      failures = [ ActiveRecord::StatementInvalid ]
      allow_any_instance_of(Order).to receive(:record_printing).and_wrap_original do |record_printing, *arguments|
        failures.empty? ? record_printing.call(*arguments) : raise(failures.shift)
      end
    end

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
  end

  context "when the vendor is unavailable" do
    it "snags, is retried, and submits one job" do
      PrintVendor.simulate_outage(calls: 1)
      launch

      perform_enqueued_jobs
      expect(stored_run).to be_snagged
      expect(stored_run).to be_at_print

      perform_enqueued_jobs
      expect(stored_run).to be_waiting
      expect(PrintVendor::Job.count).to eq(1)
    end
  end
end
