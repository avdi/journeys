RSpec.describe PlaceOrder do
  let(:customer) { create_customer }
  let(:zine) { create_zine(price_cents: 800) }
  let(:charger) { instance_double(ChargeCard, call: nil) }

  def place_order(quantities: { zine.id.to_s => "2" })
    PlaceOrder.new(customer: customer, card_token: "tok_visa", quantities: quantities).call
  end

  def stub_charge(resulting_status:)
    allow(ChargeCard).to receive(:new) do |order|
      order.update!(status: resulting_status)
      charger
    end
  end

  before { stub_charge(resulting_status: "paid") }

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

  it "charges the card" do
    place_order

    expect(charger).to have_received(:call)
  end

  it "sends a paid order to the printer" do
    order = place_order

    expect(SubmitPrintJobJob).to have_been_enqueued.with(order.id)
  end

  it "does not print an order whose payment failed" do
    stub_charge(resulting_status: "failed")

    expect { place_order }.not_to have_enqueued_job(SubmitPrintJobJob)
  end

  it "does not charge for an empty order" do
    order = place_order(quantities: { zine.id.to_s => "0" })

    expect(order).not_to be_persisted
    expect(ChargeCard).not_to have_received(:new)
  end
end
