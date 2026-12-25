class Fulfillment
  include Smallpress::OrderJourney

  FIRST_VENDOR = "staple-and-fold"
  SECOND_VENDOR = "perfect-bound-press"
  OUTAGES_ALLOWED = 2

  snapshot :print_outages, print_run: PrintRun, reprint_run: PrintRun

  fail_on PaymentGateway::CardDeclined, reason: :card_declined

  def cancellable? = !over?

  def cancel
    abandon!(:cancelled) unless over?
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

  stage def print
    case excurse(@print_run ||= PrintRun.new(order_id:, vendor: FIRST_VENDOR), on_error: :return)
    in Trouble(failed: true, reason: :print_rejected) then stage :reprint
    in Trouble(failed: true, reason:) then call_off(reason)
    in Trouble(reason: PrintVendor::Unavailable => outage, child:) if child.at?(:submit) then sit_out(outage)
    in Trouble(reason:) then error!(reason)
    in PrintRun => print_run then record_printing(order_id:, vendor: print_run.vendor)
    end
  end

  diversion def reprint
    reprint_run = excurse(@reprint_run ||= PrintRun.new(order_id:, vendor: SECOND_VENDOR))
    record_printing(order_id:, vendor: reprint_run.vendor)
  rescue ChildFailed => failure
    call_off(failure.reason)
  end

  def sit_out(outage)
    @print_outages = @print_outages.to_i + 1
    @print_outages > OUTAGES_ALLOWED ? stage(:reprint) : error!(outage)
  end

  def call_off(reason)
    start_cancellation(order_id:)
    fail!(reason)
  end

  stage def ship
    order = self.order
    buy_label(order_id:, to: order.customer.shipping_address, weight_grams: order.weight_grams, idempotency_key: order.reference)
    label = need(:label, order.reference) or error!(:label_not_found)
    record_shipment(order_id:, label_id: label.id, tracking_number: label.tracking_number, shipped_at: time_shipped)
  end

  docket payload: -> { { order_id: } }, unique_by: :order_id, guaranteed: true
  stage enact def send_shipping_notice!(order_id:) = mailer.shipped(orders.find(order_id)).deliver_later

  need(:charge_id) { |idempotency_key| gateway.find_charge(idempotency_key) }
  need(:label) { |idempotency_key| carrier.find_label(idempotency_key) }

  need(:time_shipped, default_of: :now)

  companion(:gateway, queries: %i[find_charge], transactions: %i[charge]) { PaymentGateway }
  companion(:carrier, queries: %i[find_label], transactions: %i[buy_label]) { ShippingCarrier }
  companion(:mailer, commands: %i[confirmation shipped]) { OrderMailer }
  companion(:cancellations, commands: %i[start]) { Cancellation }

  docket unique_by: :order_id, to: Symbol
  transact def charge_card!(order_id:, amount_cents:, card_token:, idempotency_key:)
    gateway.charge(amount_cents:, card_token:, idempotency_key:).then { :charged }
  end

  docket unique_by: :order_id, to: Symbol
  transact def buy_label!(order_id:, to:, weight_grams:, idempotency_key:)
    carrier.buy_label(to:, weight_grams:, idempotency_key:).then { :bought }
  end

  enact def record_payment!(order_id:, charge_id:) = orders.find(order_id).record_payment(charge_id)
  enact def record_printing!(order_id:, vendor:) = orders.find(order_id).record_printing(vendor)

  docket given: { label_id: String, tracking_number: String, shipped_at: Time }
  enact def record_shipment!(order_id:, label_id:, tracking_number:, shipped_at:)
    orders.find(order_id).record_shipment(label_id:, tracking_number:, shipped_at:)
  end

  docket unique_by: :order_id
  enact def start_cancellation!(order_id:) = cancellations.start(order_id:)

  docket unique_by: :order_id
  enact def send_confirmation!(order_id:) = mailer.confirmation(orders.find(order_id)).deliver_later
end
