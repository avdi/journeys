RSpec.describe Cancellation, type: :journey do
  provide(:order) { create_order(total_cents: 1600) }
  given { { order_id: order.id } }

  let(:charge_id) { "ch_123" }
  let(:label) { ShippingCarrier::PurchasedLabel.new(id: "lbl_123", tracking_number: "1ZTRACK") }
  let(:cancelled_at) { Time.utc(2026, 3, 1, 10, 0) }

  travelog :default do
    traverse to: :refund
    provide charge_id:, refund_charge: :refunded
    traverse to: :void
    provide label:, void_label: :voided
    traverse to: :close
    provide time_cancelled: cancelled_at
    traverse
  end

  it "ends the order's fulfillment before it does anything else" do
    run = walk(:end_fulfillment, expect: :refund)

    expect(run).to have_enacted(:end_fulfillment).with(order_id: order.id)
    expect(run).not_to have_enacted(:refund_charge)
  end

  it "refunds the charge the gateway holds under the order's reference" do
    provide(:charge_id, order.reference) { "ch_123" }
    provide refund_charge: :refunded

    run = walk(:refund, expect: :void)

    expect(run).to have_enacted(:refund_charge).with(order_id: order.id, charge_id: "ch_123")
  end

  it "snags when the gateway times out, and refunds when driven again" do
    retrace(to: :refund)
    provide charge_id: "ch_123", refund_charge: :refunded
    fail_at(:refund_charge, with: PaymentGateway::Timeout, once: true)

    continue(expect: be_snagged)
    run = continue(expect: :void)

    expect(run).to have_enacted(:refund_charge).once
  end

  it "voids the label the carrier holds under the order's reference" do
    provide(:label, order.reference) { label }
    provide void_label: :voided

    run = walk(:void, expect: :close)

    expect(run).to have_enacted(:void_label).with(order_id: order.id, label_id: "lbl_123")
  end

  it "records the cancellation and tells the customer" do
    run = retrace

    expect(run).to be_succeeded
    expect(run).to have_enacted(:record_cancellation).with(order_id: order.id, cancelled_at: cancelled_at)
    expect(run).to have_enacted(:send_cancellation_notice).with(order_id: order.id)
  end

  it "has told the customer nothing before the refund" do
    run = retrace(to: :refund)

    expect(run).not_to have_enacted(:send_cancellation_notice)
  end

  passthrough :order do
    accompany(:orders) { Order }

    it "reads the order by its id" do
      provide charge_id: "ch_123", refund_charge: :refunded

      run = walk(:refund)

      expect(run).to have_enacted(:refund_charge).with(order_id: order.id, charge_id: "ch_123")
    end

    it "reads the order by its id, to find its label" do
      provide label:, void_label: :voided

      run = walk(:void)

      expect(run).to have_enacted(:void_label).with(order_id: order.id, label_id: "lbl_123")
    end
  end

  passthrough :end_checkout do
    accompany(:orders) { Order }
    accompany(:checkouts) { Checkout }

    it "ends a checkout that is in flight" do
      Checkout.new(order_id: order.id).launch

      walk(:end_checkout, expect: :end_fulfillment)

      expect(Checkout.for_order(order).error).to eq(:cancelled)
    end

    it "leaves alone a checkout that is over" do
      Checkout.new(order_id: order.id).tap(&:launch).abandon!(:card_declined)

      walk(:end_checkout, expect: :end_fulfillment)

      expect(Checkout.for_order(order).error).to eq(:card_declined)
    end
  end

  passthrough :end_fulfillment do
    accompany(:orders) { Order }
    accompany(:fulfillments) { Fulfillment }

    it "ends a fulfillment that is in flight" do
      Fulfillment.new(order_id: order.id).launch

      walk(:end_fulfillment)

      expect(Fulfillment.for_order(order)).to be_failed
      expect(Fulfillment.for_order(order).error).to eq(:cancelled)
    end

    it "leaves alone a fulfillment that is over" do
      Fulfillment.new(order_id: order.id).tap(&:launch).abandon!(:print_rejected)

      walk(:end_fulfillment, expect: :refund)

      expect(Fulfillment.for_order(order).error).to eq(:print_rejected)
    end
  end

  passthrough :charge_id do
    accompany(:gateway) { PaymentGateway }

    it "reads the charge back from the gateway by the order's reference" do
      charge_id = PaymentGateway.charge(amount_cents: 1600, card_token: "tok_visa", idempotency_key: order.reference)
      provide refund_charge: :refunded

      run = walk(:refund)

      expect(run).to have_enacted(:refund_charge).with(order_id: order.id, charge_id:)
    end

    it "refunds nothing when the gateway holds no charge for the order" do
      run = walk(:refund, expect: :void)

      expect(run).not_to have_enacted(:refund_charge)
    end
  end

  passthrough :refund_charge do
    accompany(:gateway) { PaymentGateway }

    let!(:charge_id) { PaymentGateway.charge(amount_cents: 1600, card_token: "tok_visa", idempotency_key: order.reference) }

    it "refunds the charge at the gateway" do
      provide(charge_id:)

      walk(:refund)

      expect(PaymentGateway::Charge.sole.refunded_at).to be_present
    end
  end

  passthrough :label do
    accompany(:carrier) { ShippingCarrier }

    it "reads the label back from the carrier by the order's reference" do
      label = ShippingCarrier.buy_label(to: "anywhere", weight_grams: 96, idempotency_key: order.reference)
      provide void_label: :voided

      run = walk(:void)

      expect(run).to have_enacted(:void_label).with(order_id: order.id, label_id: label.id)
    end

    it "voids nothing when the carrier holds no label for the order" do
      run = walk(:void, expect: :close)

      expect(run).not_to have_enacted(:void_label)
    end
  end

  passthrough :void_label do
    accompany(:carrier) { ShippingCarrier }

    let!(:label) { ShippingCarrier.buy_label(to: "anywhere", weight_grams: 96, idempotency_key: order.reference) }

    it "voids the label at the carrier" do
      provide(label:)

      walk(:void)

      expect(ShippingCarrier::Label.active.count).to eq(0)
    end

    it "writes down no void that the carrier refused" do
      provide(label: ShippingCarrier::PurchasedLabel.new(id: "lbl_mistyped", tracking_number: "1ZTRACK"))

      run = walk(:void, expect: :close)

      expect(run).not_to be_enacted(:void_label, order_id: order.id)
      expect(ShippingCarrier::Label.active.count).to eq(1)
    end

    it "takes a label that is already void as voided, when the process died after voiding it" do
      provide(label:)
      retrace(to: :void)

      resumed = crash_in(:void, after: :void_label).resume
      resumed.continue

      expect(resumed).to be_past_void
      expect(ShippingCarrier::Label.active.count).to eq(0)
    end
  end

  passthrough :record_cancellation do
    accompany(:orders) { Order }

    it "files the time of the cancellation on the order" do
      provide time_cancelled: cancelled_at

      walk(:close)

      expect(order.reload.cancelled_at).to eq(cancelled_at)
    end
  end

  passthrough :send_cancellation_notice do
    accompany(:orders) { Order }
    accompany(:mailer) { OrderMailer }

    it "emails the customer" do
      provide time_cancelled: cancelled_at

      expect { walk(:close) }.to have_enqueued_mail(OrderMailer, :cancelled).with(order)
    end
  end
