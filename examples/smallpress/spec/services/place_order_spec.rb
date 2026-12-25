RSpec.describe PlaceOrder do
  let(:customer) { create_customer }
  let(:zine) { create_zine(price_cents: 800) }

  def place_order(quantities: { zine.id.to_s => "2" })
    PlaceOrder.new(customer: customer, card_token: "tok_visa", quantities: quantities).call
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

  it "launches a fulfillment for the order" do
    order = place_order

    run = Fulfillment.for_order(order)
    expect(run).not_to be_started
    expect(Journeys::JourneyJob).to have_been_enqueued.with("Fulfillment", run.id)
  end

  it "hands the fulfillment to another way of starting it, when given one" do
    started = []

    order = PlaceOrder.new(customer: customer, card_token: "tok_visa", quantities: { zine.id.to_s => "2" }, start: started.method(:push)).call

    expect(started.sole).to have_attributes(class: Fulfillment, order_id: order.id)
    expect(Journeys::JourneyJob).not_to have_been_enqueued
  end

  it "leaves the charge to the fulfillment" do
    order = place_order

    expect(PaymentGateway::Charge.count).to eq(0)
  end

  it "does not fulfil an empty order" do
    order = place_order(quantities: { zine.id.to_s => "0" })

    expect(order).not_to be_persisted
    expect(Fulfillment::Record.count).to eq(0)
  end
end
