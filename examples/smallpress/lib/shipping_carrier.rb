# Stands in for a parcel carrier's API. Every label bought is paid for.
class ShippingCarrier
  class Error < StandardError; end
  class RateLimited < Error; end

  PurchasedLabel = Data.define(:id, :tracking_number)

  def self.table_name_prefix
    "shipping_carrier_"
  end

  class Label < ApplicationRecord
    scope :active, -> { where(voided_at: nil) }
  end

  class << self
    def buy_label(to:, weight_grams:)
      raise RateLimited, "Too many requests to the carrier" if SimulatedOutage.strikes?("shipping_carrier")

      label = Label.create!(
        reference: "lbl_#{SecureRandom.hex(6)}",
        tracking_number: "1Z#{SecureRandom.hex(8).upcase}",
        recipient: to,
        weight_grams: weight_grams
      )
      PurchasedLabel.new(id: label.reference, tracking_number: label.tracking_number)
    end

    def void_label(id)
      Label.active.find_by!(reference: id).update!(voided_at: Time.current)
    end

    def simulate_rate_limit(calls: 1)
      SimulatedOutage.start("shipping_carrier", calls: calls)
    end
  end
end
