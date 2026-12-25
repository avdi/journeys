# Stands in for a parcel carrier's API. Every label bought is paid for. A purchase sent
# again with the idempotency key of an earlier one answers with that label.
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
    def buy_label(to:, weight_grams:, idempotency_key: nil)
      raise RateLimited, "Too many requests to the carrier" if SimulatedOutage.strikes?("shipping_carrier")

      earlier = idempotency_key && find_label(idempotency_key)
      return earlier if earlier

      purchased Label.create!(
        reference: "lbl_#{SecureRandom.hex(6)}",
        tracking_number: "1Z#{SecureRandom.hex(8).upcase}",
        recipient: to,
        weight_grams: weight_grams,
        idempotency_key: idempotency_key
      )
    end

    def find_label(idempotency_key)
      Label.find_by(idempotency_key: idempotency_key)&.then { |label| purchased(label) }
    end

    def void_label(id)
      Label.active.find_by!(reference: id).update!(voided_at: Time.current)
    end

    def simulate_rate_limit(calls: 1)
      SimulatedOutage.start("shipping_carrier", calls: calls)
    end

    private

    def purchased(label)
      PurchasedLabel.new(id: label.reference, tracking_number: label.tracking_number)
    end
  end
end
