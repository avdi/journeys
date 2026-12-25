class Fulfillment
  include Journeys::Journey

  fail_on PaymentGateway::CardDeclined, reason: :card_declined

  def initialize(order)
    @order = order
  end

  private

  stage def charge
    charge_id = PaymentGateway.charge(amount_cents: @order.total_cents, card_token: @order.card_token)
    @order.record_payment(charge_id)
  end

  stage def confirm
    @order.record_printing
    OrderMailer.confirmation(@order).deliver_later
  end
end
