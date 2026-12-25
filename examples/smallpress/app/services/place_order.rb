class PlaceOrder
  CHARGE_ATTEMPTS = 3
  FAILURE_REASONS = { card_declined: "The card was declined" }.freeze

  def initialize(customer:, card_token:, quantities:)
    @customer = customer
    @card_token = card_token
    @quantities = quantities
  end

  def call
    order = build_order
    return order unless order.save

    run = drive(Fulfillment.new(order_id: order.id))
    order.reload
    order.update!(status: "failed", failure_reason: failure_reason(run)) if run.at_charge?
    order
  end

  private

  attr_reader :customer, :card_token, :quantities

  def drive(run)
    CHARGE_ATTEMPTS.times { break unless run.traverse.snagged? }
    run
  end

  def failure_reason(run)
    run.failed? ? FAILURE_REASONS.fetch(run.error) : run.error.message
  end

  def build_order
    order = customer.orders.build(card_token: card_token, status: "pending")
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
