class AccountClosure
  include Journeys::Durable
  include Smallpress::Journeying

  REASON = :account_closed

  field :customer_id, required: true

  def self.start(customer_id:)
    Record.exists?(customer_id:) || new(customer_id:).launch
  end

  private

  docket payload: -> { { customer_id:, closed_at: time_closed } }, given: { closed_at: Time }, unique_by: :customer_id
  stage enact def close!(customer_id:, closed_at:) = customers.find(customer_id).close(closed_at)

  stage def end_runs
    order_ids_in_flight.each do |order_id|
      end_checkout(order_id:)
      end_fulfillment(order_id:)
    rescue Journeys::FaultyRecordError
      emit("account_closure.run_unloadable", order_id:)
    end
  end

  stage def cancel_orders
    order_ids_ended.each { |order_id| start_cancellation(order_id:) }
  end

  need(:order_ids_in_flight) do
    order_ids = customer_order_ids
    run_families.flat_map { |runs| runs.order_ids_in_flight(order_ids) }.uniq
  end

  need(:order_ids_ended) do
    order_ids = customer_order_ids
    run_families.flat_map { |runs| runs.order_ids_abandoned(order_ids, REASON) }.uniq
  end

  need(:customer_order_ids) { customers.find(customer_id).order_ids }
  need(:time_closed, default_of: :now)

  def run_families = [ checkouts, fulfillments ]

  companion(:customers, queries: %i[find]) { Customer }
  companion(:checkouts, queries: %i[for_order order_ids_in_flight order_ids_abandoned]) { Checkout }
  companion(:fulfillments, queries: %i[for_order order_ids_in_flight order_ids_abandoned]) { Fulfillment }
  companion(:cancellations, commands: %i[start]) { Cancellation }

  enact def end_checkout!(order_id:) = checkouts.for_order(orders.find(order_id))&.cancel(REASON)

  enact def end_fulfillment!(order_id:) = fulfillments.for_order(orders.find(order_id))&.cancel(REASON)

  docket unique_by: :order_id
  enact def start_cancellation!(order_id:) = cancellations.start(order_id:)
end
