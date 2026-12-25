RSpec.describe PlaceOrder do
  let(:customer) { create_customer }
  let(:zine) { create_zine(price_cents: 800) }

  def place_order(quantities: { zine.id.to_s => "2" })
    PlaceOrder.new(customer: customer, card_token: "tok_visa", quantities: quantities).call
  end

  let(:charged) { ->(**) { "ch_123" } }
  let(:timed_out) { ->(**) { raise PaymentGateway::Timeout, "The payment gateway did not respond" } }

  before { allow(PaymentGateway).to receive(:charge).and_invoke(charged) }

  it "creates an order with a line item for each requested zine" do
    order = place_order

    expect(order).to be_persisted
    expect(order.line_items.map { |item| [ item.zine, item.quantity ] }).to eq([ [ zine, 2 ] ])
    expect(order.total_cents).to eq(1600)
  end

  it "leaves out zines with a quantity of zero" do
    other_zine = create_zine(title: "Night Bus Sketchbook")

    order = place_order(quantities: { zine.id.to_s => "1", other_zine.id.to_s => "0" })

    expect(order.line_items.map(&:zine)).to eq([ zine ])
  end

  it "fulfils the order as far as the printer" do
    order = place_order

    expect(order.status).to eq("paid")
    expect(SubmitPrintJobJob).to have_been_enqueued.with(order.id)
  end

  it "records a declined card on the order" do
    allow(PaymentGateway).to receive(:charge).and_raise(PaymentGateway::CardDeclined)

    order = place_order

    expect(order).to have_attributes(status: "failed", failure_reason: "The card was declined")
    expect(SubmitPrintJobJob).not_to have_been_enqueued
  end

  it "tries the charge again when the gateway times out" do
    allow(PaymentGateway).to receive(:charge).and_invoke(timed_out, timed_out, charged)

    order = place_order

    expect(order).to have_attributes(status: "paid", payment_charge_id: "ch_123")
    expect(SubmitPrintJobJob).to have_been_enqueued.with(order.id)
  end

  it "fails the order after three timeouts" do
    allow(PaymentGateway).to receive(:charge).and_invoke(timed_out)

    order = place_order

    expect(PaymentGateway).to have_received(:charge).exactly(3).times
    expect(order).to have_attributes(status: "failed", failure_reason: "The payment gateway did not respond")
    expect(SubmitPrintJobJob).not_to have_been_enqueued
  end

  it "does not fulfil an empty order" do
    order = place_order(quantities: { zine.id.to_s => "0" })

    expect(order).not_to be_persisted
    expect(PaymentGateway).not_to have_received(:charge)
  end
end
