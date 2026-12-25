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

  context "when the card is declined" do
    let(:order) { create_order(card_token: "tok_declined") }

    it "fails, for the reason the journey declares" do
      run = Fulfillment.new(order).traverse

      expect(run).to be_failed
      expect(run).to be_over
      expect(run).not_to be_finished
      expect(run.error).to eq(:card_declined)
    end

    it "stays on the stage that failed, and confirms nothing" do
      run = Fulfillment.new(order)

      expect { run.traverse }.not_to have_enqueued_mail

      expect(run).to be_at_charge
      expect(order.reload.paid_at).to be_nil
    end

    it "cannot be driven again" do
      run = Fulfillment.new(order).traverse

      expect { run.traverse }.to raise_error(Journeys::Journey::StageError, /already failed/)
    end

    it "raises its reason from traverse!" do
      expect { Fulfillment.new(order).traverse! }.to raise_error(Journeys::Journey::JourneyError, /card_declined/)
    end
  end

  context "when the gateway times out" do
    let(:order) { create_order(card_token: "tok_flaky") }

    it "snags on the charge" do
      run = Fulfillment.new(order).traverse

      expect(run).to be_snagged
      expect(run).not_to be_failed
      expect(run).not_to be_over
      expect(run).to be_at_charge
      expect(run.error).to be_a(PaymentGateway::Timeout)
    end

    it "raises the snag from traverse!" do
      expect { Fulfillment.new(order).traverse! }.to raise_error(PaymentGateway::Timeout)
    end

    it "runs the charge again when driven again, until the gateway answers" do
      run = Fulfillment.new(order).traverse

      expect(run.traverse).to be_snagged
      expect(run.traverse).to be_succeeded

      expect(run.error).to be_nil
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
      expect(order.reload.paid_at).to be_present
    end
  end
end
