RSpec.describe Shipment, type: :journey do
  provide(:order) { create_order }
  provide(:weight_on_the_scale) { order.weight_grams }
  given { { order_id: order.id } }

  let(:purchased_label) { ShippingCarrier::PurchasedLabel.new(id: "lbl_123", tracking_number: "1ZTRACK") }
  let(:shipped_at) { Time.utc(2026, 3, 1, 9, 30) }

  travelog :default do
    traverse to: :buy_label
    provide buy_label: :bought, bought_label: purchased_label, time_shipped: shipped_at
    traverse
  end

  it "passes a parcel that weighs what its copies weigh" do
    walk(:weigh, expect: :buy_label)
  end

  it "fails when the parcel is light, and buys nothing" do
    provide weight_on_the_scale: 48

    run = walk(:weigh, expect: be_failed)

    expect(run.error).to eq(:parcel_short)
    expect(run).not_to have_enacted(:buy_label)
  end

  it "buys the label for the weight on the scale, and files it on the order" do
    provide weight_on_the_scale: 102, buy_label: :bought, bought_label: purchased_label, time_shipped: shipped_at

    run = walk(:buy_label, expect: :arrive)

    expect(run).to have_enacted(:buy_label).including(weight_grams: 102)
    expect(run).to have_enacted(:record_shipment)
      .with(order_id: order.id, label_id: "lbl_123", tracking_number: "1ZTRACK", shipped_at: shipped_at)
  end

  it "snags, holding the weight it read, while the carrier goes on limiting its rate" do
    provide(:buy_label) { raise ShippingCarrier::RateLimited }

    run = walk(:buy_label, expect: be_snagged)

    expect(run.error).to eq(:rate_limited)
    expect(run).to be_past_weigh
  end

  passthrough :weight_on_the_scale do
    accompany(:scale) { PackingScale }

    it "weighs the parcel at the packing desk" do
      PackingScale.simulate_missing_copy

      run = walk(:weigh, expect: be_failed)

      expect(run.error).to eq(:parcel_short)
    end
  end

  passthrough :order do
    accompany(:orders) { Order }

    it "reads the order by its id" do
      walk(:weigh, expect: :buy_label)
    end
  end

  passthrough :record_shipment do
    accompany(:orders) { Order }

    it "files the shipment on the order" do
      provide buy_label: :bought, bought_label: purchased_label, time_shipped: shipped_at

      walk(:buy_label)

      expect(order.reload).to have_attributes(label_id: "lbl_123", tracking_number: "1ZTRACK", shipped_at: shipped_at)
    end
  end

  it "arrives with the order shipped" do
    expect(retrace).to be_succeeded
  end
end
