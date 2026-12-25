class CancelOrder
  def initialize(order)
    @order = order
  end

  def call
    fulfillment = Fulfillment.for_order(order)
    return false unless fulfillment&.cancellable?

    fulfillment.abandon!(:cancelled)
    PaymentGateway.refund(order.payment_charge_id) if order.payment_charge_id
    ShippingCarrier.void_label(order.label_id) if order.label_id
    order.update!(cancelled_at: Time.current)
    OrderMailer.cancelled(order).deliver_later
    true
  end

  private

  attr_reader :order
end
