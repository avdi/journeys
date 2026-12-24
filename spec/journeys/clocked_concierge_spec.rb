# frozen_string_literal: true

require "spec_helper"

# ADR-0040 §5: a test concierge reads and moves the clock it is given, which
# starts at the epoch unless the spec says otherwise.
RSpec.describe Journeys::Journey::ClockedConcierge do
  let(:epoch) { Time.utc(2000, 1, 1) }
  let(:noon) { Time.utc(2026, 7, 26, 12) }

  describe Journeys::Journey::TestConcierge do
    it "starts at the epoch" do
      expect(described_class.new.now).to eq(epoch)
    end

    it "reads and advances the clock it is given" do
      clock = Journeys::Journey::VirtualClock.new(now: noon)
      concierge = described_class.new(clock:)

      concierge.advance(60)

      expect(clock.now).to eq(noon + 60)
      expect(concierge.now).to be(clock.now)
    end

    it "takes no now:, only a clock" do
      expect { described_class.new(now: noon) }.to raise_error(ArgumentError, /unknown keyword: :now/)
    end
  end

  describe Journeys::Journey::TestFiberConcierge do
    it "starts at the epoch" do
      expect(described_class.new.now).to eq(epoch)
    end

    it "reads and advances the clock it is given" do
      clock = Journeys::Journey::VirtualClock.new(now: noon)
      concierge = described_class.new(clock:)

      concierge.advance(to: noon + 90)

      expect(clock.now).to eq(noon + 90)
      expect(concierge.now).to be(clock.now)
    end

    it "takes no now:, only a clock" do
      expect { described_class.new(now: noon) }.to raise_error(ArgumentError, /unknown keyword: :now/)
    end

    it "refuses a clock it cannot wait by moving" do
      expect { described_class.new(clock: Object.new) }
        .to raise_error(ArgumentError, "TestFiberConcierge waits by moving its clock; give it a VirtualClock")
    end

    # Only a VirtualClock keeps a process-time clock out of a lobby that waits by advancing it.
    it "refuses a clock that only answers like a virtual one" do
      lookalike = Struct.new(:now) { def advance(seconds = nil, to: nil) = self.now = to || (now + seconds) }

      expect { described_class.new(clock: lookalike.new(noon)) }
        .to raise_error(ArgumentError, "TestFiberConcierge waits by moving its clock; give it a VirtualClock")
    end
  end
end
