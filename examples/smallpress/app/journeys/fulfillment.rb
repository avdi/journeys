class Fulfillment
  include Smallpress::OrderJourney

  FIRST_VENDOR = "staple-and-fold"
  SECOND_VENDOR = "perfect-bound-press"
  OUTAGES_ALLOWED = 2
  LABEL_RETRIES = { reason: :rate_limited, times: 3 }.freeze

  snapshot :print_outages, print_runs: [ PrintRun ], print_tally: PrintTally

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
    @print_runs ||= order.line_item_ids.map { |line_item_id| detach(PrintRun, line_item_id:, vendor: FIRST_VENDOR) }

    @print_tally ||= detach(PrintTally, order_id:, titles: @print_runs.size)
    @print_runs.each { |print_run| print_run.report_to = @print_tally.journey_handle }

    case rejoin([ *@print_runs, @print_tally ], on_error: :return)
    in Muster(troubled:)
      troubled.each { |trouble| answer(trouble) }
      stage :print
    in Array then nil
    end
  end

  def answer(trouble)
    case trouble
    in Trouble(child: PrintTally, reason: Wait) then error!(:print_report_lost) if @print_runs.all?(&:over?)
    in Trouble(failed: true, reason: :print_rejected, child:) if child.vendor == FIRST_VENDOR then send_elsewhere(child)
    in Trouble(failed: true, reason:) then call_off(reason)
    in Trouble(reason: PrintVendor::Unavailable => outage, child:) if child.vendor == FIRST_VENDOR && child.at?(:submit) then sit_out(outage, child)
    in Trouble(reason:) then error!(reason)
    end
  end

  def send_elsewhere(print_run)
    @print_runs[@print_runs.index(print_run)] = detach(PrintRun, line_item_id: print_run.line_item_id, vendor: SECOND_VENDOR)
  end

  def sit_out(outage, print_run)
    @print_outages = @print_outages.to_i + 1
    @print_outages > OUTAGES_ALLOWED ? send_elsewhere(print_run) : error!(outage)
  end

  def call_off(reason)
    start_cancellation(order_id:)
    fail!(reason)
  end

  stage def ship
    label = excurse(LabelPurchase, order_id:, retry_on: LABEL_RETRIES).label
    record_shipment(order_id:, label_id: label.id, tracking_number: label.tracking_number, shipped_at: time_shipped)
  rescue ChildFailed => failure
    error!(failure.reason)
  end

  docket payload: -> { { order_id: } }, unique_by: :order_id, guaranteed: true
  stage enact def send_shipping_notice!(order_id:) = mailer.shipped(orders.find(order_id)).deliver_later

  need(:charge_id) { |idempotency_key| gateway.find_charge(idempotency_key) }
  need(:time_shipped, default_of: :now)

  companion(:gateway, queries: %i[find_charge], transactions: %i[charge]) { PaymentGateway }
  companion(:mailer, commands: %i[confirmation shipped]) { OrderMailer }
  companion(:cancellations, commands: %i[start]) { Cancellation }

  docket unique_by: :order_id, to: Symbol
  transact def charge_card!(order_id:, amount_cents:, card_token:, idempotency_key:)
    gateway.charge(amount_cents:, card_token:, idempotency_key:).then { :charged }
  end

  enact def record_payment!(order_id:, charge_id:) = orders.find(order_id).record_payment(charge_id)

  docket given: { label_id: String, tracking_number: String, shipped_at: Time }
  enact def record_shipment!(order_id:, label_id:, tracking_number:, shipped_at:)
    orders.find(order_id).record_shipment(label_id:, tracking_number:, shipped_at:)
  end

  docket unique_by: :order_id
  enact def start_cancellation!(order_id:) = cancellations.start(order_id:)

  docket unique_by: :order_id
  enact def send_confirmation!(order_id:) = mailer.confirmation(orders.find(order_id)).deliver_later
end
