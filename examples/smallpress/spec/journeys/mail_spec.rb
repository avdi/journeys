require "rails_helper"

# Mail is carried in memory, to a handle that stands for one object. These
# examples pin down who may claim a letter, and what the handle means for a
# run that rests in its row.
RSpec.describe "Mail", type: :model do
  def courier = Journeys::Journey.ambient_outfit.courier

  describe "who claims a letter" do
    let(:listener) do
      Class.new do
        include Journeys::Journey

        attr_reader :heard

        stage def hear = @heard = receive(matching: Symbol)
      end
    end

    def owner_that(&print)
      child = listener
      Class.new do
        include Journeys::Journey

        attr_reader :child

        define_method(:child_class) { child }
        stage(define_method(:print, &print))
      end.new
    end

    it "is the excursed child, for a letter to the parent that waits behind it" do
      owner = owner_that { @child = excurse(child_class) }
      courier.post(:hello, to: owner.journey_handle)

      owner.traverse(wait: false)

      expect(owner.child.heard).to eq(:hello)
    end

    it "is never a detached child, for a letter to its parent" do
      owner = owner_that { @child ||= detach(child_class).tap { |child| rejoin(child) } }
      courier.post(:hello, to: owner.journey_handle)

      owner.traverse(wait: false, on_error: :return)

      expect(owner.child.heard).to be_nil
      expect(courier.held_for(owner.journey_handle)).to eq([ :hello ])
    end

    it "is nobody, while a stage only waits for it" do
      waiter = Class.new do
        include Journeys::Journey

        stage def look = wait(mail: Symbol)
      end.new
      courier.post(:hello, to: waiter.journey_handle)

      expect(waiter.traverse(wait: false)).to be_succeeded
      expect(courier.held_for(waiter.journey_handle)).to eq([ :hello ])
    end
  end

  describe "the tally a fulfillment holds" do
    let(:order) { create_order_of(create_zine, create_zine(title: "Night Bus")) }
    let(:letter) { PrintRun::Printed.new(line_item_id: order.line_item_ids.first, vendor: "staple-and-fold") }

    def tally_of(fulfillment) = fulfillment.instance_variable_get(:@print_tally)

    def load_fulfillment = Fulfillment.for_order(order)

    before { Fulfillment.new(order_id: order.id).traverse(wait: false) }

    it "has a new handle each time the fulfillment is loaded" do
      expect(tally_of(load_fulfillment).journey_handle).not_to equal(tally_of(load_fulfillment).journey_handle)
    end

    it "is not reached by a letter posted to the handle of an earlier load" do
      earlier = tally_of(load_fulfillment).journey_handle
      courier.post(letter, to: earlier)

      travel 31.seconds
      load_fulfillment.traverse(wait: false)

      expect(order.line_items.reload.map(&:print_vendor)).to eq([ nil, nil ])
      expect(courier.held_for(earlier)).to eq([ letter ])
    end
  end

  describe "a durable run that waits for mail and nothing else" do
    let(:inbox_class) do
      Class.new do
        include Journeys::Journey::Durable

        snapshot :letter

        stage def hear = @letter = receive(matching: Symbol)
      end
    end

    before { stub_const("Inbox", inbox_class) }

    around do |example|
      in_memory = Journeys::Journey.havens.with("Inbox" => Journeys::Journey::MemoryHaven.new)
      Journeys::Journey.with_havens(in_memory) { example.run }
    end

    it "parks with no wake, and no job is booked for it" do
      inbox = Inbox.new.tap(&:launch)

      perform_enqueued_jobs

      expect(Inbox.find(inbox.id)).to be_waiting
      expect(Inbox.find(inbox.id).waiting_on).to have_attributes(to_s: "mail matching Symbol", wake_at: nil)
      expect(enqueued_jobs).to be_empty
    end

    it "is not woken by a letter to the run that launched it, nor to a copy loaded since" do
      inbox = Inbox.new.tap(&:launch)
      perform_enqueued_jobs

      courier.post(:hello, to: inbox.journey_handle)
      courier.post(:hello, to: Inbox.find(inbox.id).journey_handle)
      Journeys::JourneyJob.perform_now("Inbox", inbox.id)

      expect(Inbox.find(inbox.id)).to be_waiting
    end

    it "takes a letter posted to the object that is then driven, in the same process" do
      inbox = Inbox.new.tap(&:launch)
      perform_enqueued_jobs
      loaded = Inbox.find(inbox.id)

      courier.post(:hello, to: loaded.journey_handle)

      expect(loaded.traverse(wait: false)).to be_succeeded
      expect(Inbox.find(inbox.id)).to be_succeeded
    end
  end

  describe "a run that is abandoned while it waits for a letter" do
    let(:waiter) do
      Class.new do
        include Journeys::Journey

        stage def look = wait(mail: Symbol)
      end.new
    end

    let(:sender) do
      Class.new do
        include Journeys::Journey

        def initialize(to:) = @to = to

        stage def write = post(:too_late, to: @to)
      end
    end

    def hearing(event)
      heard = []
      listener = ->(name, _journey, **payload) { heard << payload[:mail_class] if name == event }
      outfit = Journeys::Journey.ambient_outfit
      Journeys::Journey.outfitted(outfit.with(listeners: outfit.listeners + [ listener ])) { yield }
      heard
    end

    it "leaves its letters with the courier, and each is announced as unclaimed" do
      waiter.traverse(wait: false)
      courier.post(:hello, to: waiter.journey_handle)

      unclaimed = hearing(:mail_unclaimed) do
        waiter.abandon!(:called_off)
        sender.new(to: waiter.journey_handle).traverse
      end

      expect(unclaimed).to eq([ Symbol, Symbol ])
      expect(courier.held_for(waiter.journey_handle)).to eq(%i[hello too_late])
    end
  end
end
