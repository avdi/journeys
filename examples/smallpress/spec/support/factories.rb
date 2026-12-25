module Factories
  def create_customer(**attributes)
    Customer.create!(
      name: "Robin Okafor",
      email: "robin@example.com",
      address_line: "12 Letterpress Lane",
      city: "Portland",
      region: "OR",
      postal_code: "97214",
      country: "US",
      **attributes
    )
  end

  def create_zine(**attributes)
    Zine.create!(title: "Moss Atlas", price_cents: 800, page_count: 24, **attributes)
  end

  def create_order(zine: create_zine, quantity: 2, **attributes)
    Order.create!(
      customer: create_customer,
      card_token: "tok_visa",
      total_cents: zine.price_cents * quantity,
      line_items: [ LineItem.new(zine: zine, quantity: quantity, unit_price_cents: zine.price_cents) ],
      **attributes
    )
  end

  def create_order_of(*zines, **attributes)
    Order.create!(
      customer: create_customer,
      card_token: "tok_visa",
      total_cents: zines.sum(&:price_cents),
      line_items: zines.map { |zine| LineItem.new(zine: zine, quantity: 1, unit_price_cents: zine.price_cents) },
      **attributes
    )
  end

  def order_at_the_printer(**attributes)
    create_order(**attributes).tap do |order|
      Fulfillment.new(order_id: order.id).launch
      work_off_due_jobs
    end.reload
  end

  def shipped_order
    order_at_the_printer.tap do
      travel PrintVendor.turnaround + 1.minute
      work_off_due_jobs
    end.reload
  end
end
