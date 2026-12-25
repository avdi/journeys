RSpec.describe Checkout, type: :journey do
  provide(:order) { create_order(total_cents: 1600) }
  given { { order_id: order.id } }

  travelog :default, ends_at: :hand_over do
    traverse to: :charge
    provide charge_card: :charged, charge_id: "ch_123"
    traverse to: :hand_over
  end

  it "charges the order total to the card, under the order's reference" do
    provide charge_card: :charged, charge_id: "ch_123"

    run = walk(:charge, expect: :confirm)

    expect(run).to have_enacted(:charge_card)
      .with(order_id: order.id, amount_cents: 1600, card_token: "tok_visa", idempotency_key: order.reference)
  end

  it "charges what the order came to, whatever the table says" do
    provide order: Order.new(id: 7, total_cents: 2400, card_token: "tok_amex")
    provide charge_card: :charged, charge_id: "ch_123"

    run = walk(:charge, given: { order_id: 7 }, expect: :confirm)

    expect(run).to have_enacted(:charge_card).with(order_id: 7, amount_cents: 2400, card_token: "tok_amex", idempotency_key: "SP-000007")
  end

  it "files the gateway's charge id on the order" do
    provide charge_card: :charged, charge_id: "ch_123"

    run = walk(:charge, expect: :confirm)

    expect(run).to have_enacted(:record_payment).with(order_id: order.id, charge_id: "ch_123")
  end

  it "confirms the order to the customer before it hands the order over" do
    run = walk(:confirm, expect: :hand_over)

    expect(run).to have_enacted(:send_confirmation).with(order_id: order.id)
  end

  it "fails when the card is declined" do
    provide(:charge_card) { raise PaymentGateway::CardDeclined }

    run = walk(:charge, expect: be_failed)

    expect(run.error).to eq(:card_declined)
    expect(run).not_to have_enacted(:record_payment)
  end

  it "snags when the gateway times out, and charges when driven again" do
    retrace(to: :charge)
    fail_at(:charge_card, with: PaymentGateway::Timeout, once: true)
    provide charge_card: :charged, charge_id: "ch_123"

    run = continue(expect: be_snagged)
    expect(run).to be_at_charge

    continue(expect: :confirm)
  end

  it "does not charge again when the stage is entered again with its work done" do
    provide charge_card: :charged, charge_id: "ch_123"
    retrace(to: :charge)
    fail_at(:charge, with: IOError, once: true, after: :body)

    continue(expect: be_snagged)
    run = continue(expect: :confirm)

    expect(run).to have_enacted(:charge_card).once
    expect(run).to have_enacted(:record_payment).exactly(2).times
  end

  it "fails, and is not charged, however often it is driven while the card is declined" do
    retrace(to: :charge)
    fail_at(:charge_card, with: PaymentGateway::CardDeclined)

    run = continue(expect: be_failed)

    expect(run.error).to eq(:card_declined)
    expect(run).not_to have_enacted(:charge_card)
  end

  it "names a fulfillment of the same order as its next leg, and drives none of it" do
    run = walk(:hand_over, expect: :arrive)

    expect(run.journey_next_leg).to have_attributes(class: Fulfillment, order_id: order.id)
    expect(run.journey_next_leg).not_to be_started

    expect(continue).to be_succeeded
  end

  passthrough :order do
    accompany(:orders) { Order }

    it "reads the order by its id, to charge it" do
      provide charge_card: :charged, charge_id: "ch_123"

      run = walk(:charge)

      expect(run).to have_enacted(:charge_card)
        .with(order_id: order.id, amount_cents: 1600, card_token: "tok_visa", idempotency_key: order.reference)
    end
  end

  passthrough :charge_card do
    accompany(:gateway) { PaymentGateway }

    it "charges the gateway" do
      provide charge_id: "ch_123"

      walk(:charge)

      expect(PaymentGateway::Charge.succeeded.sole)
        .to have_attributes(amount_cents: 1600, card_token: "tok_visa", idempotency_key: order.reference)
    end

    it "charges once when filing the charge id raises" do
      provide charge_id: "ch_123"
      retrace(to: :charge)
      fail_at(:record_payment, with: ActiveRecord::ConnectionTimeoutError, once: true)

      continue(expect: be_snagged)
      run = continue(expect: :confirm)

      expect(run).to have_enacted(:charge_card).once
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end

    it "charges once when the gateway takes the money and its answer is lost" do
      provide charge_id: "ch_123"
      retrace(to: :charge)
      fail_at(:charge_card, with: PaymentGateway::Timeout, once: true, after_effect: true)

      continue(expect: be_snagged)
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
      run = continue(expect: :confirm)

      expect(run).to have_enacted(:charge_card).exactly(2).times
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end

    CRASH_POINTS = {
      "before the stage has done anything" => nil,
      "when the gateway has taken the money" => :charge_card,
      "when the charge id is filed on the order" => :record_payment,
      "when the stage has done all its work" => :body
    }.freeze

    CRASH_POINTS.each do |moment, point|
      it "charges once when the process dies #{moment}" do
        provide charge_id: "ch_123"
        retrace(to: :charge)

        resumed = crash_in(:charge, after: point).resume
        resumed.continue

        expect(resumed).to be_at_confirm
        expect(PaymentGateway::Charge.succeeded.count).to eq(1)
      end
    end

    it "is driven no further by the process that died" do
      run = retrace(to: :charge)

      crash = crash_in(:charge, after: :charge_card)

      expect(crash.journey).to equal(run)
      expect { run.continue }.to raise_error(Journeys::TestBench::DeadJourney)
      expect(crash.resume).to be_at_charge
    end
  end

  passthrough :charge_id do
    accompany(:gateway) { PaymentGateway }

    let!(:charge_id) { PaymentGateway.charge(amount_cents: 1600, card_token: "tok_visa", idempotency_key: order.reference) }

    it "reads the charge back from the gateway by the order's reference" do
      provide charge_card: :charged

      run = walk(:charge)

      expect(run).to have_enacted(:record_payment).with(order_id: order.id, charge_id:)
    end

    it "snags, and files nothing, while the gateway does not show the charge" do
      PaymentGateway::Charge.delete_all
      provide charge_card: :charged

      run = walk(:charge, expect: be_snagged)

      expect(run.error).to eq(:charge_not_found)
      expect(run).not_to have_enacted(:record_payment)
    end
  end

  passthrough :record_payment do
    accompany(:orders) { Order }

    it "marks the order paid" do
      provide charge_card: :charged, charge_id: "ch_123"

      walk(:charge)

      expect(order.reload).to have_attributes(payment_charge_id: "ch_123", paid_at: be_present)
    end
  end

  passthrough :send_confirmation do
    accompany(:orders) { Order }
    accompany(:mailer) { OrderMailer }

    it "emails the order confirmation" do
      expect { walk(:confirm) }.to have_enqueued_mail(OrderMailer, :confirmation).with(order)
    end
  end

