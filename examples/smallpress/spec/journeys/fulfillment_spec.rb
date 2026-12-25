RSpec.describe Fulfillment, type: :journey do
  provide(:order) { create_order(total_cents: 1600) }
  given { { order_id: order.id } }

  let(:requested_at) { Time.utc(2026, 3, 1, 9, 0) }
  let(:job_id) { "pj_123" }
  let(:print_items) { [ { title: "Moss Atlas", page_count: 24, quantity: 2 } ] }
  let(:purchased_label) { ShippingCarrier::PurchasedLabel.new(id: "lbl_123", tracking_number: "1ZTRACK") }
  let(:shipped_at) { Time.utc(2026, 3, 1, 9, 30) }

  travelog :default do
    traverse to: :charge
    provide charge_card: :charged, charge_id: "ch_123"
    traverse to: :send_to_printer
    provide submit_print_job: :submitted, print_job_id: job_id, time_print_requested: requested_at
    traverse to: :await_print
    continue
    checkpoint :waiting_for_the_printer
    elapse 30
    provide print_status: :done
    traverse to: :ship
    provide buy_label: :bought, label: purchased_label, time_shipped: shipped_at
    traverse
  end

  it "charges the order total to the card, under the order's reference" do
    provide charge_card: :charged, charge_id: "ch_123"

    run = walk(:charge, expect: :send_to_printer)

    expect(run).to have_enacted(:charge_card)
      .with(order_id: order.id, amount_cents: 1600, card_token: "tok_visa", idempotency_key: order.reference)
  end

  it "files the gateway's charge id on the order" do
    provide charge_card: :charged, charge_id: "ch_123"

    run = walk(:charge, expect: :send_to_printer)

    expect(run).to have_enacted(:record_payment).with(order_id: order.id, charge_id: "ch_123")
  end

  it "submits the order's zines to the print vendor, under the order's reference" do
    provide submit_print_job: :submitted, print_job_id: "pj_123", time_print_requested: requested_at

    run = walk(:send_to_printer, expect: :await_print)

    expect(run).to have_enacted(:submit_print_job)
      .with(order_id: order.id, order_reference: order.reference, items: print_items, idempotency_key: order.reference)
    expect(run).to have_enacted(:record_printing).with(order_id: order.id)
    expect(run).to have_enacted(:send_confirmation).with(order_id: order.id)
  end

  it "fails when the vendor rejects the job" do
    provide(:submit_print_job) { raise PrintVendor::Rejected }

    run = walk(:send_to_printer, expect: be_failed)

    expect(run.error).to eq(:print_rejected)
    expect(run).not_to have_enacted(:send_confirmation)
  end

  describe "waiting for the printer" do
    it "waits 30 seconds before it asks the vendor" do
      run = walk(:await_print, expect: be_waiting)

      expect(run.waiting_on.wake_at).to eq(clock.now + 30)
    end

    it "asks about the job that was submitted, and waits again while it prints" do
      retrace(to: :waiting_for_the_printer)
      elapse 30
      provide(:print_status, "pj_123") { :printing }
      provide(:time_print_checked) { requested_at + 30 }

      continue(expect: :await_print)
      run = continue(expect: be_waiting)

      expect(run.waiting_on.wake_at).to eq(clock.now + 30)
    end

    it "moves on to shipping when the vendor is done" do
      retrace(to: :waiting_for_the_printer)
      elapse 30
      provide(:print_status, "pj_123") { :done }

      continue(expect: :ship)
    end

    it "fails when the vendor rejects the job after taking it" do
      retrace(to: :waiting_for_the_printer)
      elapse 30
      provide(:print_status, "pj_123") { :rejected }

      run = continue(expect: be_failed)

      expect(run.error).to eq(:print_rejected)
    end

    it "fails when printing takes more than two hours" do
      retrace(to: :waiting_for_the_printer)
      elapse 30
      provide(:print_status, "pj_123") { :printing }
      provide(:time_print_checked) { requested_at + 2.hours + 1.second }

      run = continue(expect: be_failed)

      expect(run.error).to eq(:print_overdue)
    end

    it "snags when the vendor does not answer, and asks again when driven again" do
      retrace(to: :waiting_for_the_printer)
      elapse 30
      fail_at(:print_status, with: PrintVendor::Unavailable, once: true)
      provide(:print_status, "pj_123") { :done }

      continue(expect: be_snagged)
      continue(expect: be_waiting)
      elapse 30
      continue(expect: :ship)
    end
  end

  it "buys a label addressed to the customer, under the order's reference" do
    provide buy_label: :bought, label: purchased_label, time_shipped: shipped_at

    run = walk(:ship, expect: :send_shipping_notice)

    expect(run).to have_enacted(:buy_label).with(
      order_id: order.id, to: order.customer.shipping_address, weight_grams: 96, idempotency_key: order.reference
    )
  end

  it "files the label and its tracking number on the order" do
    provide buy_label: :bought, label: purchased_label, time_shipped: shipped_at

    run = walk(:ship, expect: :send_shipping_notice)

    expect(run).to have_enacted(:record_shipment)
      .with(order_id: order.id, label_id: "lbl_123", tracking_number: "1ZTRACK", shipped_at: shipped_at)
  end

  it "snags when the carrier limits its rate, and has bought nothing" do
    provide(:buy_label) { raise ShippingCarrier::RateLimited }

    run = walk(:ship, expect: be_snagged)

    expect(run).not_to have_enacted(:record_shipment)
  end

  it "tells the customer once the order has shipped" do
    run = retrace

    expect(run).to be_succeeded
    expect(run).to have_enacted(:send_shipping_notice).with(order_id: order.id)
  end

  it "has told the customer nothing before the label is bought" do
    run = retrace(to: :ship)

    expect(run).to have_enacted(:send_confirmation)
    expect(run).not_to have_enacted(:send_shipping_notice)
  end

  it "fails when the card is declined" do
    provide(:charge_card) { raise PaymentGateway::CardDeclined }

    run = walk(:charge, expect: be_failed)

    expect(run.error).to eq(:card_declined)
    expect(run).not_to have_enacted(:record_payment)
  end

  it "snags when the gateway times out, and charges when driven again" do
    retrace(to: :charge)
    fail_at(:charge_card, with: PaymentGateway::Timeout, once: true)
    provide charge_card: :charged, charge_id: "ch_123"

    run = continue(expect: be_snagged)
    expect(run).to be_at_charge

    continue(expect: :send_to_printer)
  end

  passthrough :order do
    accompany(:orders) { Order }

    it "reads the order by its id, to charge it" do
      provide charge_card: :charged, charge_id: "ch_123"

      run = walk(:charge)

      expect(run).to have_enacted(:charge_card)
        .with(order_id: order.id, amount_cents: 1600, card_token: "tok_visa", idempotency_key: order.reference)
    end

    it "reads the order by its id, to ship it" do
      provide buy_label: :bought, label: purchased_label, time_shipped: shipped_at

      run = walk(:ship)

      expect(run).to have_enacted(:buy_label).with(
        order_id: order.id, to: order.customer.shipping_address, weight_grams: 96, idempotency_key: order.reference
      )
    end

    it "reads the order by its id, to print it" do
      provide submit_print_job: :submitted, print_job_id: "pj_123", time_print_requested: requested_at

      run = walk(:send_to_printer)

      expect(run).to have_enacted(:submit_print_job)
        .with(order_id: order.id, order_reference: order.reference, items: print_items, idempotency_key: order.reference)
    end
  end

  passthrough :charge_card do
    accompany(:gateway) { PaymentGateway }

    it "charges the gateway" do
      provide charge_id: "ch_123"

      walk(:charge)

      expect(PaymentGateway::Charge.succeeded.sole)
        .to have_attributes(amount_cents: 1600, card_token: "tok_visa", idempotency_key: order.reference)
    end

    it "charges once when filing the charge id raises" do
      provide charge_id: "ch_123"
      retrace(to: :charge)
      fail_at(:record_payment, with: ActiveRecord::ConnectionTimeoutError, once: true)

      continue(expect: be_snagged)
      run = continue(expect: :send_to_printer)

      expect(run).to have_enacted(:charge_card).once
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end

    it "charges once when the process dies before the stage ends" do
      provide charge_id: "ch_123"
      retrace(to: :charge)

      resumed = crash_in(:charge, after: :charge_card).resume
      resumed.continue

      expect(resumed).to have_enacted(:charge_card).exactly(2).times
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end
  end

  passthrough :charge_id do
    accompany(:gateway) { PaymentGateway }

    it "reads the charge back from the gateway by the order's reference" do
      charge_id = PaymentGateway.charge(amount_cents: 1600, card_token: "tok_visa", idempotency_key: order.reference)
      provide charge_card: :charged

      run = walk(:charge)

      expect(run).to have_enacted(:record_payment).with(order_id: order.id, charge_id:)
    end
  end

  passthrough :record_payment do
    accompany(:orders) { Order }

    it "marks the order paid" do
      provide charge_card: :charged, charge_id: "ch_123"

      walk(:charge)

      expect(order.reload).to have_attributes(payment_charge_id: "ch_123", paid_at: be_present)
    end
  end

  passthrough :submit_print_job do
    accompany(:print_vendor) { PrintVendor }

    it "submits one job to the vendor" do
      provide print_job_id: "pj_123", time_print_requested: requested_at

      walk(:send_to_printer)

      expect(PrintVendor::Job.sole).to have_attributes(order_reference: order.reference, idempotency_key: order.reference)
    end

    it "submits one job when the process dies before the stage ends" do
      provide print_job_id: "pj_123", time_print_requested: requested_at
      retrace(to: :send_to_printer)

      crash_in(:send_to_printer, after: :submit_print_job).resume.continue

      expect(PrintVendor::Job.count).to eq(1)
    end
  end

  passthrough :print_job_id do
    accompany(:print_vendor) { PrintVendor }

    let!(:job_id) { PrintVendor.submit(order_reference: order.reference, items: print_items, idempotency_key: order.reference) }

    it "reads the job id back from the vendor and asks about that job" do
      provide submit_print_job: :submitted, time_print_requested: requested_at
      walk(:send_to_printer)
      continue(expect: be_waiting)
      elapse 30
      provide(:print_status, job_id) { :done }

      continue(expect: :ship)
    end
  end

  passthrough :print_status do
    accompany(:print_vendor) { PrintVendor }

    let(:job_id) { PrintVendor.submit(order_reference: order.reference, items: print_items) }

    before { PrintVendor::Job.find_by!(reference: job_id).update!(created_at: 1.day.ago) }

    it "asks the vendor about the job" do
      retrace(to: :waiting_for_the_printer)
      elapse 30

      continue(expect: :ship)
    end
  end

  passthrough :record_printing do
    accompany(:orders) { Order }

    it "records which vendor prints the order" do
      provide submit_print_job: :submitted, print_job_id: "pj_123", time_print_requested: requested_at

      walk(:send_to_printer)

      expect(order.reload.print_vendor).to eq("staple-and-fold")
    end
  end

  passthrough :send_confirmation do
    accompany(:orders) { Order }
    accompany(:mailer) { OrderMailer }

    it "emails the order confirmation" do
      provide submit_print_job: :submitted, print_job_id: "pj_123", time_print_requested: requested_at

      expect { walk(:send_to_printer) }.to have_enqueued_mail(OrderMailer, :confirmation).with(order)
    end
  end

  passthrough :buy_label do
    accompany(:carrier) { ShippingCarrier }

    it "buys one label from the carrier" do
      provide label: purchased_label, time_shipped: shipped_at

      walk(:ship)

      expect(ShippingCarrier::Label.sole)
        .to have_attributes(recipient: order.customer.shipping_address, weight_grams: 96, idempotency_key: order.reference)
    end

    it "buys one label when recording the shipment raises" do
      provide label: purchased_label, time_shipped: shipped_at
      retrace(to: :ship)
      fail_at(:record_shipment, with: ActiveRecord::ConnectionTimeoutError, once: true)

      continue(expect: be_snagged)
      run = continue(expect: :send_shipping_notice)

      expect(run).to have_enacted(:buy_label).once
      expect(ShippingCarrier::Label.count).to eq(1)
    end

    it "buys one label when the process dies before the stage ends" do
      provide label: purchased_label, time_shipped: shipped_at
      retrace(to: :ship)

      resumed = crash_in(:ship, after: :buy_label).resume
      resumed.continue

      expect(resumed).to have_enacted(:buy_label).exactly(2).times
      expect(ShippingCarrier::Label.count).to eq(1)
    end
  end

  passthrough :label do
    accompany(:carrier) { ShippingCarrier }

    let!(:label) { ShippingCarrier.buy_label(to: "anywhere", weight_grams: 96, idempotency_key: order.reference) }

    it "reads the label back from the carrier by the order's reference" do
      provide buy_label: :bought, time_shipped: shipped_at

      run = walk(:ship)

      expect(run).to have_enacted(:record_shipment)
        .with(order_id: order.id, label_id: label.id, tracking_number: label.tracking_number, shipped_at: shipped_at)
    end
  end

  passthrough :record_shipment do
    accompany(:orders) { Order }

    it "files the shipment on the order" do
      provide buy_label: :bought, label: purchased_label, time_shipped: shipped_at

      walk(:ship)

      expect(order.reload).to have_attributes(label_id: "lbl_123", tracking_number: "1ZTRACK", shipped_at: shipped_at)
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

  def launch
    Fulfillment.new(order_id: order.id).tap(&:launch)
  end

  def stored_run
    Fulfillment.for_order(order)
  end

  def row
    Fulfillment::Record.find_by!(order_id: order.id)
  end

  it "is stored when launched, before any stage runs" do
    run = launch

    expect(Fulfillment::Record.find(run.id)).to have_attributes(order_id: order.id, stage: "embark")
    expect(Journeys::JourneyJob).to have_been_enqueued.with("Fulfillment", run.id)
    expect(PaymentGateway::Charge.count).to eq(0)
  end

  it "charges, submits the print job, and waits for the printer" do
    freeze_time do
      run = launch

      work_off_due_jobs

      expect(stored_run).to be_waiting
      expect(stored_run).to be_at_await_print
      expect(row).to have_attributes(print_job_id: PrintVendor::Job.sole.reference.to_json, wake_at: 30.seconds.from_now)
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
    expect(row.print_job_id).to be_nil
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
    it "snags on ship, is retried, and buys one label" do
      launch
      work_off_due_jobs
      travel PrintVendor.turnaround + 1.minute
      ShippingCarrier.simulate_rate_limit(calls: 1)

      perform_enqueued_jobs(at: Time.current)
      expect(stored_run).to be_snagged
      expect(stored_run).to be_at_ship

      perform_enqueued_jobs
      expect(stored_run).to be_succeeded
      expect(ShippingCarrier::Label.count).to eq(1)
    end
  end

  it "does not charge again when the job is delivered twice" do
    run = launch

    2.times { Journeys::JourneyJob.perform_now("Fulfillment", run.id) }

    expect(PaymentGateway::Charge.succeeded.count).to eq(1)
  end

  it "can be cancelled once the card is charged, until it is over" do
    run = launch
    expect(run).not_to be_cancellable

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

  context "when the card is declined" do
    let(:order) { create_order(card_token: "tok_declined") }

    it "ends failed, with its reason in the row, and is not retried" do
      run = launch

      perform_enqueued_jobs

      expect(stored_run).to be_failed
      expect(stored_run.error).to eq(:card_declined)
      expect(Fulfillment::Record.find(run.id)).to have_attributes(failed: true, abandonment_reason: "card_declined", stage: "charge")
      expect(enqueued_jobs).to be_empty
    end
  end

  context "when the gateway times out" do
    let(:order) { create_order(card_token: "tok_flaky") }

    it "rests snagged on the charge, and the job is retried" do
      run = launch

      perform_enqueued_jobs

      expect(stored_run).to be_snagged
      expect(stored_run).to be_at_charge
      expect(Journeys::JourneyJob).to have_been_enqueued.with("Fulfillment", run.id)
    end

    it "charges once the gateway answers" do
      launch

      3.times { perform_enqueued_jobs }

      expect(stored_run).to be_past_charge
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end
  end

  context "when the vendor rejects the job" do
    let(:zine) { create_zine(title: "Misprint", page_count: 10) }

    it "ends failed after one attempt" do
      launch

      work_off_due_jobs

      expect(stored_run).to be_failed
      expect(stored_run.error).to eq(:print_rejected)
      expect(enqueued_jobs).to be_empty
    end
  end

  context "when the vendor rejects the job after taking it" do
    it "ends failed at the next poll" do
      launch
      work_off_due_jobs
      PrintVendor.reject(PrintVendor::Job.sole.reference)

      travel 31.seconds
      work_off_due_jobs

      expect(stored_run).to be_failed
      expect(stored_run.error).to eq(:print_rejected)
    end
  end

  context "when the vendor is unavailable" do
    it "snags, is retried, and submits one job" do
      PrintVendor.simulate_outage(calls: 1)
      launch

      perform_enqueued_jobs
      expect(stored_run).to be_snagged
      expect(stored_run).to be_at_send_to_printer

      perform_enqueued_jobs
      expect(stored_run).to be_waiting
      expect(PrintVendor::Job.count).to eq(1)
    end
  end
end
