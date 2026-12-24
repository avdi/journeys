# frozen_string_literal: true

require "spec_helper"

# ADR-0018: the children a journey has in flight — what exists, as against what a
# save carries. ADR-0018.
#
# The instance variables below belong to the fixture journeys.
RSpec.describe Journeys::Journey::Children do
  before { stub_const("ChildrenProbeError", Class.new(StandardError)) }

  # :reek:UtilityFunction — spec-local fixture builders hold no state.
  # :reek:BooleanParameter — the fixture's job is to be told how to behave.
  def child_class
    Class.new do
      include Journeys::Journey
      def self.name = "ChildrenChildProbe"

      def initialize(fails: false, snags: false)
        @fails = fails
        @snags = snags
      end

      stage def only
        raise ChildrenProbeError if @snags
        fail!(:gave_up) if @fails

        :arrived
      end
    end
  end

  # A parent that records what its register held *during* the excursion, since
  # the whole point is a window that closes.
  def watching_parent(target, **options)
    Class.new do
      include Journeys::Journey
      def self.name = "ChildrenParentProbe"

      attr_reader :live_during

      define_method(:target) { target }
      define_method(:options) { options }

      stage def run_child
        excurse(target.new(**options)) {|trouble| @live_during = journey_children.to_a; trouble }
      end
    end.new
  end

  describe "what it holds" do
    it "is empty for a journey that has excursed nothing" do
      expect(described_class.new).to be_empty
    end

    it "holds a child while it is being driven" do
      run = watching_parent(child_class, snags: true)
      run.traverse

      expect(run.live_during.length).to eq(1)
    end

    it "releases a child that arrived" do
      run = watching_parent(child_class).traverse

      expect(run.journey_children).to be_empty
    end

    it "releases a child that failed, so a terminal child cannot pin memory" do
      run = watching_parent(child_class, fails: true)
      run.traverse

      expect(run.journey_children).to be_empty
    end

    it "keeps a child that merely snagged, because parked is still in flight" do
      child = child_class.new(snags: true)
      register = described_class.new
      register.welcome(child)
      child.traverse

      register.release(child)

      expect(register.length).to eq(1)
    end

    # a declared, argument-free excursion's redrive of its own snagged
    # child welcomes the identical object back under the address it is
    # already held at — this is what keeps that redrive from leaving a
    # duplicate bookkeeping entry behind.
    it "welcomes the same child back under the same address without a second entry" do
      child = child_class.new
      register = described_class.new
      register.welcome(child, as: :probe)

      register.welcome(child, as: :probe)

      expect(register.length).to eq(1)
    end

    it "still welcomes a different child at the same address as its own entry" do
      register = described_class.new
      register.welcome(child_class.new, as: :probe)

      register.welcome(child_class.new, as: :probe)

      expect(register.length).to eq(2)
    end
  end

  describe "an address, and what it is for (ADR-0020, ADR-0018)" do
    let(:concierge) { Journeys::Journey::TestConcierge.new }

    before { outfit_with(concierge:) }

    # A child that parks once and arrives on the drive after, counting how many
    # times it was built — the number an owner's re-entry used to reset.
    # :reek:UtilityFunction — spec-local fixture builder holds no state.
    def parking_child_class(built)
      Class.new do
        include Journeys::Journey
        def self.name = "ChildrenParkingProbe"

        define_method(:initialize) { built << self }

        stage def hold = wait(for: 300)
        stage def only = :arrived
      end
    end

    def owner_of(target, count: 1)
      Class.new do
        include Journeys::Journey
        def self.name = "ChildrenResumeProbe"

        define_method(:target) { target }
        define_method(:count) { count }
        stage def run_children = Array.new(count) { excurse(target) }
      end.new
    end

    it "resumes the child it left on wait rather than building a new one" do
      built = []
      run = owner_of(parking_child_class(built))

      run.traverse
      concierge.advance 300
      run.traverse

      expect(run).to be_succeeded
      expect(built.length).to eq(1)
    end

    it "names nobody where an address is shared, so an ambiguous resume cannot happen" do
      register = described_class.new
      klass = parking_child_class([])
      two = Array.new(2) { register.welcome(klass.new, as: :probe) }
      two.each(&:traverse)

      expect(two).to all(be_waiting)
      expect(register.parked_at(:probe)).to be_nil
    end

    it "leaves a snagged child to be rebuilt, since for a snag the rebuild is the retry" do
      built = []
      snagger = Class.new do
        include Journeys::Journey
        def self.name = "ChildrenSnagProbe"

        define_method(:initialize) { built << self }
        stage def only = raise(ChildrenProbeError)
      end
      run = owner_of(snagger)

      run.traverse
      run.traverse

      expect(built.length).to eq(2)
    end
  end

  describe "the register is not a snapshot member" do
    it "records what exists, where a save carries what a class declared" do
      run = watching_parent(child_class, snags: true)
      run.traverse

      expect(run.snapshot.members).not_to have_key(:journey_children)
    end
  end

  describe "a journey that ends discharges what it held" do
    it "dismisses on arrival" do
      register = described_class.new
      register.welcome(child_class.new)

      register.dismiss

      expect(register).to be_empty
    end

    it "leaves nothing behind when the parent itself is abandoned" do
      target = child_class
      run = Class.new do
        include Journeys::Journey
        def self.name = "ChildrenAbandonProbe"

        define_method(:target) { target }
        stage def run_child = excurse(target.new(snags: true))
      end.new

      run.traverse # snags, so the parked child is still on the register
      expect(run.journey_children.length).to eq(1)

      run.abandon!(:swept)
      expect(run.journey_children).to be_empty
    end
  end

  describe "detachments join the register too" do
    it "holds a detached child that has not been driven" do
      target = child_class
      run = Class.new do
        include Journeys::Journey
        def self.name = "ChildrenDetachProbe"

        define_method(:target) { target }
        stage def split = @fetches = [detach(target)]
        stage def gather = rejoin(@fetches)
      end.new

      run.traverse(to: :gather)
      expect(run.journey_children.length).to eq(1)

      run.traverse
      expect(run.journey_children).to be_empty
    end
  end
end
