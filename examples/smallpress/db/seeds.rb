Customer.find_or_create_by!(email: "robin@example.com") do |customer|
  customer.name = "Robin Okafor"
  customer.address_line = "12 Letterpress Lane"
  customer.city = "Portland"
  customer.region = "OR"
  customer.postal_code = "97214"
  customer.country = "US"
end

[
  { title: "Moss Atlas", price_cents: 800, page_count: 24 },
  { title: "Night Bus Sketchbook", price_cents: 1200, page_count: 40 },
  { title: "Soup for One Hundred", price_cents: 1800, page_count: 64 },
  { title: "Tide Tables", price_cents: 600, page_count: 16 },
  { title: "Borrowed Tools", price_cents: 900, page_count: 32 },
  { title: "Misprint", price_cents: 500, page_count: 10 },
  { title: "Errata Slip", price_cents: 100, page_count: 7 }
].each do |attributes|
  Zine.find_or_create_by!(title: attributes[:title]) { |zine| zine.assign_attributes(attributes) }
end
