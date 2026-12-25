class ChargeCard
  def initialize(order)
    @order = order
  end

  def call
    return if order.payment_charge_id

    charge_id = PaymentGateway.charge(amount_cents: order.total_cents, card_token: order.card_token)
    order.update!(status: "paid", payment_charge_id: charge_id, paid_at: Time.current)
  rescue PaymentGateway::Error => error
    order.update!(status: "failed", failure_reason: error.message)
  end

  private

  attr_reader :order
end
