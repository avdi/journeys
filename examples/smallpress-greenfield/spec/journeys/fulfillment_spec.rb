RSpec.describe Fulfillment, type: :journey do
  provide(:order) { create_order(total_cents: 1600) }
  given { { order_id: order.id } }

  accompany(:gateway) { PaymentGateway }
  accompany(:mailer) { OrderMailer }

  travelog :default do
    traverse
  end

  it "charges the order total to the card, and files the charge on the order" do
    walk(:charge, expect: :confirm)

    charge = PaymentGateway::Charge.succeeded.sole
    expect(charge).to have_attributes(amount_cents: 1600, card_token: "tok_visa")
    expect(order.reload.payment_charge_id).to eq(charge.reference)
  end

  it "confirms a charged order to the customer" do
    expect { walk(:confirm, expect: :arrive) }.to have_enqueued_mail(OrderMailer, :confirmation).with(order)

    expect(order.reload.print_vendor).to eq("staple-and-fold")
  end

  it "has confirmed nothing when the charge is done" do
    run = nil

    expect { run = retrace(to: :confirm) }.not_to have_enqueued_mail

    expect(run).to be_past_charge
    expect(run).to be_at_confirm
  end

  it "walks the whole itinerary" do
    expect(retrace).to be_succeeded
  end

  it "fails when the card is declined" do
    provide(:order) { create_order(card_token: "tok_declined") }

    run = walk(:charge, expect: be_failed)

    expect(run.error).to eq(:card_declined)
  end

  it "snags when the order cannot be read, and charges when driven again" do
    retrace(to: :charge)
    fail_at(:order, with: ActiveRecord::ConnectionTimeoutError, once: true)

    run = continue(expect: be_snagged)
    expect(run).to be_at_charge
    expect(PaymentGateway::Charge.count).to eq(0)

    continue(expect: :confirm)
  end

  it "snags while the gateway times out" do
    provide(:order) { create_order(card_token: "tok_flaky") }
    retrace(to: :charge)

    2.times { continue(expect: be_snagged) }
    continue(expect: :confirm)

    expect(PaymentGateway::Charge.succeeded.count).to eq(1)
  end

  passthrough :order do
    accompany(:orders) { Order }

    it "reads the order by its id" do
      walk(:charge)

      expect(PaymentGateway::Charge.succeeded.sole.amount_cents).to eq(1600)
    end

    it "reads the order again, to confirm it" do
      expect { walk(:confirm) }.to have_enqueued_mail(OrderMailer, :confirmation).with(order)
    end
  end
end