end

RSpec.describe Cancellation, type: :model do
  def cancellation_of(order)
    Cancellation.for_order(order)
  end

  it "is started once for an order, however often it is asked for" do
    order = order_at_the_printer

    2.times { Cancellation.start(order_id: order.id) }

    expect(Cancellation::Record.where(order_id: order.id).count).to eq(1)
    expect(Journeys::JourneyJob).to have_been_enqueued.with("Cancellation", cancellation_of(order).id).once
  end

  it "ends the order's fulfillment, so that nothing is shipped" do
    order = order_at_the_printer

    Cancellation.start(order_id: order.id)
    work_off_due_jobs
    travel PrintVendor.turnaround + 1.minute
    work_off_due_jobs

    expect(Fulfillment.for_order(order).error).to eq(:cancelled)
    expect(ShippingCarrier::Label.count).to eq(0)
  end

  it "refunds the charge, records the cancellation, and emails the customer" do
    order = order_at_the_printer

    freeze_time do
      Cancellation.start(order_id: order.id)
      work_off_due_jobs

      expect(cancellation_of(order)).to be_succeeded
      expect(PaymentGateway::Charge.succeeded.sole.refunded_at).to eq(Time.current)
      expect(order.reload.cancelled_at).to eq(Time.current)
      expect(ActionMailer::Base.deliveries.last.subject).to eq("Your order #{order.reference} was cancelled")
    end
  end

  it "cancels an order whose card has not been charged, and charges nothing afterwards" do
    order = create_order(card_token: "tok_flaky")
    Checkout.new(order_id: order.id).launch
    perform_enqueued_jobs
    expect(Checkout.for_order(order)).to be_snagged

    Cancellation.start(order_id: order.id)
    work_off_due_jobs
    expect(cancellation_of(order)).to be_succeeded
    expect(Checkout.for_order(order).error).to eq(:cancelled)
    expect(Fulfillment.for_order(order)).to be_nil

    travel 1.hour
    work_off_due_jobs
    expect(PaymentGateway::Charge.succeeded.count).to eq(0)
  end

  it "voids a label bought before the fulfillment was ended" do
    order = order_at_the_printer
    ShippingCarrier.buy_label(to: "anywhere", weight_grams: 96, idempotency_key: order.reference)

    Cancellation.start(order_id: order.id)
    work_off_due_jobs

    expect(ShippingCarrier::Label.active.count).to eq(0)
  end

  it "cannot end a fulfillment through a copy that is out of date" do
    order = order_at_the_printer
    stale = Fulfillment.for_order(order)
    Fulfillment.for_order(order).abandon!(:cancelled)

    expect { stale.abandon!(:cancelled) }.to raise_error(Journeys::Journey::StaleStoreError)
  end

  context "when both print vendors reject the job" do
    it "refunds the charge without being asked" do
      order = order_at_the_printer(zine: create_zine(title: "Errata Slip", page_count: 7))

      expect(Fulfillment.for_order(order).error).to eq(:print_rejected)
      expect(cancellation_of(order)).to be_succeeded
      expect(PaymentGateway::Charge.succeeded.sole.refunded_at).to be_present
    end
  end
end
