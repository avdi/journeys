RSpec.describe ShippingCarrier do
  describe ".buy_label" do
    it "returns a label with an id and a tracking number" do
      label = ShippingCarrier.buy_label(to: "Robin Okafor\nPortland", weight_grams: 96)

      expect(label.id).to start_with("lbl_")
      expect(label.tracking_number).to be_present
    end

    it "buys a new label on every call" do
      2.times { ShippingCarrier.buy_label(to: "Robin Okafor\nPortland", weight_grams: 96) }

      expect(ShippingCarrier::Label.count).to eq(2)
    end

    it "answers a repeated idempotency key with the first label" do
      first, second = Array.new(2) { ShippingCarrier.buy_label(to: "Robin Okafor\nPortland", weight_grams: 96, idempotency_key: "SP-000001") }

      expect(second).to eq(first)
      expect(ShippingCarrier.find_label("SP-000001")).to eq(first)
      expect(ShippingCarrier.find_label("SP-000002")).to be_nil
      expect(ShippingCarrier::Label.count).to eq(1)
    end

    it "is rate limited for a while, then recovers" do
      ShippingCarrier.simulate_rate_limit

      expect { ShippingCarrier.buy_label(to: "Robin Okafor\nPortland", weight_grams: 96) }
        .to raise_error(ShippingCarrier::RateLimited)
      expect(ShippingCarrier.buy_label(to: "Robin Okafor\nPortland", weight_grams: 96).id).to start_with("lbl_")
    end
  end

  describe ".void_label" do
    it "voids a label" do
      label = ShippingCarrier.buy_label(to: "Robin Okafor\nPortland", weight_grams: 96)

      ShippingCarrier.void_label(label.id)

      expect(ShippingCarrier::Label.active).to be_empty
    end
  end
end
