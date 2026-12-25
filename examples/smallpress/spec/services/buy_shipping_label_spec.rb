RSpec.describe BuyShippingLabel do
  let(:order) { create_order(status: "printed") }
  let(:label) { ShippingCarrier::PurchasedLabel.new(id: "lbl_123", tracking_number: "1ZTRACK") }

  before { allow(ShippingCarrier).to receive(:buy_label).and_return(label) }

  it "buys a label addressed to the customer" do
    expect(ShippingCarrier).to receive(:buy_label)
      .with(to: order.customer.shipping_address, weight_grams: order.weight_grams)
      .and_return(label)

    BuyShippingLabel.new(order).call
  end

  it "marks the order shipped with its tracking number" do
    freeze_time do
      BuyShippingLabel.new(order).call

      expect(order.reload).to have_attributes(
        status: "shipped", label_id: "lbl_123", tracking_number: "1ZTRACK", shipped_at: Time.current
      )
    end
  end

  it "emails the shipping notice" do
    expect { BuyShippingLabel.new(order).call }.to have_enqueued_mail(OrderMailer, :shipped).with(order)
  end

  it "does not buy a second label" do
    order.update!(label_id: "lbl_123")

    expect(ShippingCarrier).not_to receive(:buy_label)

    BuyShippingLabel.new(order).call
  end

  it "does not ship an order that is not printed" do
    order.update!(status: "cancelled")

    expect(ShippingCarrier).not_to receive(:buy_label)

    BuyShippingLabel.new(order).call
  end
end
