class Fulfillment
  include Journeys::Journey

  def initialize(order)
    @order = order
  end

  private

  stage def charge
    ChargeCard.new(@order).call
  end

  stage def send_to_printer
    SubmitPrintJobJob.perform_later(@order.id) if @order.status == "paid"
  end
end
