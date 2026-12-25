RSpec.describe PlaceOrder do
  let(:customer) { create_customer }
  let(:zine) { create_zine(price_cents: 800) }
  let(:fulfillment) { instance_double(Fulfillment, traverse!: nil) }

  def place_order(quantities: { zine.id.to_s => "2" })
    PlaceOrder.new(customer: customer, card_token: "tok_visa", quantities: quantities).call
  end

  before { allow(Fulfillment).to receive(:new).and_return(fulfillment) }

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

  it "drives a fulfillment for the order" do
    order = place_order

    expect(Fulfillment).to have_received(:new).with(order)
    expect(fulfillment).to have_received(:traverse!)
  end

  it "does not fulfil an empty order" do
    order = place_order(quantities: { zine.id.to_s => "0" })

    expect(order).not_to be_persisted
    expect(Fulfillment).not_to have_received(:new)
  end
end
