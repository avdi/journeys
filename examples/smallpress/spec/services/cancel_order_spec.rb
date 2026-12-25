RSpec.describe CancelOrder do
  it "ends the order's fulfillment, so that nothing is shipped" do
    order = order_at_the_printer

    expect(CancelOrder.new(order).call).to be(true)
    travel PrintVendor.turnaround + 1.minute
    work_off_due_jobs

    expect(Fulfillment.for_order(order)).to be_failed
    expect(Fulfillment.for_order(order).error).to eq(:cancelled)
    expect(ShippingCarrier::Label.count).to eq(0)
  end

  it "refunds the charge and records the cancellation" do
    order = order_at_the_printer

    freeze_time do
      CancelOrder.new(order).call

      expect(PaymentGateway::Charge.succeeded.sole.refunded_at).to eq(Time.current)
      expect(order.reload.cancelled_at).to eq(Time.current)
    end
  end

  it "voids a label that was already bought" do
    order = order_at_the_printer
    order.update!(label_id: ShippingCarrier.buy_label(to: "anywhere", weight_grams: 96).id)

    CancelOrder.new(order).call

    expect(ShippingCarrier::Label.active.count).to eq(0)
  end

  it "emails the customer" do
    order = order_at_the_printer

    expect { CancelOrder.new(order).call }.to have_enqueued_mail(OrderMailer, :cancelled).with(order)
  end

  it "refuses to cancel an order that is still being charged" do
    order = create_order
    Fulfillment.new(order_id: order.id).launch

    expect(CancelOrder.new(order).call).to be(false)
    expect(Fulfillment.for_order(order)).not_to be_over
  end

  it "refuses to cancel a shipped order" do
    order = shipped_order

    expect(CancelOrder.new(order).call).to be(false)
    expect(PaymentGateway::Charge.succeeded.sole.refunded_at).to be_nil
  end
end