end

RSpec.describe Checkout, type: :model do
  let(:zine) { create_zine }
  let(:order) { create_order(zine: zine, total_cents: 1600) }

  def launch
    Checkout.new(order_id: order.id).tap(&:launch)
  end

  def stored_run
    Checkout.for_order(order)
  end

  it "is stored when launched, before any stage runs" do
    run = launch

    expect(Checkout::Record.find(run.id)).to have_attributes(order_id: order.id, stage: "embark")
    expect(Journeys::JourneyJob).to have_been_enqueued.with("Checkout", run.id)
    expect(PaymentGateway::Charge.count).to eq(0)
  end

  it "does not charge again when the job is delivered twice" do
    run = launch

    2.times { Journeys::JourneyJob.perform_now("Checkout", run.id) }

    expect(PaymentGateway::Charge.succeeded.count).to eq(1)
  end

  describe "handing over" do
    it "stores no fulfillment until the checkout hands over" do
      launch

      expect(Fulfillment.for_order(order)).to be_nil
    end

    it "takes the fulfillment to the printer in the job that charged the card" do
      freeze_time do
        launch

        expect(perform_enqueued_jobs).to eq(1)

        expect(stored_run).to be_succeeded
        expect(Fulfillment.for_order(order)).to be_at_print.and be_waiting
        expect(Journeys::JourneyJob).to have_been_enqueued.once
        expect(Journeys::JourneyJob).to have_been_enqueued.with("Fulfillment", Fulfillment.for_order(order).id).at(30.seconds.from_now)
      end
    end

    it "ships the order, each journey keeping a log of its own stages" do
      launch
      work_off_due_jobs
      travel PrintVendor.turnaround + 1.minute
      work_off_due_jobs

      expect(order.reload.tracking_number).to be_present
      expect(Checkout::Record.find_by!(order_id: order.id).log).to eq(%w[embark charge confirm hand_over arrive])
      expect(Fulfillment::Record.find_by!(order_id: order.id).log).to eq(%w[embark print check_quality ship send_shipping_notice arrive])
    end

    it "answers for the fulfillment when driven in one process" do
      checkout = Checkout.new(order_id: order.id)

      checkout.traverse(wait: false)

      expect(checkout).to be_succeeded
      expect(checkout.journey_last_leg).to eq(Fulfillment.for_order(order)).and be_waiting
      expect(checkout.journey_last_leg.journey_previous_leg).to equal(checkout)
    end

    it "lets the fulfillment see the checkout's charge while both are in hand, and not once loaded afresh" do
      checkout = Checkout.new(order_id: order.id)
      checkout.traverse(wait: false)

      expect(checkout.journey_last_leg.enacted?(:charge_card, order_id: order.id)).to be(true)

      loaded = Fulfillment.for_order(order)
      expect(loaded.journey_previous_leg).to be_nil
      expect(loaded.enacted?(:charge_card, order_id: order.id)).to be(false)
    end

    it "ends the fulfillment when the order is cancelled at the printer" do
      launch
      work_off_due_jobs

      Cancellation.start(order_id: order.id)
      work_off_due_jobs

      expect(Fulfillment.for_order(order).error).to eq(:cancelled)
      expect(stored_run).to be_succeeded
    end
  end

  context "when the store refuses the write that follows the charge" do
    it "rests on the charge, and charges once in the job's retry" do
      run = launch
      refuse_write(Checkout, at: :charge, into: :confirm, with: ActiveRecord::ConnectionFailed, once: true)

      perform_enqueued_jobs
      expect(stored_run).to be_at_charge
      expect(stored_run.enacted?(:charge_card, order_id: order.id)).to be(false)
      expect(Journeys::JourneyJob).to have_been_enqueued.with("Checkout", run.id)

      perform_enqueued_jobs
      expect(stored_run).to be_succeeded
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end

    it "is retried when another process wrote the row first" do
      run = launch
      refuse_write(run, at: :charge, with: ActiveRecord::StaleObjectError, once: true)

      2.times { perform_enqueued_jobs }

      expect(stored_run).to be_succeeded
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end
  end

  context "when the store refuses the write that ends the checkout" do
    it "hands the order over in the job's retry" do
      launch
      refuse_ending(Checkout, with: ActiveRecord::ConnectionFailed, once: true)

      perform_enqueued_jobs
      expect(Checkout::Record.sole).to have_attributes(stage: "arrive", ended_at: nil)
      expect(Checkout::Record.sole.next_leg).to eq(%(["Fulfillment",#{Fulfillment.for_order(order).id}]))

      perform_enqueued_jobs
      expect(stored_run).to be_succeeded
      expect(Fulfillment.for_order(order)).to be_at_print
    end
  end

  context "when the card is declined" do
    let(:order) { create_order(card_token: "tok_declined") }

    it "ends failed, with its reason in the row, and is not retried" do
      run = launch

      perform_enqueued_jobs

      expect(stored_run).to be_failed
      expect(stored_run.error).to eq(:card_declined)
      expect(Checkout::Record.find(run.id)).to have_attributes(failed: true, abandonment_reason: "card_declined", stage: "charge")
      expect(enqueued_jobs).to be_empty
    end
  end

  context "when the gateway times out" do
    let(:order) { create_order(card_token: "tok_flaky") }

    it "rests snagged on the charge, and the job is retried" do
      run = launch

      perform_enqueued_jobs

      expect(stored_run).to be_snagged
      expect(stored_run).to be_at_charge
      expect(Journeys::JourneyJob).to have_been_enqueued.with("Checkout", run.id)
    end

    it "charges once the gateway answers" do
      launch

      3.times { perform_enqueued_jobs }

      expect(stored_run).to be_past_charge
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end
  end

end
