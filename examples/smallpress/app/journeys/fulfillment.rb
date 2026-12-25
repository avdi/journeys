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
    charge_card(order_id:, amount_cents: order.total_cents, card_token: order.card_token)
  end

  stage def send_to_printer
    request_printing(order_id:)
  end

  companion(:orders) { Order }
  companion(:gateway) { PaymentGateway }
  companion(:print_queue) { SubmitPrintJobJob }

  docket to: Symbol
  transact def charge_card!(order_id:, amount_cents:, card_token:)
    charge_id = gateway.charge(amount_cents:, card_token:)
    orders.find(order_id).record_payment(charge_id)
    :charged
  end

  enact def request_printing!(order_id:) = print_queue.perform_later(order_id)
end
