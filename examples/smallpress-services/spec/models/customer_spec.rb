RSpec.describe Customer do
  it "formats a shipping address" do
    customer = create_customer

    expect(customer.shipping_address).to eq("Robin Okafor\n12 Letterpress Lane\nPortland, OR 97214\nUS")
  end
end
