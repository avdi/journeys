RSpec.describe "Fulfilling an order" do
  let(:customer) { create_customer }
  let(:zine) { create_zine }

  it "takes a placed order to the customer's door" do
    post orders_path, params: { order: { customer_id: customer.id, card_token: "tok_visa", quantities: { zine.id => 2 } } }
    order = Order.last

    work_off_due_jobs
    get order_path(order)
    expect(response.body).to include("Your zines are being printed.")

    travel PrintVendor.turnaround + 1.second
    work_off_due_jobs
    get order_path(order)

    label = ShippingCarrier::Label.sole
    expect(response.body).to include("Your order is on its way. Tracking number: #{label.tracking_number}")
  end
end
