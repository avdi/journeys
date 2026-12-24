# frozen_string_literal: true

require "spec_helper"

# §F.3: a bench's own layer of last resort — standing answers read through
# both the provisioner protocol (`[]`) and the registry protocol
# (`answers?`/`resolve`).
RSpec.describe Journeys::Journey::TestBench::Provisions do
  subject(:provisions) { described_class.new(journey: -> { :the_journey }) }

  # A scout as `resolve` reads one: the journey it drives, if any yet.
  let(:scout_shape) { Data.define(:journey) }

  def a_scout(journey: nil) = scout_shape.new(journey)

  describe "#provide / #[]" do
    it "answers a standing value provided by pair" do
      provisions.provide(repo: :fake_repo)
      expect(provisions[:repo]).to eq(:fake_repo)
    end

    it "answers a block provision, passing it the bench's journey" do
      provisions.provide(:repo) {|journey| [journey, :computed] }
      expect(provisions[:repo]).to eq(%i[the_journey computed])
    end

    it "raises UnmetNeed for a name nothing provided" do
      expect { provisions[:nothing] }.to raise_error(Journeys::Journey::UnmetNeed, /nothing/)
    end

    it "answers a standing value verbatim even when the value itself responds to #call" do
      maker = Object.new.method(:object_id)
      provisions.provide(candidate_selection_maker: maker)
      expect(provisions[:candidate_selection_maker]).to be(maker)
    end
  end

  describe "by address" do
    let(:need) { Journeys::Journey::Need }

    it "provide(:x, 3) { } answers x[3] and not x[4]" do
      provisions.provide(:repo, 3) { :third_repo }

      expect(provisions.for_need(need[:repo, 3])).to eq(:third_repo)
      expect { provisions.for_need(need[:repo, 4]) }.to raise_error(Journeys::Journey::UnmetNeed)
    end

    it "provide(:x) { } answers every instance" do
      provisions.provide(:repo) { :every_repo }

      expect([provisions.for_need(need[:repo, 3]), provisions[:repo]]).to eq(%i[every_repo every_repo])
    end

    it "refuses address arguments without a block" do
      expect { provisions.provide(:repo, 3) }
        .to raise_error(ArgumentError, /provide\(repo\[3\]\) takes a block: provide\(:repo, id\) \{ … \}/)
    end

    it "refuses a block taking a second positional parameter" do
      expect { provisions.provide(:repo) {|_journey, _id = nil| :two } }
        .to raise_error(ArgumentError, /a provide block receives the journey/)
    end

    it "memoizes per asked address: x and x[3] served by one name entry get separate values" do
      provisions.provide(:repo) { Object.new }

      bare = provisions.resolve(:repo, a_scout)
      third = provisions.resolve(need[:repo, 3], a_scout)

      expect(third).not_to be(bare)
      expect(provisions.resolve(need[:repo, 3], a_scout)).to be(third)
      expect(provisions.resolve(need[:repo], a_scout)).to be(bare)
    end

    it "an instanced entry never shares the bare memo" do
      provisions.provide(:repo) { :every_repo }
      provisions.provide(:repo, 3) { :third_repo }

      expect(provisions.resolve(need[:repo, 3], a_scout)).to eq(:third_repo)
      expect(provisions.resolve(:repo, a_scout)).to eq(:every_repo)
    end

    it "names both provide spellings in UnmetNeed for an unmet instance" do
      spellings = /no test provision for repo\[3\]; provide\(:repo, id\) \{ ... \} or provide\(:repo\) \{/
      expect { provisions.for_need(need[:repo, 3]) }
        .to raise_error(Journeys::Journey::UnmetNeed, spellings)
    end

    it "describes an unmet String instance by its length only" do
      expect { provisions.for_need(need[:repo, "a@b.c"]) }
        .to raise_error(Journeys::Journey::UnmetNeed, /for repo\[<a String of 5 characters>\]/)
    end

    it "checks the grammar in both forms" do
      expect { provisions.provide("Odd Name") { :x } }.to raise_error(ArgumentError, /lowercase snake_case/)
      expect { provisions.provide("Odd Name": :x) }.to raise_error(ArgumentError, /lowercase snake_case/)
    end

    it "leaves a bare ask unmet when only an instance was provided" do
      provisions.provide(:repo, 3) { :third_repo }

      expect { provisions[:repo] }.to raise_error(Journeys::Journey::UnmetNeed)
      expect(provisions.answers?(:repo)).to be(false)
    end

    it "reads a String key as a plain name, without parsing it" do
      provisions.provide("repo[3]") { :third_repo }

      expect(provisions.for_need(need[:repo, 3])).to eq(:third_repo)
      expect { provisions["repo[3]"] }.to raise_error(Journeys::Journey::UnmetNeed)
    end

    it "a provision made after a read answers later reads, by name and by address" do
      provisions.provide(:repo) { :first }
      provisions.resolve(:repo, a_scout)
      provisions.resolve(need[:repo, 3], a_scout)

      provisions.provide(:repo) { :second }
      expect([provisions.resolve(:repo, a_scout), provisions.resolve(need[:repo, 3], a_scout)])
        .to eq(%i[second second])

      provisions.provide(:repo, 3) { :third }
      expect(provisions.resolve(need[:repo, 3], a_scout)).to eq(:third)
    end

    it "still raises UnmetNeed, not ArgumentError, for an out-of-grammar Symbol" do
      expect { provisions[:"Not A Need"] }.to raise_error(Journeys::Journey::UnmetNeed)
    end
  end

  describe "#answers?" do
    it "is false before anything is provided, true once it is" do
      expect(provisions.answers?(:repo)).to be(false)

      provisions.provide(repo: :fake_repo)
      expect(provisions.answers?(:repo)).to be(true)
    end
  end

  describe "#resolve" do
    it "resolves through the registry protocol like #[]" do
      provisions.provide(repo: :fake_repo)
      expect(provisions.resolve(:repo, a_scout)).to eq(:fake_repo)
    end

    it "memoizes a block that takes no journey once, across every scout" do
      calls = 0
      provisions.provide(:repo) do
        calls += 1
        Object.new
      end

      first = provisions.resolve(:repo, a_scout)
      second = provisions.resolve(:repo, a_scout)

      expect(second).to be(first)
      expect(calls).to eq(1)
    end

    it "memoizes a pairs value once, across every scout" do
      provisions.provide(repo: [:shared])
      first = provisions.resolve(:repo, a_scout)

      expect(provisions.resolve(:repo, a_scout)).to be(first)
    end

    it "hands a journey-taking block the asking scout's journey" do
      provisions.provide(:repo) {|journey| [journey, :computed] }

      expect(provisions.resolve(:repo, a_scout(journey: :scouts_journey))).to eq(%i[scouts_journey computed])
    end

    it "hands a journey-taking block the bench's journey while the scout has none" do
      provisions.provide(:repo) {|journey| [journey, :computed] }

      expect(provisions.resolve(:repo, a_scout)).to eq(%i[the_journey computed])
    end

    it "memoizes a journey-taking block per asking scout and journey" do
      provisions.provide(:repo) {|journey| [journey, Object.new] }
      first_scout = a_scout(journey: :first_journey)
      second_scout = a_scout(journey: :second_journey)

      first = provisions.resolve(:repo, first_scout)
      second = provisions.resolve(:repo, second_scout)

      expect(second).not_to be(first)
      expect([first.first, second.first]).to eq(%i[first_journey second_journey])
      expect(provisions.resolve(:repo, first_scout)).to be(first)
    end

    it "memoizes journey-taking blocks separately by asked address" do
      calls = 0
      need = Journeys::Journey::Need
      provisions.provide(:repo) do |journey|
        calls += 1
        [journey, calls]
      end
      scout = a_scout(journey: :scouts_journey)

      bare = provisions.resolve(:repo, scout)
      third = provisions.resolve(need[:repo, 3], scout)

      expect(third).not_to be(bare)
      expect(provisions.resolve(:repo, scout)).to be(bare)
      expect(provisions.resolve(need[:repo, 3], scout)).to be(third)
      expect(calls).to eq(2)
    end

    it "recomputes a journey-taking block when a scout starts after its first ask" do
      provisions.provide(:repo) {|journey| [journey, Object.new] }
      scout = Struct.new(:journey).new

      before_start = provisions.resolve(:repo, scout)
      scout.journey = :started_journey
      after_start = provisions.resolve(:repo, scout)

      expect(before_start.first).to eq(:the_journey)
      expect(after_start.first).to eq(:started_journey)
      expect(after_start).not_to be(before_start)
      expect(provisions.resolve(:repo, scout)).to be(after_start)
    end

    it "recomputes a journey-taking block when a scout reloads onto another journey" do
      provisions.provide(:repo) {|journey| [journey, Object.new] }
      scout = Struct.new(:journey).new(:before_reload)

      before_reload = provisions.resolve(:repo, scout)
      scout.journey = :after_reload
      after_reload = provisions.resolve(:repo, scout)

      expect(after_reload.first).to eq(:after_reload)
      expect(after_reload).not_to be(before_reload)
      expect(provisions.resolve(:repo, scout)).to be(after_reload)
    end

    it "distinguishes journey identities when object ids collide" do
      first_journey = Object.new
      second_journey = Object.new
      allow(first_journey).to receive(:object_id).and_return(1)
      allow(second_journey).to receive(:object_id).and_return(1)
      provisions.provide(:repo) {|journey| [journey, Object.new] }
      scout = Struct.new(:journey).new(first_journey)

      first = provisions.resolve(:repo, scout)
      scout.journey = second_journey
      second = provisions.resolve(:repo, scout)

      expect(second.first).to be(second_journey)
      expect(second).not_to be(first)
    end

    it "drops a journey-taking memo when its provision is replaced" do
      scout = a_scout(journey: :scouts_journey)
      provisions.provide(:repo) {|journey| [journey, :first] }
      first = provisions.resolve(:repo, scout)

      provisions.provide(:repo) {|journey| [journey, :second] }
      second = provisions.resolve(:repo, scout)

      expect(first).to eq(%i[scouts_journey first])
      expect(second).to eq(%i[scouts_journey second])
    end

    it "raises ArgumentError for a name nothing provided, matching Registry's own protocol" do
      expect { provisions.resolve(:nothing, a_scout) }.to raise_error(ArgumentError, /nothing/)
    end
  end

  describe "#provide_fresh" do
    let(:need) { Journeys::Journey::Need }
    let(:refused) { Journeys::Journey::TestBench::ProvisionRefused }

    def a_fresh_provision = Journeys::Journey::TestBench::FreshProvision.new(proc { Object.new })

    def asked(nth) = need.minted(:roll, nth)

    it "answers [] anew at every ask" do
      provisions.provide_fresh(need[:roll], a_fresh_provision)
      first = provisions.for_need(asked(1))

      expect(provisions.for_need(asked(1))).not_to be(first)
    end

    it "keeps no answer for resolve, for one scout or across scouts" do
      provisions.provide_fresh(need[:roll], a_fresh_provision)
      scout = a_scout(journey: :scouts_journey)
      first = provisions.resolve(asked(1), scout)

      expect(provisions.resolve(asked(1), scout)).not_to be(first)
      expect(provisions.resolve(asked(1), a_scout)).not_to be(first)
    end

    it "refuses an ask of an address a fresh ask used, rather than serving it from a memo" do
      provisions.provide_fresh(need[:roll], a_fresh_provision)
      provisions.resolve(asked(1), a_scout)

      expect { provisions.resolve(need[:roll, 1], a_scout) }.to raise_error(refused)
      expect { provisions[:roll] }.to raise_error(refused)
    end

    it "is beaten by a provision for one address" do
      provisions.provide(:roll, 2) { :pinned }
      provisions.provide_fresh(need[:roll], a_fresh_provision)

      expect(provisions.resolve(asked(2), a_scout)).to eq(:pinned)
    end

    it "replaces what the name answered, memoized or not" do
      provisions.provide(:roll) { :kept }
      provisions.resolve(need[:roll, 1], a_scout)
      fresh = Journeys::Journey::TestBench::FreshProvision.new(proc { :fresh })
      provisions.provide_fresh(need[:roll], fresh)

      expect(provisions.resolve(asked(1), a_scout)).to eq(:fresh)
    end
  end

  describe "a minted ask of a provide" do
    let(:need) { Journeys::Journey::Need }

    it "re-runs a block that takes no journey at each ask" do
      calls = 0
      provisions.provide(:repo) { calls += 1 }

      2.times { provisions.resolve(need.minted(:repo, 1), a_scout) }

      expect(calls).to eq(2)
    end

    it "re-runs a journey-taking block at each ask from one scout" do
      calls = 0
      provisions.provide(:journal) {|journey| [journey, calls += 1] }
      scout = a_scout(journey: :scouts_journey)

      answers = Array.new(2) { provisions.resolve(need.minted(:journal, 1), scout) }

      expect(answers).to eq([[:scouts_journey, 1], [:scouts_journey, 2]])
    end

    it "hands a journey-taking block the bench's journey while the scout has none" do
      provisions.provide(:journal) {|journey| [journey, :computed] }

      expect(provisions.resolve(need.minted(:journal, 1), a_scout)).to eq(%i[the_journey computed])
    end
  end
end
