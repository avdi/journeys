RSpec.describe StatusFeed do
  def feed_of(order) = order.reload.status_events.map(&:summary)

  it "records each stage of the order's runs as it is committed" do
    order = order_at_the_printer

    expect(feed_of(order)).to eq([ "Checkout charge done", "Checkout confirm done", "Checkout hand_over done", "Checkout finished" ])

    travel PrintVendor.turnaround + 1.minute
    work_off_due_jobs

    expect(feed_of(order).drop(4)).to eq(
      [ "Fulfillment print done", "Fulfillment check_quality done", "Fulfillment ship done", "Fulfillment send_shipping_notice done", "Fulfillment finished" ]
    )
  end

  it "records a failure with its declared reason" do
    order = create_order(card_token: "tok_declined")
    Checkout.new(order_id: order.id).launch
    perform_enqueued_jobs

    expect(feed_of(order)).to eq([ "Checkout charge failed (card declined)" ])
  end

  it "records a snag, and leaves out an error that is not a declared reason" do
    order = create_order(card_token: "tok_flaky")
    Checkout.new(order_id: order.id).launch
    perform_enqueued_jobs

    expect(feed_of(order)).to eq([ "Checkout charge held up" ])
  end

  it "records a cancelled run as stopped" do
    order = order_at_the_printer
    Fulfillment.for_order(order).cancel

    expect(feed_of(order).last).to eq("Fulfillment print stopped (cancelled)")
  end

  it "hears nothing from a journey that belongs to no order" do
    expect { described_class.new.call(:stage_committed, PrintTally.new(order_id: 1, titles: 1), stage: :hear) }
      .not_to change(StatusEvent, :count)
  end

  context "when a line of the feed cannot be written" do
    before do
      allow(StatusEvent).to receive(:create!).and_call_original
      allow(StatusEvent).to receive(:create!).with(hash_including(stage: :charge)).and_raise(ActiveRecord::StatementInvalid, "database is locked")
    end

    it "is reported, and the run goes on without the line" do
      order = create_order

      expect { Checkout.new(order_id: order.id).traverse(wait: false) }
        .to output("quarantined listener StatusFeed raised on :stage_committed: ActiveRecord::StatementInvalid\n").to_stderr

      expect(Checkout.for_order(order)).to be_succeeded
      expect(feed_of(order)).to eq([ "Checkout confirm done", "Checkout hand_over done", "Checkout finished" ])
    end
  end
end
