class Fulfillment
  include Smallpress::OrderJourney

  FIRST_VENDOR = "staple-and-fold"
  SECOND_VENDOR = "perfect-bound-press"
  OUTAGES_ALLOWED = 2
  LABEL_RETRIES = { reason: :rate_limited, times: 3 }.freeze

  snapshot :print_outages, :parcel_weight_grams, print_runs: [ PrintRun ], print_tally: PrintTally

  def cancellable? = !over?

  def cancel
    abandon!(:cancelled) unless over?
  end

  private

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
    emit("print.sent_elsewhere", line_item_id: print_run.line_item_id, from: print_run.vendor, to: SECOND_VENDOR)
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

  stage def check_quality
    @parcel_weight_grams = weight_on_the_scale
    call_off(:parcel_short) if @parcel_weight_grams < order.weight_grams
  end

  stage def ship
    return stage(:check_quality) unless @parcel_weight_grams

    label = excurse(LabelPurchase, order_id:, weight_grams: @parcel_weight_grams, retry_on: LABEL_RETRIES).label
    record_shipment(order_id:, label_id: label.id, tracking_number: label.tracking_number, shipped_at: time_shipped)
  rescue ChildFailed => failure
    error!(failure.reason)
  end

  docket payload: -> { { order_id: } }, unique_by: :order_id, guaranteed: true
  stage enact def send_shipping_notice!(order_id:) = mailer.shipped(orders.find(order_id)).deliver_later

  need(:weight_on_the_scale) { scale.weigh(order_id) }
  need(:time_shipped, default_of: :now)

  companion(:scale, queries: %i[weigh]) { PackingScale }
  companion(:mailer, commands: %i[shipped]) { OrderMailer }
  companion(:cancellations, commands: %i[start]) { Cancellation }

  docket given: { label_id: String, tracking_number: String, shipped_at: Time }
  enact def record_shipment!(order_id:, label_id:, tracking_number:, shipped_at:)
    orders.find(order_id).record_shipment(label_id:, tracking_number:, shipped_at:)
  end

  docket unique_by: :order_id
  enact def start_cancellation!(order_id:) = cancellations.start(order_id:)
end
