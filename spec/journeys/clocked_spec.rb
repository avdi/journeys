# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Journeys::Journey.clocked" do # rubocop:disable RSpec/DescribeClass -- a module function, not a class
  let(:bound_at) { Time.utc(2000, 1, 1) }
  let(:bound_clock) { -> { bound_at } }

  def journey_now = Journeys::Journey.now

  def process_time = be_within(2.seconds).of(Time.current)

  describe "inside the block" do
    it "answers now from the bound clock" do
      Journeys::Journey.clocked(bound_clock) do
        expect(journey_now).to eq(bound_at)
        expect(Journeys::Journey.clock.call).to eq(bound_at)
      end
    end

    it "is what a concierge's now reads" do
      Journeys::Journey.clocked(bound_clock) do
        expect(Journeys::Journey::Concierge.new.now).to eq(bound_at)
      end
    end

    it "reads process time again once the block ends" do
      Journeys::Journey.clocked(bound_clock) { nil }

      expect(journey_now).to process_time
    end

    it "reads process time again after a block that raises" do
      expect {
        Journeys::Journey.clocked(bound_clock) { raise "inside" }
      }.to raise_error("inside")

      expect(journey_now).to process_time
    end

    it "restores the outer binding when a nested block ends" do
      inner_at = Time.utc(2001, 1, 1)

      Journeys::Journey.clocked(bound_clock) do
        Journeys::Journey.clocked(-> { inner_at }) { expect(journey_now).to eq(inner_at) }

        expect(journey_now).to eq(bound_at)
      end
    end
  end

  describe "beside other threads" do
    it "leaves a thread started before the block on the process clock" do
      asked = Queue.new
      answered = Queue.new
      bystander = Thread.new {
        asked.pop
        answered << Journeys::Journey.now
      }

      Journeys::Journey.clocked(bound_clock) do
        asked << :now
        expect(answered.pop).to process_time
      end
    ensure
      bystander&.join
    end

    it "hands the binding to a thread started inside the block" do
      Journeys::Journey.clocked(bound_clock) do
        expect(Thread.new { Journeys::Journey.now }.value).to eq(bound_at)
      end
    end
  end

  describe "the process-wide seed" do
    around do |example|
      seeded = Journeys::Journey.process_clock
      example.run
    ensure
      Journeys::Journey.clock = seeded
    end

    it "does not displace the binding when reassigned inside the block, and is the clock once it ends" do
      reseeded_at = Time.utc(2002, 1, 1)

      Journeys::Journey.clocked(bound_clock) do
        Journeys::Journey.clock = -> { reseeded_at }

        expect(journey_now).to eq(bound_at)
      end

      expect(journey_now).to eq(reseeded_at)
    end
  end
end
