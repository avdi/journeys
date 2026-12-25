RSpec.describe ShipOrderJob do
  let(:order) { create_order }
  let(:service) { instance_double(BuyShippingLabel, call: nil) }

  before { allow(BuyShippingLabel).to receive(:new).with(order).and_return(service) }

  it "runs BuyShippingLabel for the order" do
    ShipOrderJob.perform_now(order.id)

    expect(service).to have_received(:call)
  end

  it "retries when the service fails" do
    allow(service).to receive(:call).and_raise(ShippingCarrier::RateLimited)

    expect { ShipOrderJob.perform_now(order.id) }.to have_enqueued_job(ShipOrderJob).with(order.id)
  end
end
