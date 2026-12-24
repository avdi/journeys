# frozen_string_literal: true

require "spec_helper"

# ADR-0041: an action writes no journey state. The watch is how a handover
# sees what one action wrote, whoever wrote it.
RSpec.describe Journeys::Journey::ActionWatch do
  # Each writer is one way an action, or a helper it calls, can write.
  let(:journey_class) do
    Class.new do
      include Journeys::Journey
      def self.name = "WatchedProbe"

      snapshot :runs, :label, :seen
      snapshot bodies: { persist: false }

      need(:repository) { :the_repository }

      def initialize
        @runs = []
        @label = +"draft"
        @seen = { "a" => 1 }
        @scratch = :before
        @cache = []
        @bodies = +"raw"
      end

      stage def hand_over = nil

      def append_run = @runs << 1
      def amend_label = @label << "!"
      def forget_seen = @seen.delete("a")
      def reassign_equal_runs = @runs = []
      def replace_bodies = @bodies = +"raw"
      def assign_scratch = @scratch = :after
      def keep_outcomes = @outcomes = { kept: 1 }
      def drop_scratch = remove_instance_variable(:@scratch)
      def fill_cache = @cache << 1
      def scribble_framework_register = @journey_scribbled = true
      def read_repository = repository

      def keep_outcomes_and_forget_seen
        keep_outcomes
        forget_seen
      end

      def assign_scratch_and_fail
        assign_scratch
        raise "kaput"
      end

      def keep_nothing = @nothing = nil
      def forget_nothing = remove_instance_variable(:@nothing)
    end
  end

  let(:journey) { journey_class.new }
  let(:watch) { described_class.new(journey) }

  def touched_by(writer)
    watch.around(->(**) { journey.__send__(writer) }).call
    watch.touched
  end

  describe "a snapshot member" do
    it "is written when mutated in place" do
      expect(touched_by(:append_run)).to eq([:runs])
    end

    it "is written when a String member is mutated in place" do
      expect(touched_by(:amend_label)).to eq([:label])
    end

    it "is written when an entry is deleted" do
      expect(touched_by(:forget_seen)).to eq([:seen])
    end

    it "is not written when reassigned an equal value" do
      expect(touched_by(:reassign_equal_runs)).to be_empty
    end

    it "is compared by identity when it never persists" do
      expect(touched_by(:replace_bodies)).to eq([:bodies])
    end
  end

  describe "any other instance variable" do
    it "is written when assigned" do
      expect(touched_by(:assign_scratch)).to eq([:scratch])
    end

    it "is written when it comes into being" do
      expect(touched_by(:keep_outcomes)).to eq([:outcomes])
    end

    it "is written when removed" do
      expect(touched_by(:drop_scratch)).to eq([:scratch])
    end

    it "is not seen mutated in place, having no data form to compare" do
      expect(touched_by(:fill_cache)).to be_empty
    end
  end

  it "never counts the framework's own registers as the action's" do
    expect(touched_by(:scribble_framework_register)).to be_empty
  end

  it "never counts a need's cache, warmed by reading a companion, as the action's" do
    expect(touched_by(:read_repository)).to be_empty
  end

  it "says every name it saw written, sorted, frozen and without the @" do
    touched = touched_by(:keep_outcomes_and_forget_seen)

    expect([touched, touched.frozen?]).to eq([%i[outcomes seen], true])
  end

  it "has touched nothing when the action never runs" do
    watch.around(->(**) { journey.assign_scratch })

    expect(watch.touched).to eq([])
  end

  it "hands the action its arguments and block, and the enactor the action's answer" do
    action = ->(*args, **kwargs, &block) { [args, kwargs, block.call] }

    expect(watch.around(action).call(1, 2, item: 3) { :blocked }).to eq([[1, 2], { item: 3 }, :blocked])
  end

  it "sees an ivar come into being holding nil" do
    expect(touched_by(:keep_nothing)).to eq([:nothing])
  end

  it "sees an ivar that held nil go" do
    journey.keep_nothing

    expect(touched_by(:forget_nothing)).to eq([:nothing])
  end

  it "adds a second run's writes to the first's, for an enactor that runs the action twice" do
    twice = watch.around(->(writer) { journey.__send__(writer) })
    twice.call(:assign_scratch)
    twice.call(:append_run)

    expect(watch.touched).to eq(%i[runs scratch])
  end

  describe "a journey it cannot picture" do
    before do
      allow(journey.journey_snapshotter).to receive(:captured_members).and_raise(ArgumentError, "the secret")
    end

    it "lets the action run and answer, and says what stopped it by class alone" do
      answer = watch.around(->(**) { journey.assign_scratch }).call

      expect([answer, watch.payload]).to eq([:after, { touched: [], unpictured: "ArgumentError" }])
    end
  end

  it "says what the action wrote on the event" do
    touched_by(:assign_scratch)

    expect(watch.payload).to eq(touched: [:scratch])
  end

  it "lets an action's failure through, having touched nothing" do
    failing = watch.around(->(**) { journey.assign_scratch_and_fail })

    expect { failing.call }.to raise_error("kaput")
    expect(watch.touched).to eq([])
  end

  describe "a durable journey's field" do
    let(:haven) { Journeys::Journey::MemoryHaven.new }
    let(:journey) { DurableWatchProbe.new(owner: "someone") }

    around do |example|
      registry = Journeys::Journey::HavenRegistry.new("DurableWatchProbe" => haven)
      Journeys::Journey.with_havens(registry) { example.run }
    end

    before do
      stub_const("DurableWatchProbe", Class.new do
        include Journeys::Journey::Durable

        field :owner, required: true
        field :count, default: 0
        field :pending, default: []

        stage def gather = nil

        def read_fields = count + pending.size

        def count_not_a_number = self.count = Float::NAN

        def write_fields
          self.count += 1
          pending << "a"
        end
      end)
    end

    it "is compared, when JSON cannot write it, by what inspect makes of it" do
      expect(touched_by(:count_not_a_number)).to eq([:count])
    end

    it "is not written by its first read" do
      expect(touched_by(:read_fields)).to be_empty
    end

    it "is written when assigned, or when its value is mutated in place" do
      expect(touched_by(:write_fields)).to eq(%i[count pending])
    end
  end
end
