RSpec.describe Fulfillment, type: :journey do
  given { { order_id: 7 } }

  provide(:order) { Order.new(total_cents: 1600, card_token: "tok_visa") }

  travelog :default do
    traverse to: :charge
    provide charge_card: :charged
    traverse
  end

  it "charges the order total to the card" do
    provide charge_card: :charged

    run = walk(:charge, expect: :send_to_printer)

    expect(run).to have_enacted(:charge_card).with(order_id: 7, amount_cents: 1600, card_token: "tok_visa")
  end

  it "hands a charged order to the printer" do
    run = retrace

    expect(run).to be_succeeded
    expect(run).to have_enacted(:request_printing).with(order_id: 7)
  end

  it "has not reached the printer when the charge is done" do
    run = retrace(to: :send_to_printer)

    expect(run).to be_past_charge
    expect(run).not_to have_enacted(:request_printing)
  end

  it "fails when the card is declined" do
    provide(:charge_card) { raise PaymentGateway::CardDeclined }

    run = walk(:charge, expect: be_failed)

    expect(run.error).to eq(:card_declined)
    expect(run).not_to have_enacted(:request_printing)
  end

  it "snags when the gateway times out, and charges when driven again" do
    retrace(to: :charge)
    fail_at(:charge_card, with: PaymentGateway::Timeout, once: true)
    provide charge_card: :charged

    run = continue(expect: be_snagged)
    expect(run).to be_at_charge

    continue(expect: :send_to_printer)
  end

  passthrough :order do
    let(:saved_order) { create_order(total_cents: 900) }

    given { { order_id: saved_order.id } }
    accompany(:orders) { Order }

    it "reads the order by its id" do
      provide charge_card: :charged

      run = walk(:charge)

      expect(run).to have_enacted(:charge_card).with(order_id: saved_order.id, amount_cents: 900, card_token: "tok_visa")
    end
  end

  passthrough :charge_card do
    provide(:order) { create_order(total_cents: 1600) }
    given { { order_id: order.id } }
    accompany(:orders) { Order }
    accompany(:gateway) { PaymentGateway }

    it "charges the gateway and records the payment on the order" do
      walk(:charge)

      charge = PaymentGateway::Charge.succeeded.sole
      expect(charge).to have_attributes(amount_cents: 1600, card_token: "tok_visa")
      expect(order.reload).to have_attributes(status: "paid", payment_charge_id: charge.reference)
    end
  end

  passthrough :request_printing do
    accompany(:print_queue) { SubmitPrintJobJob }

    it "enqueues the print job" do
      walk(:send_to_printer)

      expect(SubmitPrintJobJob).to have_been_enqueued.with(7)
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

    perform_enqueued_jobs

    expect(stored_run).to be_succeeded
    expect(order.reload.status).to eq("paid")
    expect(SubmitPrintJobJob).to have_been_enqueued.with(order.id)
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

      expect(stored_run).to be_succeeded
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end
  end
end
