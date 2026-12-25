# frozen_string_literal: true

require "spec_helper"

# ADR-0016: `relay` — succession rather than nesting.
# ADR-0016.
#
# The instance variables below belong to the fixture *journeys* — they are stage
# bodies, not example state.
# rubocop:disable RSpec/DescribeClass
RSpec.describe "Journey#relay" do
  before { stub_const("SuccessionProbeError", Class.new(StandardError)) }

  # :reek:UtilityFunction — spec-local fixture builders hold no state.
  def successor_class
    Class.new do
      include Journeys::Journey
      def self.name = "SuccessorProbe"

      attr_reader :product

      def initialize(product: :from_the_successor) = @product = product

      stage def finish = @product
    end
  end

  def failing_successor_class
    Class.new do
      include Journeys::Journey
      def self.name = "FailingSuccessorProbe"

      stage def finish = fail!(:successor_gave_up)
    end
  end

  def predecessor_of(next_class, &hand_over)
    Class.new do
      include Journeys::Journey
      def self.name = "PredecessorProbe"

      define_method(:next_class) { next_class }

      stage :hand_over
      define_method(:hand_over, &hand_over)
      stage def unreachable_within_this_journey = nil
    end
  end

  def handing_over(next_class = successor_class)
    predecessor_of(next_class) { relay(next_class) }.new
  end

  describe "the succession itself" do
    it "commits the successor when the declaring stage completes" do
      run = handing_over.traverse

      expect(run.journey_successor).to be_a(Journeys::Journey)
    end

    it "leaves the predecessor finished, not diverted" do
      run = handing_over.traverse

      expect(run).to be_succeeded
      expect(run).to be_finished
    end

    it "leaves no successor behind when the declaring stage snags" do
      run = predecessor_of(successor_class) {
        relay(next_class)
        raise SuccessionProbeError
      }.new.traverse

      expect(run).to be_snagged
      expect(run.journey_successor).to be_nil
    end
  end

  describe "the conveyance loops onto it" do
    it "drives the successor to completion in the same drive" do
      run = handing_over.traverse

      expect(run.journey_successor).to be_succeeded
      expect(run.journey_successor.product).to eq(:from_the_successor)
    end

    it "still answers self, so a caller's contract does not move" do
      run = handing_over
      expect(run.traverse).to be(run)
    end

    it "raises from the strict form when the successor is the one that failed" do
      run = handing_over(failing_successor_class)

      expect { run.traverse! }.to raise_error(Journeys::Journey::JourneyError)
    end

    it "walks to the end of the chain" do
      run = handing_over.traverse

      expect(run.journey_last).to be(run.journey_successor)
    end
  end

  describe "the drive's terms travel to the successor" do
    def napping_successor_class
      Class.new do
        include Journeys::Journey
        def self.name = "NappingSuccessorProbe"

        stage def nap = wait(for: 3600)
      end
    end

    # Records how each wait was attended, and never sleeps.
    def recording_concierge(asked)
      Class.new(Journeys::Journey::Concierge) {
        define_method(:attend) do |wait, blocking: true|
          asked << blocking
          super(wait, blocking: false)
        end
      }.new
    end

    it "does not make a wait: false drive wait for the successor" do
      asked = []
      run = handing_over(napping_successor_class)

      run.traverse(wait: false, concierge: recording_concierge(asked))

      expect(run.journey_last).to be_waiting
      expect(asked).to eq([false])
    end

    it "lets a drive that waits wait for the successor" do
      asked = []
      run = handing_over(napping_successor_class)

      run.traverse(concierge: recording_concierge(asked))

      expect(asked).to eq([true])
    end

    it "shows the successor's stages to the drive's own listeners" do
      seen = []
      listener = ->(event, journey, **) { seen << [event, journey.class.name] }

      handing_over.traverse(listeners: [listener])

      expect(seen).to include([:stage_committed, "SuccessorProbe"])
    end
  end

  describe "what crosses the link, and what does not" do
    it "starts the successor on a fresh log, so past? stays a local question" do
      run = handing_over.traverse

      expect(run.log).to include("hand_over")
      expect(run.journey_successor.log).not_to include("hand_over")
    end

    it "keeps the enacted ledger reachable, so the idempotency guard does not weaken" do
      run = predecessor_of(successor_class) {
        enact(:notification) { :sent }
        relay(next_class)
      }.new.traverse

      expect(run.journey_successor).to be_enacted(:notification)
    end

    it "answers when the predecessor's handover happened, through the link" do
      run = predecessor_of(successor_class) {
        enact(:notification) { :sent }
        relay(next_class)
      }.new.traverse

      expect(run.journey_successor.enacted_at(:notification)).to be_a(String)
    end

    it "names what the successor took over from" do
      run = handing_over.traverse

      expect(run.journey_successor.journey_predecessor).to be(run)
    end

    it "is nothing of the sort for a journey that succeeded nobody" do
      expect(handing_over.journey_predecessor).to be_nil
    end
  end

  describe "the successor is kitted out like any other child" do
    it "inherits the predecessor's explicit provisioner" do
      run = handing_over
      run.provisioner = { anything: :from_the_predecessor }
      run.traverse

      expect(run.journey_successor.journey_provisioner).to eq(anything: :from_the_predecessor)
    end

    it "takes constructor arguments the way the class form does" do
      target = successor_class
      run = predecessor_of(target) { relay(next_class, product: :configured) }.new.traverse

      expect(run.journey_successor.product).to eq(:configured)
    end
  end
end
# rubocop:enable RSpec/DescribeClass
