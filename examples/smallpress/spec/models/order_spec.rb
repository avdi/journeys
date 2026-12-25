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

  it "lists its zines for the printer" do
    order = create_order(zine: create_zine(page_count: 24), quantity: 3)

    expect(order.print_items).to eq([ { title: "Moss Atlas", page_count: 24, quantity: 3 } ])
  end

  it "sends thin zines to the saddle-stitch vendor and thick ones to the perfect binder" do
    thin = create_order(zine: create_zine(page_count: 24))
    thick = create_order(zine: create_zine(page_count: 64))

    [ thin, thick ].each(&:record_printing)

    expect(thin.reload).to have_attributes(status: "printing", print_vendor: "staple-and-fold")
    expect(thick.reload).to have_attributes(status: "printing", print_vendor: "perfect-bound-press")
  end

  it "can be cancelled once it is paid, until it ships" do
    expect(create_order(status: "pending")).not_to be_cancellable
    expect(create_order(status: "printing")).to be_cancellable
    expect(create_order(status: "shipped")).not_to be_cancellable
    expect(create_order(status: "cancelled")).not_to be_cancellable
  end
end
