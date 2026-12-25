class PrintRun
  include Smallpress::Journeying

  ALLOWANCE = 2.hours
  VENDORS = { "staple-and-fold" => PrintVendor, "perfect-bound-press" => PerfectBoundPress }.freeze

  snapshot :line_item_id, :vendor, :job_id, requested_at: Time

  fail_on PrintVendor::Rejected, reason: :print_rejected

  attr_reader :line_item_id, :vendor

  def initialize(line_item_id:, vendor:)
    @line_item_id = line_item_id
    @vendor = vendor
  end

  private

  stage def submit
    item = need(:line_item, @line_item_id)
    submit_print_job(line_item_id: @line_item_id, order_reference: item.order.reference, items: [ item.print_item ], idempotency_key: item.reference)
    @job_id = need(:print_job_id, item.reference) or error!(:print_job_not_found)
    @requested_at = time_print_requested
  end

  stage def await_print
    wait for: Rails.configuration.x.print_run.poll_interval

    case need(:print_status, @job_id)
    when :done then nil
    when :rejected then fail!(:print_rejected)
    else check_again
    end
  end

  def check_again
    fail!(:print_overdue) if time_print_checked - @requested_at > ALLOWANCE
    stage :await_print
  end

  need(:line_item) { |id| line_items.find(id) }
  need(:print_job_id) { |idempotency_key| print_vendor.find_job(idempotency_key) }
  need(:print_status) { |job_id| print_vendor.status(job_id) }

  need(:time_print_requested, default_of: :now)
  need(:time_print_checked, default_of: :now)

  companion(:line_items, queries: %i[find]) { LineItem }
  companion(:print_vendor, queries: %i[find_job status], transactions: %i[submit]) { VENDORS.fetch(@vendor) }

  docket unique_by: :line_item_id, to: Symbol
  transact def submit_print_job!(line_item_id:, order_reference:, items:, idempotency_key:)
    print_vendor.submit(order_reference:, items:, idempotency_key:).then { :submitted }
  end
end
