# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Journeys.clocked" do # rubocop:disable RSpec/DescribeClass -- a module function, not a class
  let(:bound_at) { Time.utc(2000, 1, 1) }
  let(:bound_clock) { -> { bound_at } }

  def journey_now = Journeys.now

  def process_time = be_within(2.seconds).of(Time.current)

  describe "inside the block" do
    it "answers now from the bound clock" do
      Journeys.clocked(bound_clock) do
        expect(journey_now).to eq(bound_at)
        expect(Journeys.clock.call).to eq(bound_at)
      end
    end

    it "is what a concierge's now reads" do
      Journeys.clocked(bound_clock) do
        expect(Journeys::Concierge.new.now).to eq(bound_at)
      end
    end

    it "reads process time again once the block ends" do
      Journeys.clocked(bound_clock) { nil }

      expect(journey_now).to process_time
    end

    it "reads process time again after a block that raises" do
      expect {
        Journeys.clocked(bound_clock) { raise "inside" }
      }.to raise_error("inside")

      expect(journey_now).to process_time
    end

    it "restores the outer binding when a nested block ends" do
      inner_at = Time.utc(2001, 1, 1)

      Journeys.clocked(bound_clock) do
        Journeys.clocked(-> { inner_at }) { expect(journey_now).to eq(inner_at) }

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
        answered << Journeys.now
      }

      Journeys.clocked(bound_clock) do
        asked << :now
        expect(answered.pop).to process_time
      end
    ensure
      bystander&.join
    end

    it "hands the binding to a thread started inside the block" do
      Journeys.clocked(bound_clock) do
        expect(Thread.new { Journeys.now }.value).to eq(bound_at)
      end
    end
  end

  describe "the process-wide seed" do
    around do |example|
      seeded = Journeys.process_clock
      example.run
    ensure
      Journeys.clock = seeded
    end

    it "does not displace the binding when reassigned inside the block, and is the clock once it ends" do
      reseeded_at = Time.utc(2002, 1, 1)

      Journeys.clocked(bound_clock) do
        Journeys.clock = -> { reseeded_at }

        expect(journey_now).to eq(bound_at)
      end

      expect(journey_now).to eq(reseeded_at)
    end
  end
end
