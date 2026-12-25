# Stands in for the scale at the packing desk. A parcel weighs what its order's copies
# weigh, less one copy when a copy has been left out of it.
class PackingScale
  class << self
    def weigh(order_id)
      order = Order.find(order_id)
      order.weight_grams - (SimulatedOutage.strikes?("packing_scale") ? order.line_items.first.zine.weight_grams : 0)
    end

    def simulate_missing_copy(parcels: 1)
      SimulatedOutage.start("packing_scale", calls: parcels)
    end
  end
end
