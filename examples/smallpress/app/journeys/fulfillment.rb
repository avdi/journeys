class Fulfillment
  include Journeys::Journey

  fail_on PaymentGateway::CardDeclined, reason: :card_declined

  def initialize(order)
    @order = order
  end

  private

  stage def charge
    charge_id = PaymentGateway.charge(amount_cents: @order.total_cents, card_token: @order.card_token)
    @order.update!(status: "paid", payment_charge_id: charge_id, paid_at: Time.current)
  end

  stage def send_to_printer
    SubmitPrintJobJob.perform_later(@order.id)
  end
end
