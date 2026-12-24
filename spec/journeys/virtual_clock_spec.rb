# frozen_string_literal: true

require "spec_helper"

# ADR-0040 §5: the spec's clock. Virtual, starting at a fixed epoch, and moved
# only by `elapse`, forwards or back.
RSpec.describe Journeys::Journey::VirtualClock do
  let(:epoch) { Time.utc(2000, 1, 1) }
  let(:noon) { Time.utc(2026, 7, 26, 12) }

  it "starts at the epoch" do
    expect(described_class.new.now).to eq(epoch)
  end

  it "advances by a duration" do
    clock = described_class.new(now: noon)

    clock.advance(30)

    expect(clock.now).to eq(noon + 30)
  end

  it "takes a zero duration as a duration, leaving the instant where it was" do
    clock = described_class.new(now: noon)

    clock.advance(0)

    expect(clock.now).to eq(noon)
  end

  it "moves to a named instant" do
    clock = described_class.new(now: noon)

    clock.advance(to: noon + 300)

    expect(clock.now).to eq(noon + 300)
  end

  it "moves backwards to an earlier instant" do
    clock = described_class.new(now: noon)

    clock.advance(to: noon - 300)

    expect(clock.now).to eq(noon - 300)
  end

  it "refuses a duration and an instant together" do
    clock = described_class.new(now: noon)

    expect { clock.advance(30, to: noon) }
      .to raise_error(ArgumentError, "elapse takes a duration or to: an instant")
    expect(clock.now).to eq(noon)
  end

  it "refuses neither a duration nor an instant" do
    expect { described_class.new.advance }
      .to raise_error(ArgumentError, "elapse takes a duration or to: an instant")
  end
end
