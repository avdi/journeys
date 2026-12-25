class Fulfillment
  include Journeys::Journey::Durable

  field :order_id, required: true

  snapshot print_run: PrintRun

  fail_on PaymentGateway::CardDeclined, reason: :card_declined

  def self.for_order(order)
    record = Record.find_by(order_id: order.id)
    record && find(record.id)
  end

  def cancellable? = !over?

  def cancel
    abandon!(:cancelled) unless over?
  end

  private

  stage def charge
    order = self.order
    charge_card(order_id:, amount_cents: order.total_cents, card_token: order.card_token, idempotency_key: order.reference)
    record_payment(order_id:, charge_id: need(:charge_id, order.reference))
  end

  stage def confirm
    record_printing(order_id:)
    send_confirmation(order_id:)
  end

  stage def print
    excurse(@print_run ||= PrintRun.new(order_id:))
  rescue Journeys::Journey::ChildFailed => failure
    start_cancellation(order_id:)
    fail!(failure.reason)
  end

  stage def ship
    order = self.order
    buy_label(order_id:, to: order.customer.shipping_address, weight_grams: order.weight_grams, idempotency_key: order.reference)
    label = need(:label, order.reference)
    record_shipment(order_id:, label_id: label.id, tracking_number: label.tracking_number, shipped_at: time_shipped)
  end

  docket payload: -> { { order_id: } }, unique_by: :order_id, guaranteed: true
  stage enact def send_shipping_notice!(order_id:) = mailer.shipped(orders.find(order_id)).deliver_later

  need(:order) { orders.find(order_id) }
  need(:charge_id) { |idempotency_key| gateway.find_charge(idempotency_key) }
  need(:label) { |idempotency_key| carrier.find_label(idempotency_key) }

  need(:now) { Time.current }
  need(:time_shipped, default_of: :now)

  companion(:orders) { Order }
  companion(:gateway) { PaymentGateway }
  companion(:mailer) { OrderMailer }
  companion(:carrier) { ShippingCarrier }
  companion(:cancellations) { Cancellation }

  docket unique_by: :order_id, to: Symbol
  transact def charge_card!(order_id:, amount_cents:, card_token:, idempotency_key:)
    gateway.charge(amount_cents:, card_token:, idempotency_key:).then { :charged }
  end

  docket unique_by: :order_id, to: Symbol
  transact def buy_label!(order_id:, to:, weight_grams:, idempotency_key:)
    carrier.buy_label(to:, weight_grams:, idempotency_key:).then { :bought }
  end

  enact def record_payment!(order_id:, charge_id:) = orders.find(order_id).record_payment(charge_id)
  enact def record_printing!(order_id:) = orders.find(order_id).record_printing

  docket given: { label_id: String, tracking_number: String, shipped_at: Time }
  enact def record_shipment!(order_id:, label_id:, tracking_number:, shipped_at:)
    orders.find(order_id).record_shipment(label_id:, tracking_number:, shipped_at:)
  end

  docket unique_by: :order_id
  enact def start_cancellation!(order_id:) = cancellations.start(order_id:)

  docket unique_by: :order_id
  enact def send_confirmation!(order_id:) = mailer.confirmation(orders.find(order_id)).deliver_later
end
