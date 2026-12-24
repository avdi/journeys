# frozen_string_literal: true

require "spec_helper"

RSpec.describe Journeys::Journey::RepeatThrottle do
  subject(:throttle) { described_class.new(release_when:) }

  let(:release_when) { described_class::EVERY_DECADE }
  let(:key_class) do
    Struct.new(:name) do
      def residual_warning(count) = "#{name} repeated #{count} more time(s)"
    end
  end
  let(:key) { key_class.new("probe") }

  # Each call's yield, or :silent when the throttle yields nothing.
  def outcomes(calls, on: key)
    Array.new(calls) do
      outcome = :silent
      throttle.report(on) {|suppressed| outcome = suppressed }
      outcome
    end
  end

  def released_at(calls, on: key)
    outcomes(calls, on:).each_with_index.filter_map {|outcome, index|
      [index + 1, outcome] unless outcome == :silent
    }
  end

  def residual_counts
    warnings = []
    allow(Kernel).to receive(:warn) {|message| warnings << message }
    throttle.send(:flush)
    warnings.map {|message| message[/(\d+) more time/, 1].to_i }
  end

  describe "EVERY_DECADE" do
    let(:decade) { described_class::EVERY_DECADE }

    it "is true at every power of ten up to 10**9 and false at each one's neighbours" do
      (0..9).map {|exponent| 10**exponent }.each do |power|
        expect(decade.call(power)).to be(true), "expected #{power} to release"
        expect(decade.call(power + 1)).to be(false), "expected #{power + 1} not to release"
        expect(decade.call(power - 1)).to be(false), "expected #{power - 1} not to release"
      end
    end

    it "is true at exactly the powers of ten and nothing between, from 2 up to 10**6" do
      expect((2..10**6).select(&decade)).to eq([10, 100, 1_000, 10_000, 100_000, 1_000_000])
    end

    it "is false at multiples of a power of ten that are not one" do
      expect([20, 200, 110, 1_010, 5 * 10**8, 11 * 10**8].map(&decade)).to all(be(false))
    end
  end

  describe ".every" do
    it "releases on every nth repeat, the occurrence after each multiple of n" do
      expect((2..10).select(&described_class.every(3))).to eq([4, 7, 10])
    end
  end

  describe "#report" do
    it "yields nil for a key's first occurrence" do
      expect(outcomes(1)).to eq([nil])
    end

    it "releases on the 1st, 10th and 100th occurrence, carrying the count suppressed before each" do
      expect(released_at(101)).to eq([[1, nil], [10, 8], [100, 89]])
    end

    it "releases 7 times across a million occurrences, every one accounted for" do
      released = released_at(1_000_000)

      expect(released.map(&:first)).to eq([1, 10, 100, 1_000, 10_000, 100_000, 1_000_000])
      expect(released.map(&:last)).to eq([nil, 8, 89, 899, 8_999, 89_999, 899_999])
      expect(released.filter_map(&:last).sum).to eq(999_993)
      expect(residual_counts).to eq([])
    end

    it "tallies two keys independently" do
      other = key_class.new("other")
      outcomes(9)

      expect(released_at(10, on: other)).to eq([[1, nil], [10, 8]])
      expect(released_at(1)).to eq([[1, 8]])
    end

    it "treats keys with equal values as the same key" do
      outcomes(9)

      expect(outcomes(1, on: key_class.new("probe"))).to eq([8])
    end
  end

  describe "with every(100), the quarantine cadence" do
    let(:release_when) { described_class.every(100) }

    it "reports the first occurrence, then every 100th repeat with 99 suppressed before it" do
      expect(released_at(351)).to eq([[1, nil], [101, 99], [201, 99], [301, 99]])
      expect(residual_counts).to eq([50])
    end
  end

  describe "with every(1)" do
    let(:release_when) { described_class.every(1) }

    it "reports every occurrence, suppressing none" do
      expect(outcomes(4)).to eq([nil, 0, 0, 0])
    end
  end

  describe "#flush" do
    it "warns once per key with repeats still pending, and clears them" do
      outcomes(5)
      outcomes(1, on: key_class.new("quiet"))

      expect(residual_counts).to eq([4])
      expect(residual_counts).to eq([])
    end
  end

  describe "MAX_TRACKED" do
    let(:release_when) { described_class.every(100) }

    before { stub_const("#{described_class}::MAX_TRACKED", 3) }

    it "makes room for a new key by forgetting the keys with nothing pending" do
      pending_key = key_class.new("pending")
      quiet_key = key_class.new("quiet")
      outcomes(2, on: pending_key)
      outcomes(1, on: quiet_key)
      outcomes(1)

      outcomes(1, on: key_class.new("newcomer"))

      expect(outcomes(1, on: quiet_key)).to eq([nil])
      expect(outcomes(1, on: pending_key)).to eq([:silent])
      expect(residual_counts).to eq([2])
    end

    it "forgets the oldest key when every key has repeats pending, warning its count rather than losing it" do
      warnings = []
      allow(Kernel).to receive(:warn) {|message| warnings << message }
      %w[first second third fourth].each {|name| outcomes(2, on: key_class.new(name)) }

      expect(throttle.instance_variable_get(:@tallies).size).to eq(3)
      expect(warnings).to eq(["first repeated 1 more time(s)"])
      expect(outcomes(1, on: key_class.new("first"))).to eq([nil])
    end

    it "stays within its bound when every new key repeats once" do
      allow(Kernel).to receive(:warn)
      20.times {|n| outcomes(2, on: key_class.new("key-#{n}")) }

      expect(throttle.instance_variable_get(:@tallies).size).to be <= 3
      expect(Kernel).to have_received(:warn).exactly(17).times
    end
  end

  describe "under concurrent reports of one key" do
    let(:release_when) { described_class.every(7) }

    it "accounts for every occurrence exactly once" do
      threads    = 8
      iterations = 5_000
      yielded    = Queue.new

      Array.new(threads) do
        Thread.new { iterations.times { throttle.report(key) {|suppressed| yielded << suppressed } } }
      end.each(&:join)

      reports = Array.new(yielded.size) { yielded.pop }
      expect(reports.size + reports.compact.sum + residual_counts.sum).to eq(threads * iterations)
    end
  end
end
