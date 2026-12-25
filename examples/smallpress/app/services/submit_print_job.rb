class SubmitPrintJob
  SADDLE_STITCH_PAGE_LIMIT = 48

  def initialize(order)
    @order = order
  end

  def call
    return unless order.status == "paid"

    job_id = PrintVendor.submit(order_reference: order.reference, items: print_items)
    order.update!(
      status: "printing",
      print_vendor: vendor_name,
      print_job_id: job_id,
      print_requested_at: Time.current,
      print_poll_attempts: 0
    )
    OrderMailer.confirmation(order).deliver_later
    PollPrintJobJob.set(wait: PollPrintJobJob::INTERVAL).perform_later(order.id)
  end

  private

  attr_reader :order

  def print_items
    order.line_items.map do |item|
      { title: item.zine.title, page_count: item.zine.page_count, quantity: item.quantity }
    end
  end

  def vendor_name
    thick_zine? ? "perfect-bound-press" : "staple-and-fold"
  end

  def thick_zine?
    order.line_items.any? { |item| item.zine.page_count > SADDLE_STITCH_PAGE_LIMIT }
  end
end
