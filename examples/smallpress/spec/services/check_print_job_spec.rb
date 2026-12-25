RSpec.describe CheckPrintJob do
  let(:order) { create_order(status: "printing", print_job_id: "pj_123") }

  def vendor_reports(status)
    allow(PrintVendor).to receive(:status).with("pj_123").and_return(status)
  end

  context "when the vendor is done" do
    before { vendor_reports(:done) }

    it "marks the order printed" do
      CheckPrintJob.new(order).call

      expect(order.reload.status).to eq("printed")
    end

    it "hands the order over for shipping" do
      expect { CheckPrintJob.new(order).call }.to have_enqueued_job(ShipOrderJob).with(order.id)
    end
  end

  context "when the vendor is still working" do
    before { vendor_reports(:printing) }

    it "counts the attempt and checks again in 30 seconds" do
      freeze_time do
        expect { CheckPrintJob.new(order).call }
          .to have_enqueued_job(PollPrintJobJob).with(order.id).at(30.seconds.from_now)
      end

      expect(order.reload.print_poll_attempts).to eq(1)
    end

    it "fails the order after too many attempts" do
      order.update!(print_poll_attempts: CheckPrintJob::MAX_POLL_ATTEMPTS)

      expect { CheckPrintJob.new(order).call }.not_to have_enqueued_job(PollPrintJobJob)

      expect(order.reload).to have_attributes(status: "failed", failure_reason: "Printing took too long")
    end
  end

  it "fails the order when the vendor rejects the job" do
    vendor_reports(:rejected)

    CheckPrintJob.new(order).call

    expect(order.reload.status).to eq("failed")
  end

  it "stops checking an order that is no longer printing" do
    order.update!(status: "cancelled")

    expect(PrintVendor).not_to receive(:status)

    expect { CheckPrintJob.new(order).call }.not_to have_enqueued_job
  end
end
