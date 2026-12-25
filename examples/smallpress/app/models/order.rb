class Order < ApplicationRecord
  belongs_to :customer
  has_many :line_items, dependent: :destroy
  has_many :status_events, -> { order(:id) }, dependent: :destroy

  validates :card_token, presence: true
  validates :line_items, presence: true
  validate(on: :create) { errors.add(:base, "This account is closed.") if customer&.closed_at }

  def reference
    format("SP-%06d", id)
  end

  def record_payment(charge_id)
    update!(payment_charge_id: charge_id, paid_at: Time.current)
  end

  def titles_printed
    line_items.count { |item| item.print_vendor.present? }
  end

  def record_printing(line_item_id, vendor)
    line_items.find(line_item_id).update!(print_vendor: vendor)
  end

  def record_shipment(label_id:, tracking_number:, shipped_at:)
    update!(label_id:, tracking_number:, shipped_at:)
  end

  def record_cancellation(cancelled_at)
    update!(cancelled_at:)
  end

  def weight_grams
    line_items.sum(&:weight_grams)
  end
end
