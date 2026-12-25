RSpec.describe Fulfillment do
  let(:order) { create_order(total_cents: 1600) }

  it "lists its stages between embark and arrive" do
    expect(Fulfillment.new(order).itinerary).to eq(%i[embark charge confirm arrive])
  end

  it "charges the card, then confirms the order" do
    run = Fulfillment.new(order)

    expect { run.traverse }.to have_enqueued_mail(OrderMailer, :confirmation).with(order)

    expect(run).to be_succeeded
    charge = PaymentGateway::Charge.succeeded.sole
    expect(charge).to have_attributes(amount_cents: 1600, card_token: "tok_visa")
    expect(order.reload).to have_attributes(payment_charge_id: charge.reference, print_vendor: "staple-and-fold")
  end

  it "stops before a named stage" do
    run = Fulfillment.new(order)

    expect { run.traverse(to: :confirm) }.not_to have_enqueued_mail

    expect(run).to be_past_charge
    expect(run).to be_at_confirm
    expect(run).not_to be_finished
  end

  it "stops after a named stage" do
    run = Fulfillment.new(order).traverse(through: :charge)

    expect(run).to be_at_confirm
  end

  it "runs one stage for each continue" do
    run = Fulfillment.new(order)

    expect(run.continue).to be_at_charge
    expect(run.continue).to be_at_confirm
    expect(PaymentGateway::Charge.count).to eq(1)
  end

  it "cannot be driven once it has finished" do
    run = Fulfillment.new(order).traverse

    expect { run.traverse }.to raise_error(Journeys::Journey::StageError, /already finished/)
  end

  it "keeps its stages to itself" do
    expect { Fulfillment.new(order).charge }.to raise_error(NoMethodError)
  end

  it "refuses a question about a stage it does not have" do
    expect { Fulfillment.new(order).past?(:ship) }.to raise_error(Journeys::Journey::StageError, /unknown stage/)
  end
end
