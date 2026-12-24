# frozen_string_literal: true

require "spec_helper"

# §D.2: the bench's standing answers for well-known need names, layered so a
# nearer registry shadows a farther one, memoized per scout.
RSpec.describe Journeys::Journey::TestBench::Registry do
  # :reek:UncommunicativeVariableName — named to dodge rubocop-rspec's
  # globally-included CopHelper#registry, which otherwise shadows a
  # same-named `subject` here whenever any spec/rubocop/** file has
  # already loaded (CopHelper is `config.include`d with no metadata
  # filter, so its method wins over this group's own `let` once
  # included later in the ancestry).
  subject(:bench_registry) { described_class.new }

  # A scout as a registry reads one: a memoization key by identity, and the
  # journey it hands each provision answering an asked address.
  let(:scout_shape) do
    Class.new do
      attr_reader :journey

      def initialize(journey) = @journey = journey
    end
  end

  def a_scout(journey: nil) = scout_shape.new(journey)

  describe "#register / #answers? / #resolve" do
    it "answers a registered name" do
      bench_registry.register(:item_repository) { :fake_repository }

      expect(bench_registry.answers?(:item_repository)).to be(true)
      expect(bench_registry.resolve(:item_repository, a_scout)).to eq(:fake_repository)
    end

    it "does not answer an unregistered name" do
      expect(bench_registry.answers?(:transcriber)).to be(false)
    end

    it "raises when asked to resolve a name nothing registered" do
      expect { bench_registry.resolve(:nothing, a_scout) }.to raise_error(ArgumentError, /nothing/)
    end
  end

  describe "#child" do
    it "shadows the parent's registration when it registers its own" do
      child = bench_registry.child
      bench_registry.register(:item_repository) { :parent_repo }
      child.register(:item_repository) { :child_repo }

      expect(child.resolve(:item_repository, a_scout)).to eq(:child_repo)
    end

    it "falls through to the parent for a name it does not register itself" do
      child = bench_registry.child
      bench_registry.register(:item_repository) { :parent_repo }

      expect(child.answers?(:item_repository)).to be(true)
      expect(child.resolve(:item_repository, a_scout)).to eq(:parent_repo)
    end
  end

  describe "memoization" do
    it "resolves a name once per scout, so the same object answers twice" do
      calls = 0
      bench_registry.register(:item_repository) do
        calls += 1
        Object.new
      end
      scout = a_scout

      first = bench_registry.resolve(:item_repository, scout)
      second = bench_registry.resolve(:item_repository, scout)

      expect(second).to be(first)
      expect(calls).to eq(1)
    end

    it "resolves separately for a different scout" do
      bench_registry.register(:item_repository) { Object.new }
      scout_a = a_scout
      scout_b = a_scout

      resolved_a = bench_registry.resolve(:item_repository, scout_a)
      resolved_b = bench_registry.resolve(:item_repository, scout_b)

      expect(resolved_a).not_to be(resolved_b)
    end
  end

  describe "by address" do
    let(:need) { Journeys::Journey::Need }

    it "resolves an instanced registration ahead of the same layer's name registration" do
      bench_registry.register(:answer) { :every_answer }
      bench_registry.register(need[:answer, 3]) { :third_answer }

      expect(bench_registry.resolve(need[:answer, 3], a_scout)).to eq(:third_answer)
      expect(bench_registry.resolve(need[:answer, 4], a_scout)).to eq(:every_answer)
    end

    it "a nearer layer's name registration beats a farther layer's instanced one" do
      child = bench_registry.child
      bench_registry.register(need[:answer, 3]) { :farther_third }
      child.register(:answer) { :nearer_every }

      expect(child.resolve(need[:answer, 3], a_scout)).to eq(:nearer_every)
    end

    it "memoizes per scout per asked address on the answering layer" do
      bench_registry.register(:answer) { Object.new }
      scout = a_scout

      bare = bench_registry.resolve(:answer, scout)
      third = bench_registry.resolve(need[:answer, 3], scout)

      expect(third).not_to be(bare)
      expect(bench_registry.resolve(need[:answer, 3], scout)).to be(third)
      expect(bench_registry.resolve(need[:answer], scout)).to be(bare)
    end

    it "a child layer does not memoize an answer it delegated" do
      child = bench_registry.child
      calls = 0
      bench_registry.register(:answer) { calls += 1 }
      scout = a_scout

      child.resolve(:answer, scout)
      child.register(:answer) { :nearer_answer }

      expect(child.resolve(:answer, scout)).to eq(:nearer_answer)
      expect(calls).to eq(1)
    end

    it "answers? is true for an instanced key served by a name registration" do
      child = bench_registry.child
      bench_registry.register(:answer) { :every_answer }

      expect(child.answers?(need[:answer, 3])).to be(true)
      expect(child.answers?(need[:other, 3])).to be(false)
    end

    it "keeps Symbol keys for companion registries unchanged" do
      bench_registry.register(:"Not A Need") { :companion }

      expect(bench_registry.answers?(:"Not A Need")).to be(true)
      expect(bench_registry.resolve("Not A Need", a_scout)).to eq(:companion)
    end

    it "leaves a bare ask unanswered when only an instance was registered" do
      bench_registry.register(need[:answer, 3]) { :third_answer }

      expect(bench_registry.answers?(:answer)).to be(false)
      expect { bench_registry.resolve(:answer, a_scout) }
        .to raise_error(ArgumentError, /no factory for :answer/)
    end

    it "reads a String key as a plain name, without parsing it" do
      bench_registry.register("answer[3]") { :plain }

      expect(bench_registry.answers?(:"answer[3]")).to be(true)
      expect(bench_registry.answers?(need[:answer, 3])).to be(false)
    end

    it "refuses a registration without a block" do
      expect { bench_registry.register(:answer) }
        .to raise_error(ArgumentError, /register\(:answer\) takes a block/)
    end

    it "a registration made after a resolve answers later resolves for that scout" do
      scout = a_scout
      bench_registry.register(:answer) { :first }
      bench_registry.resolve(:answer, scout)
      bench_registry.resolve(need[:answer, 3], scout)

      bench_registry.register(:answer) { :second }

      expect([bench_registry.resolve(:answer, scout), bench_registry.resolve(need[:answer, 3], scout)])
        .to eq(%i[second second])
    end

    it "describes a missing String instance by its length only" do
      expect { bench_registry.resolve(need[:answer, "a@b.c"], a_scout) }
        .to raise_error(ArgumentError, /answer\[<a String of 5 characters>\]/)
    end
  end

  describe "#register_provision" do
    let(:need) { Journeys::Journey::Need }

    # A provision answering with what it was asked and handed.
    let(:echo) do
      Class.new do
        def answer(address, journey:) = [address, journey]
      end.new
    end

    it "answers each asked address through the provision, handed the scout's journey" do
      bench_registry.register_provision(:roll, echo)

      expect(bench_registry.resolve(need[:roll, 2], a_scout(journey: :scouts_journey)))
        .to eq([need[:roll, 2], :scouts_journey])
    end

    it "shadows a parent's factory for the name" do
      bench_registry.register(:roll) { :parent_roll }
      child = bench_registry.child
      child.register_provision(:roll, echo)

      expect(child.resolve(need[:roll, 1], a_scout)).to eq([need[:roll, 1], nil])
    end
  end

  describe "a minted ask" do
    let(:need) { Journeys::Journey::Need }

    it "is kept by no memo: a factory runs at each one" do
      bench_registry.register(:roll) { Object.new }
      scout = a_scout

      first = bench_registry.resolve(need.minted(:roll, 1), scout)

      expect(bench_registry.resolve(need.minted(:roll, 1), scout)).not_to be(first)
    end

    it "leaves nothing a later ask of the same written address could be served from" do
      provision = Journeys::Journey::TestBench::FreshProvision.new(proc { :rolled })
      bench_registry.register_provision(:roll, provision)
      scout = a_scout
      bench_registry.resolve(need.minted(:roll, 1), scout)

      expect { bench_registry.resolve(need[:roll, 1], scout) }
        .to raise_error(Journeys::Journey::TestBench::ProvisionRefused)
    end
  end
end
