class PrintRun
  include Smallpress::Journeying

  POLL_INTERVAL = 30.seconds
  ALLOWANCE = 2.hours
  VENDORS = { "staple-and-fold" => PrintVendor, "perfect-bound-press" => PerfectBoundPress }.freeze

  snapshot :order_id, :vendor, :job_id, requested_at: Time

  fail_on PrintVendor::Rejected, reason: :print_rejected

  attr_reader :vendor

  def initialize(order_id:, vendor:)
    @order_id = order_id
    @vendor = vendor
  end

  private

  stage def submit
    order = self.order
    submit_print_job(order_id: @order_id, order_reference: order.reference, items: order.print_items, idempotency_key: order.reference)
    @job_id = need(:print_job_id, order.reference) or error!(:print_job_not_found)
    @requested_at = time_print_requested
  end

  stage def await_print
    wait for: POLL_INTERVAL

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

  need(:order) { orders.find(@order_id) }
  need(:print_job_id) { |idempotency_key| print_vendor.find_job(idempotency_key) }
  need(:print_status) { |job_id| print_vendor.status(job_id) }

  need(:time_print_requested, default_of: :now)
  need(:time_print_checked, default_of: :now)

  companion(:print_vendor, queries: %i[find_job status], transactions: %i[submit]) { VENDORS.fetch(@vendor) }

  docket unique_by: :order_id, to: Symbol
  transact def submit_print_job!(order_id:, order_reference:, items:, idempotency_key:)
    print_vendor.submit(order_reference:, items:, idempotency_key:).then { :submitted }
  end
end
