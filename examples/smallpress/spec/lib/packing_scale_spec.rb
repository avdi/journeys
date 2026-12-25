RSpec.describe PackingScale do
  let(:order) { create_order }

  it "weighs a parcel at what its order's copies weigh" do
    expect(described_class.weigh(order.id)).to eq(96)
  end

  it "weighs a parcel one copy light when a copy is left out of it" do
    described_class.simulate_missing_copy

    expect(described_class.weigh(order.id)).to eq(48)
    expect(described_class.weigh(order.id)).to eq(96)
  end
end
