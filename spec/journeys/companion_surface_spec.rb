# frozen_string_literal: true

require "spec_helper"

# A companion declares the methods a journey touches on it (ADR-0044), and the
# test bench holds the journey to that declaration: the first hop of every send
# is judged, and the bodies of need defaults and enact/transact actions are
# holes where the real companion is free to chain.
# rubocop:disable RSpec/DescribeClass
RSpec.describe "Journey companion surface" do
  let(:store_fake) do
    Class.new do
      attr_reader :stored

      def find(*) = Struct.new(:ids) { def map(&) = ids.map(&) }.new([1, 2])
      def store(item) = (@stored ||= []) << item
      def size = 2
      def names = %w[a b]
    end.new
  end

  let(:journey_class) do
    Class.new do
      include Journeys::Journey
      def self.name = "SurfaceProbe"

      attr_reader :seen, :stored_ids

      companion :repo, queries: %i[find names], commands: %i[store]

      stage def read_ids = @seen = drafts
      stage def read_pairs = @seen = labelled
      stage def write_one = save(item: :an_item)

      need(:drafts) { repo.find(1, 2).map { _1 * 10 } }
      need(:labelled) { repo.names.zip(repo.find(1, 2).map { _1 * 10 }) }
      enact(:save) {|item:| repo.store(item) }
    end
  end
  let(:scout) do
    Journeys::Journey::TestBench::Scout
      .new(bench: Journeys::Journey::TestBench.new(registry: Journeys::Journey::TestBench::Registry.new),
           journey_class:).tap {|scout| scout.start(journey_class.new) }
  end

  before { scout.accompany(repo: store_fake) }

  def drive(stage)
    scout.passthrough(:drafts, :labelled, :save)
    scout.traverse(through: stage)
  end

  def refusal_from(&stage_body)
    probe = Class.new(journey_class) do
      def self.name = "SurfaceStageProbe"
      define_method(:probed, &stage_body)
      stage :probed
    end
    probe_scout = Journeys::Journey::TestBench::Scout
      .new(bench: Journeys::Journey::TestBench.new(registry: Journeys::Journey::TestBench::Registry.new),
           journey_class: probe)
    probe_scout.start(probe.new)
    probe_scout.accompany(repo: store_fake)
    probe_scout.traverse(through: :probed)
    nil
  rescue Journeys::Journey::UndeclaredCompanionUse => e
    e.message
  end

  it "lets a need default chain off a declared query" do
    expect(drive(:read_ids).seen).to eq([10, 20])
  end

  it "lets one need default call two different declared queries" do
    expect(drive(:read_pairs).seen).to eq([["a", 10], ["b", 20]])
  end

  it "lets an enact action call a declared command" do
    drive(:write_one)

    expect(store_fake.stored).to eq([:an_item])
  end

  it "refuses a declared query made outside a need default, naming the fix" do
    expect(refusal_from { repo.find(1) }).to match(/:find called outside any hole.*`need`/)
  end

  it "refuses a method in none of the lists" do
    expect(refusal_from {
      repo.size
    }).to match(%r{:size is in none of its queries:/commands:/transactions: lists})
  end

  it "refuses a command called outside an enact action" do
    expect(refusal_from { repo.store(:x) }).to match(/commands entry point :store called outside any hole/)
  end

  it "answers an optional companion's predicate without sending to the guard" do
    optional = Class.new do
      include Journeys::Journey
      def self.name = "OptionalSurfaceProbe"
      attr_reader :present

      companion :repo, optional: true, queries: %i[find]
      stage def ask = @present = repo?
    end
    probe = Journeys::Journey::TestBench::Scout.new(
      bench: Journeys::Journey::TestBench.new(registry: Journeys::Journey::TestBench::Registry.new),
      journey_class: optional
    )
    probe.start(optional.new)
    probe.accompany(repo: store_fake)

    expect(probe.traverse(through: :ask).present).to be(true)
  end

  describe "declaring" do
    it "files each method under one kind of thing" do
      expect { Class.new { include Journeys::Journey; companion :x, queries: %i[a], commands: %i[a] } }
        .to raise_error(ArgumentError, /filed under more than one/)
    end

    it "takes method names as symbols" do
      expect { Class.new { include Journeys::Journey; companion :x, queries: ["a"] } }
        .to raise_error(ArgumentError, /names methods as symbols/)
    end

    it "leaves a companion with no lists open to every send" do
      open = Class.new do
        include Journeys::Journey
        def self.name = "OpenProbe"
        attr_reader :size

        companion(:repo) { :unused }
        stage def ask = @size = repo.size
      end
      open_scout = Journeys::Journey::TestBench::Scout.new(
        bench: Journeys::Journey::TestBench.new(registry: Journeys::Journey::TestBench::Registry.new),
        journey_class: open
      )
      open_scout.start(open.new)
      open_scout.accompany(repo: store_fake)

      expect(open_scout.traverse(through: :ask).size).to eq(2)
    end
  end

  describe Journeys::Journey::Hole do
    it "stands outside every hole for a stage body" do
      described_class.within(:command) do
        described_class.outside { expect(described_class.current).to be_nil }
      end
    end

    it "restores the outer hole when the inner one raises" do
      described_class.within(:query) do
        expect { described_class.within(:command) { raise "boom" } }.to raise_error("boom")
        expect(described_class.current).to eq(:query)
      end
      expect(described_class.current).to be_nil
    end
  end
end
# rubocop:enable RSpec/DescribeClass
