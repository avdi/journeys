class Cancellation
  include Smallpress::OrderJourney

  def self.start(order_id:)
    Record.exists?(order_id:) || new(order_id:).launch
  end

  private

  docket payload: -> { { order_id: } }, unique_by: :order_id
  stage enact def end_checkout!(order_id:) = checkouts.for_order(orders.find(order_id))&.cancel

  docket payload: -> { { order_id: } }, unique_by: :order_id
  stage enact def end_fulfillment!(order_id:) = fulfillments.for_order(orders.find(order_id))&.cancel

  stage def refund
    charge_id = need(:charge_id, order.reference)
    refund_charge(order_id:, charge_id:) if charge_id
  end

  stage def void
    label = need(:label, order.reference)
    void_unless_already_void(label) if label
  end

  def void_unless_already_void(label)
    void_label(order_id:, label_id: label.id)
  rescue ActiveRecord::RecordNotFound
    nil
  end

  stage def close
    record_cancellation(order_id:, cancelled_at: time_cancelled)
    send_cancellation_notice(order_id:)
  end

  need(:charge_id) { |idempotency_key| gateway.find_charge(idempotency_key) }
  need(:label) { |idempotency_key| carrier.find_label(idempotency_key) }

  need(:time_cancelled, default_of: :now)

  companion(:checkouts, queries: %i[for_order]) { Checkout }
  companion(:fulfillments, queries: %i[for_order]) { Fulfillment }
  companion(:gateway, queries: %i[find_charge], transactions: %i[refund]) { PaymentGateway }
  companion(:carrier, queries: %i[find_label], transactions: %i[void_label]) { ShippingCarrier }
  companion(:mailer, commands: %i[cancelled]) { OrderMailer }

  docket unique_by: :order_id, to: Symbol
  transact def refund_charge!(order_id:, charge_id:)
    gateway.refund(charge_id).then { :refunded }
  end

  docket unique_by: :order_id, to: Symbol
  transact def void_label!(order_id:, label_id:) = carrier.void_label(label_id).then { :voided }

  docket given: { cancelled_at: Time }
  enact def record_cancellation!(order_id:, cancelled_at:) = orders.find(order_id).record_cancellation(cancelled_at)

  docket unique_by: :order_id, guaranteed: true
  enact def send_cancellation_notice!(order_id:) = mailer.cancelled(orders.find(order_id)).deliver_later
end
