class Fulfillment
  include Journeys::Journey

  fail_on PaymentGateway::CardDeclined, reason: :card_declined

  def initialize(order_id:)
    @order_id = order_id
  end

  private

  stage def charge
    order = self.order
    charge_card(order_id: @order_id, amount_cents: order.total_cents, card_token: order.card_token, idempotency_key: order.reference)
    record_payment(order_id: @order_id, charge_id: need(:charge_id, order.reference))
  end

  stage def confirm
    record_printing(order_id: @order_id)
    send_confirmation(order_id: @order_id)
  end

  need(:order) { orders.find(@order_id) }
  need(:charge_id) { |idempotency_key| gateway.find_charge(idempotency_key) }

  companion(:orders) { Order }
  companion(:gateway) { PaymentGateway }
  companion(:mailer) { OrderMailer }

  docket unique_by: :order_id, to: Symbol
  transact def charge_card!(order_id:, amount_cents:, card_token:, idempotency_key:)
    gateway.charge(amount_cents:, card_token:, idempotency_key:).then { :charged }
  end

  enact def record_payment!(order_id:, charge_id:) = orders.find(order_id).record_payment(charge_id)
  enact def record_printing!(order_id:) = orders.find(order_id).record_printing

  docket unique_by: :order_id
  enact def send_confirmation!(order_id:) = mailer.confirmation(orders.find(order_id)).deliver_later
end
