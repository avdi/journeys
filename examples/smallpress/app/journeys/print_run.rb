class PrintRun
  include Smallpress::Journeying

  ALLOWANCE = 2.hours
  VENDORS = { "staple-and-fold" => PrintVendor, "perfect-bound-press" => PerfectBoundPress }.freeze

  snapshot :line_item_id, :vendor, :job_id, due_at: Time
  snapshot report_to: { persist: false }

  snapshot_version 2
  snapshot_upcast(from: 1, to: 2) do |members|
    requested_at = Time.iso8601(members.fetch(:requested_at))
    members.except(:requested_at).merge(due_at: (requested_at + ALLOWANCE).iso8601(9))
  end

  fail_on PrintVendor::Rejected, reason: :print_rejected

  Printed = Data.define(:line_item_id, :vendor) do
    def initialize(line_item_id:, vendor:) = super(line_item_id:, vendor: -vendor)
  end

  attr_reader :line_item_id, :vendor
  attr_writer :report_to

  def initialize(line_item_id:, vendor:, report_to: nil)
    @line_item_id = line_item_id
    @vendor = vendor
    @report_to = report_to
  end

  private

  stage def submit
    item = need(:line_item, @line_item_id)
    submit_print_job(line_item_id: @line_item_id, order_reference: item.order.reference, items: [ item.print_item ], idempotency_key: item.reference)
    @job_id = need(:print_job_id, item.reference) or error!(:print_job_not_found)
    @due_at = time_print_requested + ALLOWANCE
  end

  stage def await_print
    wait for: poll_interval

    case need(:print_status, @job_id)
    when :done then nil
    when :rejected then fail!(:print_rejected)
    else check_again
    end
  end

  stage def report
    post(Printed.new(line_item_id: @line_item_id, vendor: @vendor), to: @report_to || error!(:nowhere_to_report))
  end

  def check_again
    fail!(:print_overdue) if time_print_checked > @due_at
    stage :await_print
  end

  need(:line_item) { |id| line_items.find(id) }
  need(:print_job_id) { |idempotency_key| print_vendor.find_job(idempotency_key) }
  need(:print_status) { |job_id| print_vendor.status(job_id) }
  need(:poll_interval) { settings.poll_interval }

  need(:time_print_requested, default_of: :now)
  need(:time_print_checked, default_of: :now)

  companion(:line_items, queries: %i[find]) { LineItem }
  companion(:settings, queries: %i[poll_interval]) { Rails.configuration.x.print_run }
  companion(:print_vendor, queries: %i[find_job status], transactions: %i[submit]) { VENDORS.fetch(@vendor) }

  docket unique_by: :line_item_id, to: Symbol
  transact def submit_print_job!(line_item_id:, order_reference:, items:, idempotency_key:)
    print_vendor.submit(order_reference:, items:, idempotency_key:).then { :submitted }
  end
end
