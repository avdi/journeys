class PlaceOrder
  def initialize(customer:, card_token:, quantities:, start: :launch.to_proc)
    @customer = customer
    @card_token = card_token
    @quantities = quantities
    @start = start
  end

  def call
    order = build_order
    start_checkout_of(order) if order.save
    order
  end

  private

  attr_reader :customer, :card_token, :quantities

  def start_checkout_of(order)
    @start.call(Checkout.new(order_id: order.id))
  rescue Journeys::Journey::StoreError
    order.destroy!
    order.errors.add(:base, "We could not take your order. Please try again.")
  end

  def build_order
    order = customer.orders.build(card_token: card_token)
    requested_zines.each do |zine, quantity|
      order.line_items.build(zine: zine, quantity: quantity, unit_price_cents: zine.price_cents)
    end
    order.total_cents = order.line_items.sum(&:subtotal_cents)
    order
  end

  def requested_zines
    Zine.find(requested_quantities.keys).map { |zine| [ zine, requested_quantities.fetch(zine.id) ] }
  end

  def requested_quantities
    quantities.to_h { |zine_id, quantity| [ zine_id.to_i, quantity.to_i ] }.select { |_zine_id, quantity| quantity.positive? }
  end
end
