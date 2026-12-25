RSpec.describe SubmitPrintJobJob do
  let(:order) { create_order }
  let(:service) { instance_double(SubmitPrintJob, call: nil) }

  before { allow(SubmitPrintJob).to receive(:new).with(order).and_return(service) }

  it "runs SubmitPrintJob for the order" do
    SubmitPrintJobJob.perform_now(order.id)

    expect(service).to have_received(:call)
  end

  it "retries when the service fails" do
    allow(service).to receive(:call).and_raise(PrintVendor::Unavailable)

    expect { SubmitPrintJobJob.perform_now(order.id) }.to have_enqueued_job(SubmitPrintJobJob).with(order.id)
  end
end
