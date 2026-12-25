class LabelPurchase
  include Smallpress::Journeying

  fail_on ShippingCarrier::RateLimited, reason: :rate_limited

  attr_reader :label

  def initialize(order_id:, weight_grams:)
    @order_id = order_id
    @weight_grams = weight_grams
  end

  private

  stage def buy
    order = self.order
    buy_label(order_id: @order_id, to: order.customer.shipping_address, weight_grams: @weight_grams, idempotency_key: order.reference)
    @label = need(:bought_label, order.reference) or error!(:label_not_found)
  end

  need(:order) { orders.find(@order_id) }
  need(:bought_label) { |idempotency_key| carrier.find_label(idempotency_key) }

  companion(:carrier, queries: %i[find_label], transactions: %i[buy_label]) { ShippingCarrier }

  docket unique_by: :order_id, to: Symbol
  transact def buy_label!(order_id:, to:, weight_grams:, idempotency_key:)
    carrier.buy_label(to:, weight_grams:, idempotency_key:).then { :bought }
  end
end
