class Fulfillment
  include Smallpress::OrderJourney

  FIRST_VENDOR = "staple-and-fold"
  SECOND_VENDOR = "perfect-bound-press"
  OUTAGES_ALLOWED = 2

  snapshot :print_outages, print_runs: [ PrintRun ], print_tally: PrintTally, shipment: Shipment

  def cancellable? = !over?

  def cancel(reason = :cancelled)
    abandon!(reason) unless over?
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

  diversion def check_quality = stage(:ship)

  stage def ship
    case excurse(@shipment ||= Shipment.new(order_id:), on_error: :return)
    in Trouble(failed: true, reason:) then call_off(reason)
    in Trouble(child:) then error!(child.error)
    in Shipment then nil
    end
  end

  docket payload: -> { { order_id: } }, unique_by: :order_id, guaranteed: true
  stage enact def send_shipping_notice!(order_id:) = mailer.shipped(orders.find(order_id)).deliver_later

  companion(:mailer, commands: %i[shipped]) { OrderMailer }
  companion(:cancellations, commands: %i[start]) { Cancellation }

  docket unique_by: :order_id
  enact def start_cancellation!(order_id:) = cancellations.start(order_id:)
end
