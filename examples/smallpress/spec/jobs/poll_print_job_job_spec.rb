RSpec.describe PollPrintJobJob do
  let(:order) { create_order }
  let(:service) { instance_double(CheckPrintJob, call: nil) }

  before { allow(CheckPrintJob).to receive(:new).with(order).and_return(service) }

  it "runs CheckPrintJob for the order" do
    PollPrintJobJob.perform_now(order.id)

    expect(service).to have_received(:call)
  end

  it "retries when the service fails" do
    allow(service).to receive(:call).and_raise(PrintVendor::Unavailable)

    expect { PollPrintJobJob.perform_now(order.id) }.to have_enqueued_job(PollPrintJobJob).with(order.id)
  end
end
