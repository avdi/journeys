RSpec.describe Fulfillment do
  let(:order) { create_order(total_cents: 1600) }

  before { allow(PaymentGateway).to receive(:charge).and_return("ch_123") }

  it "charges the card, then hands the order to the printer" do
    run = Fulfillment.new(order).traverse

    expect(run).to be_succeeded
    expect(order.reload).to have_attributes(status: "paid", payment_charge_id: "ch_123")
    expect(SubmitPrintJobJob).to have_been_enqueued.with(order.id)
  end

  it "stops before a named stage" do
    run = Fulfillment.new(order).traverse(to: :send_to_printer)

    expect(run).to be_past_charge
    expect(run).to be_at_send_to_printer
    expect(SubmitPrintJobJob).not_to have_been_enqueued
  end

  it "takes one stage at a time" do
    run = Fulfillment.new(order)
    expect(run).not_to be_started

    run.continue
    expect(run).to be_at_charge
    expect(PaymentGateway).not_to have_received(:charge)

    run.continue
    expect(run).to be_past_charge
    expect(run).not_to be_finished
  end

  it "does not send an order to the printer when its payment failed" do
    allow(PaymentGateway).to receive(:charge).and_raise(PaymentGateway::CardDeclined, "The card was declined")

    run = Fulfillment.new(order).traverse

    expect(run).to be_finished
    expect(order.reload.status).to eq("failed")
    expect(SubmitPrintJobJob).not_to have_been_enqueued
  end

  it "stops on the stage that raised, and traverse! raises the error" do
    allow(PaymentGateway).to receive(:charge).and_raise(ActiveRecord::ConnectionTimeoutError)
    run = Fulfillment.new(order)

    expect { run.traverse! }.to raise_error(ActiveRecord::ConnectionTimeoutError)
    expect(run).to be_at_charge
  end
end
