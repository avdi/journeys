class CheckPrintJob
  MAX_POLL_ATTEMPTS = 240

  def initialize(order)
    @order = order
  end

  def call
    return unless order.status == "printing"

    case PrintVendor.status(order.print_job_id)
    when :done then finish_printing
    when :rejected then fail_order("The print vendor rejected the job")
    else keep_waiting
    end
  end

  private

  attr_reader :order

  def finish_printing
    order.update!(status: "printed")
    ShipOrderJob.perform_later(order.id)
  end

  def keep_waiting
    return fail_order("Printing took too long") if order.print_poll_attempts >= MAX_POLL_ATTEMPTS

    order.increment!(:print_poll_attempts)
    PollPrintJobJob.set(wait: PollPrintJobJob::INTERVAL).perform_later(order.id)
  end

  def fail_order(reason)
    order.update!(status: "failed", failure_reason: reason)
  end
end
