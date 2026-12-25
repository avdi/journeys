RSpec.describe PrintTally, type: :journey do
  provide(:order) { create_order_of(create_zine, create_zine(title: "Night Bus")) }
  given { { order_id: order.id, titles: 2 } }

  let(:moss_atlas) { order.line_item_ids.first }
  let(:night_bus) { order.line_item_ids.last }

  def printed(line_item_id, vendor = "staple-and-fold")
    PrintRun::Printed.new(line_item_id:, vendor:)
  end

  travelog :default do
    traverse to: :hear
    checkpoint :listening
    post printed(moss_atlas)
    post printed(night_bus)
    traverse
  end

  let(:run) { retrace(to: :listening) }

  it "waits for mail when none has come" do
    run
    continue(expect: be_waiting)

    expect(run).to be_awaiting_mail
    expect(run.waiting_on.to_s).to eq("mail matching PrintRun::Printed")
    expect(run.waiting_on.wake_at).to be_nil
  end

  it "records the title a letter names, and waits for the next" do
    run
    post printed(moss_atlas)

    continue(expect: :hear)

    expect(run).to have_enacted(:record_printing).once.with(order_id: order.id, line_item_id: moss_atlas, vendor: "staple-and-fold")
    expect(continue).to be_waiting
  end

  it "finishes when it has heard of every title" do
    run
    post printed(moss_atlas)
    post printed(night_bus, "perfect-bound-press")

    continue(expect: :hear)
    continue(expect: :arrive)

    expect(run).to have_enacted(:record_printing).with(order_id: order.id, line_item_id: night_bus, vendor: "perfect-bound-press")
  end

  it "arrives, with nothing left to wait for" do
    run = walk(:arrive)

    expect(run).to be_succeeded
    expect(run.waiting_on).to be_nil
  end

  it "takes its letters in the order they came" do
    run
    post printed(night_bus)
    post printed(moss_atlas)

    continue(expect: :hear)

    expect(run).to have_enacted(:record_printing).once.with(order_id: order.id, line_item_id: night_bus, vendor: "staple-and-fold")
  end

  it "leaves mail of another kind in its queue, and goes on waiting" do
    run
    post :hello

    continue(expect: be_waiting)

    expect(run.journey_courier.held_for(run.journey_handle)).to eq([ :hello ])
  end

  it "takes a letter again when recording it failed" do
    run
    post printed(moss_atlas)
    fail_at(:record_printing, with: ActiveRecord::ConnectionNotEstablished, once: true)

    continue(expect: be_snagged)
    expect(run.journey_courier.held_for(run.journey_handle)).to eq([ printed(moss_atlas) ])

    continue(expect: :hear)
    expect(run.journey_courier.held_for(run.journey_handle)).to be_empty
  end

  it "refuses mail that is not a value" do
    run

    expect { post [ +"staple-and-fold" ] }
      .to raise_error(Journeys::Journey::UnpostableMail, "Array is not Ractor.shareable? and cannot be posted; mail is a value")
  end

  it "is sent letters that are values, whatever string they were made from" do
    expect(Ractor.shareable?(printed(moss_atlas, +"staple-and-fold"))).to be(true)
  end

  it "handles a letter given to it directly" do
    run
    run.send(:hear!, printed(moss_atlas))

    expect(run).to have_enacted(:record_printing).with(order_id: order.id, line_item_id: moss_atlas, vendor: "staple-and-fold")
  end

  passthrough :record_printing do
    accompany(:orders) { Order }

    it "records the vendor on the line item" do
      run
      post printed(night_bus, "perfect-bound-press")

      continue(expect: :hear)

      expect(order.line_items.reload.map(&:print_vendor)).to eq([ nil, "perfect-bound-press" ])
    end
  end
end
