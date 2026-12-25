class Fulfillment
  include Journeys::Journey

  fail_on PaymentGateway::CardDeclined, reason: :card_declined

  def initialize(order_id:)
    @order_id = order_id
  end

  private

  stage def charge
    order = self.order
    charge_id = gateway.charge(amount_cents: order.total_cents, card_token: order.card_token)
    order.record_payment(charge_id)
  end

  stage def confirm
    order = self.order
    order.record_printing
    mailer.confirmation(order).deliver_later
  end

  need(:order) { orders.find(@order_id) }

  companion(:orders) { Order }
  companion(:gateway) { PaymentGateway }
  companion(:mailer) { OrderMailer }
end
