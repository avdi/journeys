RSpec.describe PrintVendor do
  let(:items) { [ { title: "Moss Atlas", page_count: 24, quantity: 2 } ] }

  describe ".submit" do
    it "accepts a job and returns its id" do
      job_id = PrintVendor.submit(order_reference: "SP-000001", items: items)

      expect(PrintVendor::Job.find_by!(reference: job_id).order_reference).to eq("SP-000001")
    end

    it "answers a repeated idempotency key with the first job" do
      first, second = Array.new(2) { PrintVendor.submit(order_reference: "SP-000001", items: items, idempotency_key: "SP-000001") }

      expect(second).to eq(first)
      expect(PrintVendor.find_job("SP-000001")).to eq(first)
      expect(PrintVendor.find_job("SP-000002")).to be_nil
      expect(PrintVendor::Job.count).to eq(1)
    end

    it "rejects a zine whose pages do not fill whole sheets" do
      odd_items = [ { title: "Misprint", page_count: 10, quantity: 1 } ]

      expect { PrintVendor.submit(order_reference: "SP-000001", items: odd_items) }
        .to raise_error(PrintVendor::Rejected)
    end

    it "is unavailable during an outage, then recovers" do
      PrintVendor.simulate_outage(calls: 2)

      2.times do
        expect { PrintVendor.submit(order_reference: "SP-000001", items: items) }
          .to raise_error(PrintVendor::Unavailable)
      end
      expect(PrintVendor.submit(order_reference: "SP-000001", items: items)).to start_with("pj_")
    end
  end

  describe ".status" do
    let(:job_id) { PrintVendor.submit(order_reference: "SP-000001", items: items) }

    it "moves from queued through printing to done over the turnaround time" do
      freeze_time
      expect(PrintVendor.status(job_id)).to eq(:queued)

      travel PrintVendor.turnaround / 2
      expect(PrintVendor.status(job_id)).to eq(:printing)

      travel PrintVendor.turnaround / 2
      expect(PrintVendor.status(job_id)).to eq(:done)
    end

    it "reports a job the vendor rejected after accepting it" do
      PrintVendor.reject(job_id)

      expect(PrintVendor.status(job_id)).to eq(:rejected)
    end

    it "is unavailable during an outage" do
      job_id
      PrintVendor.simulate_outage

      expect { PrintVendor.status(job_id) }.to raise_error(PrintVendor::Unavailable)
      expect(PrintVendor.status(job_id)).to eq(:queued)
    end
  end

  describe PerfectBoundPress do
    let(:odd_items) { [ { title: "Misprint", page_count: 10, quantity: 1 } ] }

    it "takes any even page count" do
      expect(PerfectBoundPress.submit(order_reference: "SP-000001", items: odd_items)).to start_with("pj_")
      expect { PerfectBoundPress.submit(order_reference: "SP-000001", items: [ { title: "Errata Slip", page_count: 7, quantity: 1 } ]) }
        .to raise_error(PrintVendor::Rejected)
    end

    it "keeps its own jobs, under the same idempotency key" do
      first = PrintVendor.submit(order_reference: "SP-000001", items: items, idempotency_key: "SP-000001")
      second = PerfectBoundPress.submit(order_reference: "SP-000001", items: items, idempotency_key: "SP-000001")

      expect(second).not_to eq(first)
      expect(PerfectBoundPress.find_job("SP-000001")).to eq(second)
      expect { PrintVendor.status(second) }.to raise_error(ActiveRecord::RecordNotFound)
    end

    it "has its own outages" do
      PrintVendor.simulate_outage

      expect(PerfectBoundPress.submit(order_reference: "SP-000001", items: items)).to start_with("pj_")
    end
  end
end
