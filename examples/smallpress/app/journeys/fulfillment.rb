class Fulfillment
  include Journeys::Journey::Durable

  POLL_INTERVAL = 30.seconds
  PRINT_ALLOWANCE = 2.hours

  field :order_id, required: true

  snapshot :print_job_id, print_requested_at: Time

  fail_on PaymentGateway::CardDeclined, reason: :card_declined
  fail_on PrintVendor::Rejected, reason: :print_rejected

  def self.for_order(order)
    record = Record.find_by(order_id: order.id)
    record && find(record.id)
  end

  def cancellable? = past_charge? && !over?

  private

  stage def charge
    order = self.order
    charge_card(order_id:, amount_cents: order.total_cents, card_token: order.card_token, idempotency_key: order.reference)
    record_payment(order_id:, charge_id: need(:charge_id, order.reference))
  end

  stage def send_to_printer
    order = self.order
    submit_print_job(order_id:, order_reference: order.reference, items: order.print_items, idempotency_key: order.reference)
    @print_job_id = need(:print_job_id, order.reference)
    @print_requested_at = time_print_requested
    record_printing(order_id:)
    send_confirmation(order_id:)
  end

  stage def await_print
    wait for: POLL_INTERVAL

    case need(:print_status, @print_job_id)
    when :done then nil
    when :rejected then fail!(:print_rejected)
    else check_again
    end
  end

  stage def ship
    order = self.order
    buy_label(order_id:, to: order.customer.shipping_address, weight_grams: order.weight_grams, idempotency_key: order.reference)
    label = need(:label, order.reference)
    record_shipment(order_id:, label_id: label.id, tracking_number: label.tracking_number, shipped_at: time_shipped)
  end

  docket payload: -> { { order_id: } }, unique_by: :order_id, guaranteed: true
  stage enact def send_shipping_notice!(order_id:) = mailer.shipped(orders.find(order_id)).deliver_later

  def check_again
    fail!(:print_overdue) if time_print_checked - @print_requested_at > PRINT_ALLOWANCE
    stage :await_print
  end

  need(:order) { orders.find(order_id) }
  need(:charge_id) { |idempotency_key| gateway.find_charge(idempotency_key) }
  need(:print_job_id) { |idempotency_key| print_vendor.find_job(idempotency_key) }
  need(:print_status) { |print_job_id| print_vendor.status(print_job_id) }
  need(:label) { |idempotency_key| carrier.find_label(idempotency_key) }

  need(:now) { Time.current }
  need(:time_print_requested, default_of: :now)
  need(:time_print_checked, default_of: :now)
  need(:time_shipped, default_of: :now)

  companion(:orders) { Order }
  companion(:gateway) { PaymentGateway }
  companion(:print_vendor) { PrintVendor }
  companion(:mailer) { OrderMailer }
  companion(:carrier) { ShippingCarrier }

  docket unique_by: :order_id, to: Symbol
  transact def charge_card!(order_id:, amount_cents:, card_token:, idempotency_key:)
    gateway.charge(amount_cents:, card_token:, idempotency_key:).then { :charged }
  end

  docket unique_by: :order_id, to: Symbol
  transact def submit_print_job!(order_id:, order_reference:, items:, idempotency_key:)
    print_vendor.submit(order_reference:, items:, idempotency_key:).then { :submitted }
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
  enact def send_confirmation!(order_id:) = mailer.confirmation(orders.find(order_id)).deliver_later
end
