class Order < ApplicationRecord
  STATUSES = %w[pending paid printing printed shipped failed cancelled].freeze
  CANCELLABLE_STATUSES = %w[pending paid printing printed].freeze

  belongs_to :customer
  has_many :line_items, dependent: :destroy

  validates :status, inclusion: { in: STATUSES }
  validates :card_token, presence: true
  validates :line_items, presence: true

  def reference
    format("SP-%06d", id)
  end

  def record_payment(charge_id)
    update!(status: "paid", payment_charge_id: charge_id, paid_at: Time.current)
  end

  def cancellable?
    CANCELLABLE_STATUSES.include?(status)
  end

  def weight_grams
    line_items.sum(&:weight_grams)
  end
end
