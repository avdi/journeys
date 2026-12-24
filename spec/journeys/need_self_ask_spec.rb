# frozen_string_literal: true

require "spec_helper"

# A self-ask: a need asked again while its own default, directly or through
# other defaults, is still answering it. It would recurse without end, so it
# is refused by address, or by name for a declared fresh need (ADR-0037: a
# default never asks its own need).
RSpec.describe Journeys::Journey, "#need self ask" do
  def journey_with(&body)
    klass = Class.new do
      include Journeys::Journey

      attr_reader :seen
    end
    klass.class_eval(&body)
    stub_const("SelfAskProbe", klass)
    klass.new
  end

  def refusal(need:, chain:)
    "need #{need} on SelfAskProbe: asked again while its own default answers it " \
      "(#{chain.join(' → ')}); a default never asks its own need (ADR-0037)"
  end

  let(:stage_error) { Journeys::Journey::StageError }

  it "refuses a default that asks its own need" do
    journey = journey_with {
      stage def look = @seen = need(:x)

      need(:x) { need(:x) }
    }

    expect { journey.traverse! }.to raise_error(stage_error, refusal(need: ":x", chain: %w[:x :x]))
  end

  it "refuses a cycle through another need's default, naming the chain" do
    journey = journey_with {
      stage def look = @seen = need(:x)

      need(:x) { need(:y) }
      need(:y) { need(:x) }
    }

    expect { journey.traverse! }.to raise_error(stage_error, refusal(need: ":x", chain: %w[:x :y :x]))
  end

  it "names only the cycle, not the asks outside it" do
    journey = journey_with {
      stage def look = @seen = need(:outer)

      need(:outer) { need(:x) }
      need(:x) { need(:y) }
      need(:y) { need(:x) }
    }

    expect { journey.traverse! }.to raise_error(stage_error, refusal(need: ":x", chain: %w[:x :y :x]))
  end

  it "refuses an instanced default that asks its own instance" do
    journey = journey_with {
      stage def look = @seen = need(:pick, 3)

      need(:pick) {|id| need(:pick, id) }
    }

    expect { journey.traverse! }
      .to raise_error(stage_error, refusal(need: "pick[3]", chain: %w[pick[3] pick[3]]))
  end

  it "answers another instance of the same name asked inside its default" do
    journey = journey_with {
      stage def look = @seen = need(:pick, 1)

      need(:pick) {|id| id < 3 ? need(:pick, id + 1) : id }
    }

    journey.traverse!

    expect(journey.seen).to eq(3)
  end

  it "withholds a String instance from the chain it names" do
    message_id = "CAF-a1b2c3@mail.example.com"
    journey = journey_with {
      stage define_method(:look) { @seen = need(:thread, message_id) }

      need(:thread) {|id| need(:summary, id) }
      need(:summary) {|id| need(:thread, id) }
    }
    withheld = "<a String of #{message_id.length} characters>"

    expect { journey.traverse! }.to raise_error(stage_error) {|error|
      expect(error.message).to eq(refusal(need: "thread[#{withheld}]",
                                          chain: ["thread[#{withheld}]", "summary[#{withheld}]",
                                                  "thread[#{withheld}]"]))
      expect(error.message).not_to include(message_id)
    }
  end

  describe "a declared fresh need" do
    let(:minter) do
      Class.new {
        attr_reader :asked

        def initialize = @asked = []

        def mint(name) = (@asked << name).size
      }.new
    end

    def traverse_counting_mints(journey)
      journey.traverse!(outfit: Journeys::Journey::Outfit.null.with(minter:))
    end

    it "refuses its default asking it fresh, minting nothing for the refused ask" do
      journey = journey_with {
        stage def look = @seen = need_fresh(:roll)

        need(:roll, fresh: true) { need_fresh(:roll) }
      }

      expect { traverse_counting_mints(journey) }
        .to raise_error(stage_error, refusal(need: ":roll", chain: %w[roll[1] :roll]))
      expect(minter.asked).to eq(%i[roll])
    end

    it "refuses it asked through another need's default, naming the cycle" do
      journey = journey_with {
        stage def look = @seen = need_fresh(:roll)

        need(:roll, fresh: true) { need(:other) }
        need(:other) { need_fresh(:roll) }
      }

      expect { traverse_counting_mints(journey) }
        .to raise_error(stage_error, refusal(need: ":roll", chain: %w[roll[1] :other :roll]))
    end

    it "answers when asked from another need's default" do
      journey = journey_with {
        stage def look = @seen = need(:other)

        need(:roll, fresh: true) { :rolled }
        need(:other) { need_fresh(:roll) }
      }

      traverse_counting_mints(journey)

      expect(journey.seen).to eq(:rolled)
    end
  end

  it "refuses the self-ask when the default is run by itself" do
    journey = journey_with {
      stage def look = nil

      need(:x) { need(:x) }
    }

    expect {
      journey.journey_default_for(:x)
    }.to raise_error(stage_error, refusal(need: ":x", chain: %w[:x :x]))
  end

  it "answers a need whose default asks a need that does not ask back" do
    journey = journey_with {
      stage def look = @seen = need(:x)

      need(:x) { [need(:y), journey_answering_need] }
      need(:y) { :fetched }
    }

    journey.traverse!

    expect(journey.seen).to eq(%i[fetched x])
  end

  it "answers the same need asked again once its default has finished" do
    journey = journey_with {
      stage def look = @seen = Array.new(2) { need(:x) }

      need(:x) { :fetched }
    }

    journey.traverse!

    expect(journey.seen).to eq(%i[fetched fetched])
  end

  it "leaves no ask on the stack once a refusal raised through a default is rescued" do
    journey = journey_with {
      stage def look = @seen = [need(:x), journey_answering_need]

      need(:x) do
        need(:y)
      rescue Journeys::Journey::StageError
        :rescued
      end
      need(:y) { need(:x) }
    }

    journey.traverse!

    expect(journey.seen).to eq([:rescued, nil])
  end
end
