RSpec.describe RunArchive do
  it "deletes the rows of runs that ended before the time given, and counts them" do
    shipped = shipped_order
    travel 91.days
    recent = shipped_order

    expect(described_class.sweep(ended_before: 90.days.ago)).to eq("Checkout" => 1, "Fulfillment" => 1, "Cancellation" => 0, "AccountClosure" => 0)

    expect(Fulfillment.for_order(shipped)).to be_nil
    expect(Fulfillment.for_order(recent)).to be_succeeded
  end

  it "leaves a run in flight, however long it has been there" do
    order = order_at_the_printer
    travel 91.days

    described_class.sweep(ended_before: 90.days.ago)

    expect(Fulfillment.for_order(order)).to be_at_print
    expect(Checkout.for_order(order)).to be_nil
  end

  it "leaves on the order what its runs recorded there" do
    order = shipped_order
    travel 91.days

    described_class.sweep(ended_before: 90.days.ago)

    expect(order.reload).to have_attributes(paid_at: be_present, tracking_number: be_present, shipped_at: be_present)
    expect(order.status_events.map(&:summary)).to include("Fulfillment finished")
  end
end
