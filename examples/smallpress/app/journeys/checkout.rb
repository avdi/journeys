class Checkout
  include Smallpress::OrderJourney

  fail_on PaymentGateway::CardDeclined, reason: :card_declined

  def cancellable? = !over?

  def cancel(reason = :cancelled)
    abandon!(reason) unless over?
  end

  private

  stage def charge
    order = self.order
    charge_card(order_id:, amount_cents: order.total_cents, card_token: order.card_token, idempotency_key: order.reference)
    charge_id = need(:charge_id, order.reference) or error!(:charge_not_found)
    record_payment(order_id:, charge_id:)
  end

  stage def confirm
    send_confirmation(order_id:)
  end

  stage def hand_over
    relay(Fulfillment, order_id:)
  end

  need(:charge_id) { |idempotency_key| gateway.find_charge(idempotency_key) }

  companion(:gateway, queries: %i[find_charge], transactions: %i[charge]) { PaymentGateway }
  companion(:mailer, commands: %i[confirmation]) { OrderMailer }

  docket unique_by: :order_id, to: Symbol
  transact def charge_card!(order_id:, amount_cents:, card_token:, idempotency_key:)
    gateway.charge(amount_cents:, card_token:, idempotency_key:).then { :charged }
  end

  enact def record_payment!(order_id:, charge_id:) = orders.find(order_id).record_payment(charge_id)

  docket unique_by: :order_id
  enact def send_confirmation!(order_id:) = mailer.confirmation(orders.find(order_id)).deliver_later
end
