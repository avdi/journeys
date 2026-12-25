class ShipOrderJob < ApplicationJob
  def perform(order_id)
    BuyShippingLabel.new(Order.find(order_id)).call
  end
end
