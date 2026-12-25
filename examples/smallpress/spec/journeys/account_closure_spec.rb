RSpec.describe AccountClosure, type: :journey do
  let(:customer) { create_customer }
  let(:first) { create_order(customer:) }
  let(:second) { create_order(customer:, zine: create_zine(title: "Night Bus")) }
  let(:closed_at) { Time.utc(2026, 3, 1, 10, 0) }

  provide(:customer_order_ids) { [ first.id, second.id ] }
  given { { customer_id: customer.id } }

  travelog :default do
    traverse to: :close
    provide time_closed: closed_at
    traverse to: :end_runs
    provide order_ids_in_flight: [ first.id, second.id ]
    traverse to: :cancel_orders
    provide order_ids_ended: [ first.id, second.id ]
    traverse
  end

  it "closes the account before it ends anything" do
    provide time_closed: closed_at

    run = walk(:close, expect: :end_runs)

    expect(run).to have_enacted(:close).with(customer_id: customer.id, closed_at:)
    expect(run).not_to have_enacted(:end_fulfillment)
  end

  it "ends the runs of each order that has one in flight" do
    provide order_ids_in_flight: [ first.id, second.id ]

    run = walk(:end_runs, expect: :cancel_orders)

    expect(run).to have_enacted(:end_checkout).with(order_id: first.id)
    expect(run).to have_enacted(:end_fulfillment).with(order_id: first.id)
    expect(run).to have_enacted(:end_fulfillment).with(order_id: second.id)
  end

  it "starts a cancellation for each order whose run it ended" do
    provide order_ids_ended: [ second.id ]

    run = walk(:cancel_orders, expect: :arrive)

    expect(run).to have_enacted(:start_cancellation).with(order_id: second.id).once
  end

  it "arrives with the account closed" do
    expect(retrace).to be_succeeded
  end

  context "with the rows of the account's runs" do
    accompany(:customers) { Customer }
    accompany(:checkouts) { Checkout }
    accompany(:fulfillments) { Fulfillment }

    before do
      Fulfillment.new(order_id: first.id).launch
      Checkout.new(order_id: second.id).launch
    end

    it "finds the account's orders that have a run in flight", passthrough: %i[customer_order_ids order_ids_in_flight] do
      run = walk(:end_runs)

      expect(run).to have_enacted(:end_fulfillment).with(order_id: first.id)
      expect(run).to have_enacted(:end_checkout).with(order_id: second.id)
    end

    it "finds the orders whose runs were ended for the closure, and no others", passthrough: %i[customer_order_ids order_ids_ended] do
      Fulfillment.for_order(first).cancel(AccountClosure::REASON)
      Checkout.for_order(second).cancel

      run = walk(:cancel_orders)

      expect(run).to have_enacted(:start_cancellation).with(order_id: first.id).once
    end
  end

  passthrough :close do
    accompany(:customers) { Customer }

    it "records when the account was closed" do
      provide time_closed: closed_at

      walk(:close)

      expect(customer.reload.closed_at).to eq(closed_at)
    end
  end

  passthrough :end_fulfillment do
    accompany(:orders) { Order }
    accompany(:fulfillments) { Fulfillment }

    it "ends a fulfillment that is in flight, for the closure" do
      Fulfillment.new(order_id: first.id).launch
      provide order_ids_in_flight: [ first.id ]

      walk(:end_runs)

      expect(Fulfillment.for_order(first).error).to eq(:account_closed)
    end
  end

  passthrough :end_checkout do
    accompany(:orders) { Order }
    accompany(:checkouts) { Checkout }

    it "ends a checkout that is in flight, for the closure" do
      Checkout.new(order_id: first.id).launch
      provide order_ids_in_flight: [ first.id ]

      walk(:end_runs)

      expect(Checkout.for_order(first).error).to eq(:account_closed)
    end
  end

  passthrough :start_cancellation do
    accompany(:cancellations) { Cancellation }

    it "launches the cancellation of the order" do
      provide order_ids_ended: [ first.id ]

      walk(:cancel_orders)

      expect(Journeys::JourneyJob).to have_been_enqueued.with("Cancellation", Cancellation.for_order(first).id)
    end
  end
