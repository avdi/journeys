class Fulfillment
  include Journeys::Journey::Durable

  field :order_id, required: true

  fail_on PaymentGateway::CardDeclined, reason: :card_declined

  def self.for_order(order)
    record = Record.find_by(order_id: order.id)
    record && find(record.id)
  end

  private

  stage def charge
    order = need(:order) { orders.find(order_id) }
    charge_card(order_id:, amount_cents: order.total_cents, card_token: order.card_token, idempotency_key: order.reference)
    charge_id = need(:charge_id, order.reference) { |idempotency_key| gateway.find_charge(idempotency_key) }
    record_payment(order_id:, charge_id:)
  end

  stage def send_to_printer
    request_printing(order_id:)
  end

  companion(:orders) { Order }
  companion(:gateway) { PaymentGateway }
  companion(:print_queue) { SubmitPrintJobJob }

  docket unique_by: :order_id, to: Symbol
  transact def charge_card!(order_id:, amount_cents:, card_token:, idempotency_key:)
    gateway.charge(amount_cents:, card_token:, idempotency_key:).then { :charged }
  end

  enact def record_payment!(order_id:, charge_id:) = orders.find(order_id).record_payment(charge_id)

  enact def request_printing!(order_id:) = print_queue.perform_later(order_id)
end
