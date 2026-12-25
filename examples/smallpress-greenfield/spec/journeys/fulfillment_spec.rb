RSpec.describe Fulfillment, type: :journey do
  provide(:order) { create_order(total_cents: 1600) }
  given { { order_id: order.id } }

  travelog :default do
    traverse to: :charge
    provide charge_card: :charged, charge_id: "ch_123"
    traverse
  end

  it "charges the order total to the card, under the order's reference" do
    provide charge_card: :charged, charge_id: "ch_123"

    run = walk(:charge, expect: :confirm)

    expect(run).to have_enacted(:charge_card)
      .with(order_id: order.id, amount_cents: 1600, card_token: "tok_visa", idempotency_key: order.reference)
  end

  it "files the gateway's charge id on the order" do
    provide charge_card: :charged, charge_id: "ch_123"

    run = walk(:charge, expect: :confirm)

    expect(run).to have_enacted(:record_payment).with(order_id: order.id, charge_id: "ch_123")
  end

  it "confirms a charged order to the customer" do
    run = walk(:confirm, expect: :arrive)

    expect(run).to have_enacted(:record_printing).with(order_id: order.id)
    expect(run).to have_enacted(:send_confirmation).with(order_id: order.id)
  end

  it "has confirmed nothing when the charge is done" do
    run = retrace(to: :confirm)

    expect(run).to be_past_charge
    expect(run).not_to have_enacted(:send_confirmation)
  end

  it "finishes once the order is confirmed" do
    run = retrace

    expect(run).to be_succeeded
    expect(run).to have_enacted(:charge_card).once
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

    continue(expect: :confirm)
  end

  passthrough :order do
    accompany(:orders) { Order }

    it "reads the order by its id" do
      provide charge_card: :charged, charge_id: "ch_123"

      run = walk(:charge)

      expect(run).to have_enacted(:charge_card)
        .with(order_id: order.id, amount_cents: 1600, card_token: "tok_visa", idempotency_key: order.reference)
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
      run = continue(expect: :confirm)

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

    let!(:charge_id) { PaymentGateway.charge(amount_cents: 1600, card_token: "tok_visa", idempotency_key: order.reference) }

    it "reads the charge back from the gateway by the order's reference" do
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

  passthrough :record_printing do
    accompany(:orders) { Order }

    it "records which vendor prints the order" do
      walk(:confirm)

      expect(order.reload.print_vendor).to eq("staple-and-fold")
    end
  end

  passthrough :send_confirmation do
    accompany(:orders) { Order }
    accompany(:mailer) { OrderMailer }

    it "emails the order confirmation" do
      expect { walk(:confirm) }.to have_enqueued_mail(OrderMailer, :confirmation).with(order)
    end
  end
end

RSpec.describe Fulfillment, type: :model do
  let(:order) { create_order(total_cents: 1600) }

  def launch
    Fulfillment.new(order_id: order.id).tap(&:launch)
  end

  def stored_run
    Fulfillment.for_order(order)
  end

  it "is stored when launched, before any stage runs" do
    run = launch

    expect(Fulfillment::Record.find(run.id)).to have_attributes(order_id: order.id, stage: "embark")
    expect(Journeys::JourneyJob).to have_been_enqueued.with("Fulfillment", run.id)
    expect(PaymentGateway::Charge.count).to eq(0)
  end

  it "is driven to its end by the job" do
    launch

    work_off_due_jobs

    expect(stored_run).to be_succeeded
    expect(order.reload.payment_charge_id).to eq(PaymentGateway::Charge.succeeded.sole.reference)
    expect(ActionMailer::Base.deliveries.last.subject).to eq("We got your order #{order.reference}")
  end

  it "does not charge again when the job is delivered twice" do
    run = launch

    2.times { Journeys::JourneyJob.perform_now("Fulfillment", run.id) }

    expect(PaymentGateway::Charge.succeeded.count).to eq(1)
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
end
