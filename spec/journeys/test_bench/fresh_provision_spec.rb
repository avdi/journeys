# frozen_string_literal: true

require "spec_helper"

# `provide_fresh` (ADR-0040): a generator answering every fresh ask of a
# name, handed the minted instance only when its arity asks for it, and
# refused on a need that is not asked fresh.
RSpec.describe Journeys::Journey::TestBench::FreshProvision do
  let(:need) { Journeys::Journey::Need }
  let(:refused) { Journeys::Journey::TestBench::ProvisionRefused }
  let(:journey_class) do
    Class.new do
      include Journeys::Journey
      def self.name = "FreshProvisionProbe"

      need(:roll, fresh: true) {|id| id }
      need(:time_settled) { :settled }
    end
  end

  def asked(nth) = need.minted(:roll, nth)

  def answers(provision) = [1, 2, 3].map {|nth| provision.answer(asked(nth), journey: nil) }

  describe "#answer" do
    it "runs the block at every ask, never keeping an answer" do
      calls = 0
      provision = described_class.new(proc { calls += 1 })

      twice = Array.new(2) { provision.answer(asked(1), journey: nil) }

      expect(twice).to eq([1, 2])
    end

    it "hands a block taking a positional parameter the minted instance" do
      expect(answers(described_class.new(proc {|nth| nth * 10 }))).to eq([10, 20, 30])
      expect(answers(described_class.new(proc {|*instances| instances }))).to eq([[1], [2], [3]])
    end

    it "hands a block taking no parameter nothing, a lambda included" do
      expect(answers(described_class.new(-> { :rolled }))).to eq(%i[rolled rolled rolled])
    end

    it "answers a Ticks' instant for each ask" do
      from = Time.utc(2000, 1, 1)
      ticks = Journeys::Journey::TestBench::Ticks.new(from:, every: 60)

      expect(answers(described_class.new(ticks))).to eq([from, from + 60, from + 120])
    end

    it "runs the block through `run:`, reading its arity from the block itself" do
      ran = ->(generator, arguments) { [:ran, generator.call(*arguments)] }

      expect(described_class.new(proc {|nth| nth }, run: ran).answer(asked(2), journey: nil)).to eq([:ran, 2])
      expect(described_class.new(-> { :plain }, run: ran).answer(asked(2), journey: nil)).to eq(%i[ran plain])
    end

    it "refuses an address no minter named, whatever its instance, naming provide(:x, n)" do
      provision = described_class.new(proc { :rolled })

      expect { provision.answer(need[:roll, 1], journey: nil) }.to raise_error(
        refused,
        "roll[1] was asked once per address, not need_fresh(:roll); provide_fresh(:roll) answers " \
        "fresh asks only — provide one value: provide(:roll, 1) { … }"
      )
      expect { provision.answer(:roll, journey: nil) }
        .to raise_error(refused, /\A:roll was asked once per address.*provide\(:roll\) \{ … \}\z/)
    end

    it "answers a minted address whatever journey is in play" do
      provision = described_class.new(proc {|nth| nth })

      expect(provision.answer(asked(5), journey: journey_class.new)).to eq(5)
    end

    it "refuses a block answering nil" do
      message = "provide_fresh(:roll) answered nil; a provision cannot be nil — " \
                "answer a value, or passthrough(:roll)"

      expect { described_class.new(proc { }).answer(asked(1), journey: nil) }.to raise_error(refused, message)
    end
  end

  describe ".new" do
    let(:parameters_refusal) do
      "a provide_fresh block takes the minted instance or nothing, never a keyword: {|n| … } or { … }"
    end

    it "refuses a block naming two positional parameters" do
      expect { described_class.new(proc {|_nth, _journey| :two }) }
        .to raise_error(ArgumentError, parameters_refusal)
    end

    it "refuses a block naming a keyword" do
      expect { described_class.new(proc {|k:| k }) }.to raise_error(ArgumentError, parameters_refusal)
    end
  end

  describe ".need_for" do
    def need_for(*address, journey_class: self.journey_class, **pairs, &block)
      described_class.need_for(address, pairs, block, journey_class:)
    end

    it "answers the name a fresh or undeclared need is provided under" do
      expect(need_for(:roll) { 1 }).to eq(need[:roll])
      expect(need_for(:token) { 1 }).to eq(need[:token])
      expect(need_for(:roll, journey_class: Object) { 1 }).to eq(need[:roll])
    end

    it "refuses a name with no block" do
      expect { need_for(:roll) }.to raise_error(
        ArgumentError,
        "provide_fresh(:roll) takes a block, run at each fresh ask; for one value, provide(:roll) { … }"
      )
    end

    it "refuses pairs" do
      expect { need_for(roll: 1) }.to raise_error(
        ArgumentError,
        "provide_fresh takes a name and a block, not pairs; for one value, provide(:roll) { … }"
      )
    end

    it "refuses an instance" do
      expect { need_for(:roll, 3) { 1 } }.to raise_error(
        ArgumentError,
        "provide_fresh(roll[3]) answers every fresh ask of :roll; pin one with provide(:roll, 3) { … }"
      )
    end

    it "refuses a need its class declares asked once per address" do
      expect { need_for(:time_settled) { 1 } }.to raise_error(
        ArgumentError,
        ":time_settled on FreshProvisionProbe is asked once per address; " \
        "provide one value: provide(:time_settled) { t }"
      )
    end
  end
end
