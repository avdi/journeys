RSpec.describe PlaceOrder do
  let(:customer) { create_customer }
  let(:zine) { create_zine(price_cents: 800) }

  def place_order(card_token: "tok_visa", quantities: { zine.id.to_s => "2" })
    PlaceOrder.new(customer: customer, card_token: card_token, quantities: quantities).call
  end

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
    order = place_order(card_token: "tok_declined")

    expect(order).to have_attributes(status: "failed", failure_reason: "The card was declined")
    expect(SubmitPrintJobJob).not_to have_been_enqueued
  end

  it "tries the charge again when the gateway times out" do
    order = place_order(card_token: "tok_flaky")

    expect(PaymentGateway::Charge.timed_out.count).to eq(2)
    expect(order.status).to eq("paid")
    expect(SubmitPrintJobJob).to have_been_enqueued.with(order.id)
  end

  it "fails the order when every attempt times out" do
    stub_const("PlaceOrder::CHARGE_ATTEMPTS", 2)

    order = place_order(card_token: "tok_flaky")

    expect(order).to have_attributes(status: "failed", failure_reason: "The payment gateway did not respond")
    expect(SubmitPrintJobJob).not_to have_been_enqueued
  end

  it "does not fulfil an empty order" do
    order = place_order(quantities: { zine.id.to_s => "0" })

    expect(order).not_to be_persisted
    expect(PaymentGateway::Charge.count).to eq(0)
  end
end
