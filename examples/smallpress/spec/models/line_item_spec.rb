require "rails_helper"

RSpec.describe LineItem do
  let(:order) { create_order(zine: create_zine(page_count: 24), quantity: 3) }
  let(:line_item) { order.line_items.sole }

  it "has a reference of its own under the order's" do
    expect(line_item.reference).to eq("#{order.reference}-#{line_item.id}")
  end

  it "describes itself for the printer" do
    expect(line_item.print_item).to eq(title: "Moss Atlas", page_count: 24, quantity: 3)
  end
end
