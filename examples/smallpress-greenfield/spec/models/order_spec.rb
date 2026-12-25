RSpec.describe Order do
  it "requires at least one line item" do
    order = Order.new(customer: create_customer, card_token: "tok_visa")

    expect(order).not_to be_valid
    expect(order.errors[:line_items]).to be_present
  end

  it "has a customer-facing reference" do
    order = create_order

    expect(order.reference).to eq(format("SP-%06d", order.id))
  end

  it "weighs as much as its zines" do
    order = create_order(zine: create_zine(page_count: 24), quantity: 3)

    expect(order.weight_grams).to eq(144)
  end

  it "records a payment" do
    order = create_order

    freeze_time do
      order.record_payment("ch_123")

      expect(order.reload).to have_attributes(payment_charge_id: "ch_123", paid_at: Time.current)
    end
  end

  it "lists its zines for the printer" do
    order = create_order(zine: create_zine(page_count: 24), quantity: 3)

    expect(order.print_items).to eq([ { title: "Moss Atlas", page_count: 24, quantity: 3 } ])
  end

  it "sends thin zines to the saddle-stitch vendor and thick ones to the perfect binder" do
    thin = create_order(zine: create_zine(page_count: 24))
    thick = create_order(zine: create_zine(page_count: 64))

    [ thin, thick ].each(&:record_printing)

    expect(thin.reload.print_vendor).to eq("staple-and-fold")
    expect(thick.reload.print_vendor).to eq("perfect-bound-press")
  end

  it "records a shipment" do
    order = create_order
    shipped_at = Time.utc(2026, 3, 1, 9, 30)

    order.record_shipment(label_id: "lbl_123", tracking_number: "1ZTRACK", shipped_at: shipped_at)

    expect(order.reload).to have_attributes(label_id: "lbl_123", tracking_number: "1ZTRACK", shipped_at: shipped_at)
  end
end
