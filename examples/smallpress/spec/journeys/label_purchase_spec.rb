RSpec.describe LabelPurchase, type: :journey do
  provide(:order) { create_order }
  given { { order_id: order.id, weight_grams: 90 } }

  let(:purchased_label) { ShippingCarrier::PurchasedLabel.new(id: "lbl_123", tracking_number: "1ZTRACK") }

  travelog :default do
    traverse to: :buy
    provide buy_label: :bought, bought_label: purchased_label
    traverse
  end

  it "buys a label addressed to the customer, under the order's reference" do
    provide buy_label: :bought, bought_label: purchased_label

    run = walk(:buy, expect: :arrive)

    expect(run).to have_enacted(:buy_label).with(
      order_id: order.id, to: order.customer.shipping_address, weight_grams: 90, idempotency_key: order.reference
    )
  end

  it "holds the label it bought when it has finished" do
    run = retrace

    expect(run).to be_succeeded
    expect(run.label).to eq(purchased_label)
  end

  it "fails when the carrier limits its rate" do
    provide(:buy_label) { raise ShippingCarrier::RateLimited }

    run = walk(:buy, expect: be_failed)

    expect(run.error).to eq(:rate_limited)
  end

  passthrough :order do
    accompany(:orders) { Order }

    it "reads the order by its id" do
      provide buy_label: :bought, bought_label: purchased_label

      run = walk(:buy)

      expect(run).to have_enacted(:buy_label).with(
        order_id: order.id, to: order.customer.shipping_address, weight_grams: 90, idempotency_key: order.reference
      )
    end
  end

  passthrough :buy_label do
    accompany(:carrier) { ShippingCarrier }

    it "buys one label from the carrier" do
      provide bought_label: purchased_label

      walk(:buy)

      expect(ShippingCarrier::Label.sole)
        .to have_attributes(recipient: order.customer.shipping_address, weight_grams: 90, idempotency_key: order.reference)
    end
  end

  passthrough :bought_label do
    accompany(:carrier) { ShippingCarrier }

    let!(:label) { ShippingCarrier.buy_label(to: "anywhere", weight_grams: 90, idempotency_key: order.reference) }

    it "reads the label back from the carrier by the order's reference" do
      provide buy_label: :bought

      run = walk(:buy)

      expect(run.label).to eq(label)
    end

    it "snags while the carrier does not show the label" do
      ShippingCarrier::Label.delete_all
      provide buy_label: :bought

      run = walk(:buy, expect: be_snagged)

      expect(run.error).to eq(:label_not_found)
    end
  end
end
