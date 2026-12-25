RSpec.describe Order do
  it "rejects an unknown status" do
    order = create_order
    order.status = "lost"

    expect(order).not_to be_valid
  end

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

      expect(order.reload).to have_attributes(status: "paid", payment_charge_id: "ch_123", paid_at: Time.current)
    end
  end

  it "can be cancelled once it is paid, until it ships" do
    expect(create_order(status: "pending")).not_to be_cancellable
    expect(create_order(status: "printing")).to be_cancellable
    expect(create_order(status: "shipped")).not_to be_cancellable
    expect(create_order(status: "cancelled")).not_to be_cancellable
  end
end
