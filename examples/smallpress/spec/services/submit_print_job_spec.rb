RSpec.describe SubmitPrintJob do
  let(:zine) { create_zine(title: "Moss Atlas", page_count: 24) }
  let(:order) { create_order(status: "paid", zine: zine, quantity: 2) }

  before { allow(PrintVendor).to receive(:submit).and_return("pj_123") }

  it "submits the order's zines to the print vendor" do
    expect(PrintVendor).to receive(:submit).with(
      order_reference: order.reference,
      items: [ { title: "Moss Atlas", page_count: 24, quantity: 2 } ]
    )

    SubmitPrintJob.new(order).call
  end

  it "marks the order as printing" do
    travel_to Time.zone.local(2026, 3, 1, 9, 0) do
      SubmitPrintJob.new(order).call

      expect(order.reload).to have_attributes(status: "printing", print_requested_at: Time.current)
    end
  end

  it "sends thin zines to the saddle-stitch vendor and thick ones to the perfect binder" do
    thick_order = create_order(status: "paid", zine: create_zine(page_count: 64))

    SubmitPrintJob.new(order).call
    SubmitPrintJob.new(thick_order).call

    expect(order.reload.print_vendor).to eq("staple-and-fold")
    expect(thick_order.reload.print_vendor).to eq("perfect-bound-press")
  end

  it "emails the order confirmation" do
    expect { SubmitPrintJob.new(order).call }
      .to have_enqueued_mail(OrderMailer, :confirmation).with(order)
  end

  it "schedules the first check on the print job" do
    freeze_time do
      expect { SubmitPrintJob.new(order).call }
        .to have_enqueued_job(PollPrintJobJob).with(order.id).at(30.seconds.from_now)
    end
  end

  it "does nothing for an order that is not paid" do
    order.update!(status: "cancelled")

    expect(PrintVendor).not_to receive(:submit)

    SubmitPrintJob.new(order).call
  end
end
