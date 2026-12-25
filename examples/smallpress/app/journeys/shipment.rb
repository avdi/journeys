class Shipment
  include Smallpress::Journeying

  LABEL_RETRIES = { reason: :rate_limited, times: 3 }.freeze

  snapshot :order_id, :weight_grams

  def initialize(order_id:)
    @order_id = order_id
  end

  private

  stage def weigh
    @weight_grams = weight_on_the_scale
    fail!(:parcel_short) if @weight_grams < order.weight_grams
  end

  stage def buy_label
    label = excurse(LabelPurchase, order_id: @order_id, weight_grams: @weight_grams, retry_on: LABEL_RETRIES).label
    record_shipment(order_id: @order_id, label_id: label.id, tracking_number: label.tracking_number, shipped_at: time_shipped)
  rescue ChildFailed => failure
    error!(failure.reason)
  end

  need(:order) { orders.find(@order_id) }
  need(:weight_on_the_scale) { scale.weigh(@order_id) }
  need(:time_shipped, default_of: :now)

  companion(:scale, queries: %i[weigh]) { PackingScale }

  docket given: { label_id: String, tracking_number: String, shipped_at: Time }
  enact def record_shipment!(order_id:, label_id:, tracking_number:, shipped_at:)
    orders.find(order_id).record_shipment(label_id:, tracking_number:, shipped_at:)
  end
end
