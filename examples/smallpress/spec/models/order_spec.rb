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

  it "counts the titles that have been printed" do
    order = create_order_of(create_zine, create_zine(title: "Night Bus"))

    expect { order.record_printing(order.line_items.first.id, "staple-and-fold") }.to change { order.reload.titles_printed }.from(0).to(1)
  end

  it "records the vendor that printed one of its titles" do
    order = create_order_of(create_zine, create_zine(title: "Night Bus"))

    order.record_printing(order.line_items.last.id, "perfect-bound-press")

    expect(order.line_items.reload.map(&:print_vendor)).to eq([ nil, "perfect-bound-press" ])
  end

  it "records a shipment" do
    order = create_order
    shipped_at = Time.utc(2026, 3, 1, 9, 30)

    order.record_shipment(label_id: "lbl_123", tracking_number: "1ZTRACK", shipped_at: shipped_at)

    expect(order.reload).to have_attributes(label_id: "lbl_123", tracking_number: "1ZTRACK", shipped_at: shipped_at)
  end
end
