RSpec.describe CancelOrder do
  before do
    allow(PaymentGateway).to receive(:refund)
    allow(ShippingCarrier).to receive(:void_label)
  end

  it "cancels an order that has not shipped" do
    order = create_order(status: "printing", payment_charge_id: "ch_123")

    freeze_time do
      expect(CancelOrder.new(order).call).to be(true)
      expect(order.reload).to have_attributes(status: "cancelled", cancelled_at: Time.current)
    end
  end

  it "ends the order's fulfillment, so that nothing is shipped" do
    order = create_order
    Fulfillment.new(order_id: order.id).launch
    work_off_due_jobs

    CancelOrder.new(order.reload).call
    travel PrintVendor.turnaround + 1.minute
    work_off_due_jobs

    expect(Fulfillment.for_order(order)).to be_failed
    expect(Fulfillment.for_order(order).error).to eq(:cancelled)
    expect(order.reload.status).to eq("cancelled")
    expect(ShippingCarrier::Label.count).to eq(0)
  end

  it "refunds a paid order" do
    order = create_order(status: "paid", payment_charge_id: "ch_123")

    CancelOrder.new(order).call

    expect(PaymentGateway).to have_received(:refund).with("ch_123")
  end

  it "refuses to cancel an order that is still being charged" do
    order = create_order(status: "pending")

    expect(CancelOrder.new(order).call).to be(false)
    expect(PaymentGateway).not_to have_received(:refund)
  end

  it "voids a label that was already bought" do
    order = create_order(status: "printed", payment_charge_id: "ch_123", label_id: "lbl_123")

    CancelOrder.new(order).call

    expect(ShippingCarrier).to have_received(:void_label).with("lbl_123")
  end

  it "emails the customer" do
    order = create_order(status: "paid", payment_charge_id: "ch_123")

    expect { CancelOrder.new(order).call }.to have_enqueued_mail(OrderMailer, :cancelled).with(order)
  end

  it "refuses to cancel a shipped order" do
    order = create_order(status: "shipped", payment_charge_id: "ch_123")

    expect(CancelOrder.new(order).call).to be(false)
    expect(order.reload.status).to eq("shipped")
    expect(PaymentGateway).not_to have_received(:refund)
  end
end
