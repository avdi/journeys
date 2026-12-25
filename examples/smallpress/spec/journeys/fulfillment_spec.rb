RSpec.describe Fulfillment do
  let(:order) { create_order(total_cents: 1600) }

  before { allow(PaymentGateway).to receive(:charge).and_return("ch_123") }

  it "charges the order total to the card" do
    Fulfillment.new(order).traverse

    expect(PaymentGateway).to have_received(:charge).with(amount_cents: 1600, card_token: "tok_visa")
  end

  it "marks the order paid, then hands it to the printer" do
    freeze_time do
      run = Fulfillment.new(order).traverse

      expect(run).to be_succeeded
      expect(order.reload).to have_attributes(status: "paid", payment_charge_id: "ch_123", paid_at: Time.current)
      expect(SubmitPrintJobJob).to have_been_enqueued.with(order.id)
    end
  end

  it "stops before a named stage" do
    run = Fulfillment.new(order).traverse(to: :send_to_printer)

    expect(run).to be_past_charge
    expect(run).to be_at_send_to_printer
    expect(SubmitPrintJobJob).not_to have_been_enqueued
  end

  it "takes one stage at a time" do
    run = Fulfillment.new(order)
    expect(run).not_to be_started

    run.continue
    expect(run).to be_at_charge
    expect(PaymentGateway).not_to have_received(:charge)

    run.continue
    expect(run).to be_past_charge
    expect(run).not_to be_finished
  end

  context "when the card is declined" do
    before { allow(PaymentGateway).to receive(:charge).and_raise(PaymentGateway::CardDeclined) }

    it "fails, for the reason the journey declares" do
      run = Fulfillment.new(order).traverse

      expect(run).to be_failed
      expect(run).to be_over
      expect(run.error).to eq(:card_declined)
    end

    it "does not reach the printer" do
      run = Fulfillment.new(order).traverse

      expect(run).to be_at_charge
      expect(SubmitPrintJobJob).not_to have_been_enqueued
    end

    it "cannot be driven again" do
      run = Fulfillment.new(order).traverse

      expect { run.traverse }.to raise_error(Journeys::Journey::StageError)
    end
  end

  context "when the gateway times out" do
    before { allow(PaymentGateway).to receive(:charge).and_raise(PaymentGateway::Timeout) }

    it "snags on the charge" do
      run = Fulfillment.new(order).traverse

      expect(run).to be_snagged
      expect(run).not_to be_over
      expect(run).to be_at_charge
      expect(run.error).to be_a(PaymentGateway::Timeout)
      expect(SubmitPrintJobJob).not_to have_been_enqueued
    end

    it "runs the charge again when driven again" do
      run = Fulfillment.new(order).traverse
      allow(PaymentGateway).to receive(:charge).and_return("ch_123")

      run.traverse

      expect(run).to be_succeeded
      expect(run.error).to be_nil
      expect(order.reload.status).to eq("paid")
    end

    it "raises the error from traverse!" do
      expect { Fulfillment.new(order).traverse! }.to raise_error(PaymentGateway::Timeout)
    end
  end
end
