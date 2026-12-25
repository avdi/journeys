RSpec.describe PrintRun, type: :journey do
  provide(:line_item) { create_order.line_items.sole }
  provide(:poll_interval) { 30 }
  given { { line_item_id: line_item.id, vendor: "staple-and-fold", report_to: tally } }

  let(:tally) { Journeys::Journey::Handle.new("PrintTally") }

  let(:requested_at) { Time.utc(2026, 3, 1, 9, 0) }
  let(:job_id) { "pj_123" }
  let(:print_items) { [ { title: "Moss Atlas", page_count: 24, quantity: 2 } ] }
  let(:order_reference) { line_item.order.reference }

  travelog :default do
    traverse to: :submit
    provide submit_print_job: :submitted, print_job_id: job_id, time_print_requested: requested_at
    traverse to: :await_print
    continue
    checkpoint :waiting_for_the_printer
    elapse 30
    provide print_status: :done
    traverse
  end

  it "submits one title to the print vendor, under the line item's reference" do
    provide submit_print_job: :submitted, print_job_id: job_id, time_print_requested: requested_at

    run = walk(:submit, expect: :await_print)

    expect(run).to have_enacted(:submit_print_job)
      .with(line_item_id: line_item.id, order_reference:, items: print_items, idempotency_key: line_item.reference)
  end

  it "fails when the vendor rejects the job" do
    provide(:submit_print_job) { raise PrintVendor::Rejected }

    run = walk(:submit, expect: be_failed)

    expect(run.error).to eq(:print_rejected)
  end

  it "waits 30 seconds before it asks the vendor" do
    run = walk(:await_print, expect: be_waiting)

    expect(run.waiting_on.wake_at).to eq(clock.now + 30)
  end

  it "waits for as long as it is told to" do
    provide poll_interval: 5

    run = walk(:await_print, expect: be_waiting)

    expect(run.waiting_on.wake_at).to eq(clock.now + 5)
  end

  it "asks about the job that was submitted, and waits again while it prints" do
    retrace(to: :waiting_for_the_printer)
    elapse 30
    provide(:print_status, "pj_123") { :printing }
    provide(:time_print_checked) { requested_at + 30 }

    continue(expect: :await_print)
    run = continue(expect: be_waiting)

    expect(run.waiting_on.wake_at).to eq(clock.now + 30)
  end

  it "goes on to report when the vendor is done" do
    retrace(to: :waiting_for_the_printer)
    elapse 30
    provide(:print_status, "pj_123") { :done }

    continue(expect: :report)
  end

  it "posts what it printed, and where, to the handle it was given" do
    run = walk(:report, expect: :arrive)

    expect(run.journey_courier.held_for(tally)).to eq([ PrintRun::Printed.new(line_item_id: line_item.id, vendor: "staple-and-fold") ])
    expect(run.traverse).to be_succeeded
  end

  it "snags when it has nowhere to report" do
    run = walk(:report, given: { report_to: nil }, expect: be_snagged)

    expect(run.error).to eq(:nowhere_to_report)
  end

  it "fails when the vendor rejects the job after taking it" do
    retrace(to: :waiting_for_the_printer)
    elapse 30
    provide(:print_status, "pj_123") { :rejected }

    run = continue(expect: be_failed)

    expect(run.error).to eq(:print_rejected)
  end

  it "fails when printing takes more than two hours" do
    retrace(to: :waiting_for_the_printer)
    elapse 30
    provide(:print_status, "pj_123") { :printing }
    provide(:time_print_checked) { requested_at + 2.hours + 1.second }

    run = continue(expect: be_failed)

    expect(run.error).to eq(:print_overdue)
  end

  it "snags when the vendor does not answer, and asks again when driven again" do
    retrace(to: :waiting_for_the_printer)
    elapse 30
    fail_at(:print_status, with: PrintVendor::Unavailable, once: true)
    provide(:print_status, "pj_123") { :done }

    continue(expect: be_snagged)
    continue(expect: be_waiting)
    elapse 30
    continue(expect: :report)
  end

  passthrough :poll_interval do
    accompany(:settings) { Rails.configuration.x.print_run }

    it "waits for as long as the configuration of the app says" do
      run = walk(:await_print, expect: be_waiting)

      expect(run.waiting_on.wake_at).to eq(clock.now + Rails.configuration.x.print_run.poll_interval)
    end
  end

  passthrough :line_item do
    accompany(:line_items) { LineItem }

    it "reads the line item by its id" do
      provide submit_print_job: :submitted, print_job_id: job_id, time_print_requested: requested_at

      run = walk(:submit)

      expect(run).to have_enacted(:submit_print_job)
        .with(line_item_id: line_item.id, order_reference:, items: print_items, idempotency_key: line_item.reference)
    end
  end

  passthrough :submit_print_job do
    accompany(:print_vendor) { PrintVendor }

    it "submits one job to the vendor" do
      provide print_job_id: job_id, time_print_requested: requested_at

      walk(:submit)

      expect(PrintVendor::Job.sole).to have_attributes(order_reference:, idempotency_key: line_item.reference)
    end
  end

  passthrough :print_job_id do
    accompany(:print_vendor) { PrintVendor }

    let!(:job_id) { PrintVendor.submit(order_reference:, items: print_items, idempotency_key: line_item.reference) }

    it "reads the job id back from the vendor and asks about that job" do
      provide submit_print_job: :submitted, time_print_requested: requested_at
      walk(:submit)
      continue(expect: be_waiting)
      elapse 30
      provide(:print_status, job_id) { :done }

      continue(expect: :report)
    end

    it "snags while the vendor does not show the job" do
      PrintVendor::Job.delete_all
      provide submit_print_job: :submitted

      run = walk(:submit, expect: be_snagged)

      expect(run.error).to eq(:print_job_not_found)
    end
  end

  passthrough :print_status do
    accompany(:print_vendor) { PrintVendor }

    let(:job_id) { PrintVendor.submit(order_reference:, items: print_items) }

    before { PrintVendor::Job.find_by!(reference: job_id).update!(created_at: 1.day.ago) }

    it "asks the vendor about the job" do
      retrace(to: :waiting_for_the_printer)
      elapse 30

      continue(expect: :report)
    end
  end
end
