class BuyShippingLabel
  def initialize(order)
    @order = order
  end

  def call
    return if order.label_id
    return unless order.status == "printed"

    label = ShippingCarrier.buy_label(to: order.customer.shipping_address, weight_grams: order.weight_grams)
    order.update!(
      status: "shipped",
      label_id: label.id,
      tracking_number: label.tracking_number,
      shipped_at: Time.current
    )
    OrderMailer.shipped(order).deliver_later
  end

  private

  attr_reader :order
end
