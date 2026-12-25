RSpec.describe ChargeCard do
  let(:order) { create_order(total_cents: 1600) }

  it "charges the order total to the card" do
    expect(PaymentGateway).to receive(:charge).with(amount_cents: 1600, card_token: "tok_visa").and_return("ch_123")

    ChargeCard.new(order).call
  end

  it "marks the order paid and remembers the charge" do
    allow(PaymentGateway).to receive(:charge).and_return("ch_123")

    freeze_time do
      ChargeCard.new(order).call

      expect(order.reload).to have_attributes(status: "paid", payment_charge_id: "ch_123", paid_at: Time.current)
    end
  end

  it "does not charge an order twice" do
    order.update!(status: "paid", payment_charge_id: "ch_123")

    expect(PaymentGateway).not_to receive(:charge)

    ChargeCard.new(order).call
  end

  it "fails the order when the card is declined" do
    allow(PaymentGateway).to receive(:charge).and_raise(PaymentGateway::CardDeclined, "The card was declined")

    ChargeCard.new(order).call

    expect(order.reload).to have_attributes(status: "failed", failure_reason: "The card was declined")
  end

  it "fails the order when the gateway times out" do
    allow(PaymentGateway).to receive(:charge).and_raise(PaymentGateway::Timeout, "The payment gateway did not respond")

    ChargeCard.new(order).call

    expect(order.reload.status).to eq("failed")
  end
end