end

RSpec.describe AccountClosure, type: :model do
  let(:customer) { create_customer }

  def close_account
    AccountClosure.start(customer_id: customer.id)
    work_off_due_jobs
  end

  it "is started once for an account, however often it is asked for" do
    2.times { AccountClosure.start(customer_id: customer.id) }

    expect(AccountClosure::Record.where(customer_id: customer.id).count).to eq(1)
  end

  it "ends every run of the account's orders, and leaves other accounts alone" do
    at_the_printer = order_at_the_printer(customer:)
    unpaid = create_order(customer:, card_token: "tok_flaky", zine: create_zine(title: "Night Bus"))
    Checkout.new(order_id: unpaid.id).launch
    perform_enqueued_jobs
    elsewhere = order_at_the_printer(zine: create_zine(title: "Tide Tables"))

    freeze_time do
      close_account

      expect(customer.reload.closed_at).to eq(Time.current)
    end
    expect(Fulfillment.for_order(at_the_printer).error).to eq(:account_closed)
    expect(Checkout.for_order(unpaid).error).to eq(:account_closed)
    expect(Fulfillment.for_order(elsewhere)).to be_waiting
  end

  it "refunds each order it ended, and tells the customer" do
    order = order_at_the_printer(customer:)

    close_account

    expect(Cancellation.for_order(order)).to be_succeeded
    expect(PaymentGateway::Charge.succeeded.sole.refunded_at).to be_present
    expect(ActionMailer::Base.deliveries.last.subject).to eq("Your order #{order.reference} was cancelled")
  end

  context "with an order at the printer when the account is closed" do
    let!(:order) { order_at_the_printer(customer:) }
    let(:row) { Fulfillment::Record.find_by!(order_id: order.id) }

    before { close_account }

    it "leaves the job booked for the next poll, which finds the run over and writes nothing" do
      expect(enqueued_jobs.map { |job| job["arguments"] }).to eq([ [ "Fulfillment", row.id ] ])

      travel 31.seconds

      expect { work_off_due_jobs }.not_to(change { row.reload.updated_at })
      expect(enqueued_jobs).to be_empty
    end

    it "leaves the print job at the vendor, which is printed with nobody to ask after it" do
      travel PrintVendor.turnaround + 1.minute
      work_off_due_jobs

      expect(PrintVendor.status(PrintVendor::Job.sole.reference)).to eq(:done)
      expect(order.line_items.sole.reload.print_vendor).to be_nil
    end

    it "clears what the run held, and keeps how far it got" do
      expect(row).to have_attributes(stage: "print", log: %w[embark], failed: true, abandonment_reason: "account_closed", print_runs: nil, wake_at: nil)
      expect(row.ended_at).to be_present
    end
  end

  it "does not touch an order that has shipped" do
    order = shipped_order
    order.update!(customer:)

    close_account

    expect(Fulfillment.for_order(order)).to be_succeeded
    expect(Cancellation.for_order(order)).to be_nil
  end

  it "takes no new order for the account" do
    close_account

    order = PlaceOrder.new(customer: customer.reload, card_token: "tok_visa", quantities: { create_zine.id => 1 }).call

    expect(order).not_to be_persisted
    expect(order.errors[:base]).to eq([ "This account is closed." ])
  end

  context "when one order's run cannot be loaded" do
    it "ends the others, reports the one, and leaves it in flight" do
      broken = order_at_the_printer(customer:)
      sound = order_at_the_printer(customer:, zine: create_zine(title: "Night Bus"))
      Fulfillment::Record.find_by!(order_id: broken.id).update_columns(print_runs: "not json")

      emitted = hearing_telemetry { close_account }

      expect(emitted.map { |event| [ event.name, event.attributes[:order_id] ] }).to include([ "account_closure.run_unloadable", broken.id ])
      expect(Fulfillment.for_order(sound).error).to eq(:account_closed)
      expect(Fulfillment::Record.journey_in_flight.pluck(:order_id)).to eq([ broken.id ])
      expect(AccountClosure::Record.sole.stage).to eq("finished")
    end
  end
end
