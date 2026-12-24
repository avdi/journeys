# frozen_string_literal: true

require "spec_helper"

# rubocop:disable RSpec/DescribeClass, RSpec/MultipleDescribes
RSpec.describe "Journey#need" do
  subject(:journey) { klass.new }

  let(:klass) do
    Class.new do
      include Journeys::Journey
      def self.name = "NeedProbe"

      def resolve_candidates    = need(:candidates) { [:from_block] }
      def assign_selection      = need(:@selection) { :computed }
      def resolve_no_default    = need(:nothing_here)
      def resolve_via_raw       = need(:secret_helper)
      def read_selection        = @selection

      private

      def secret_helper! = :from_raw_method
    end
  end

  it "returns the block value when unprovided" do
    expect(journey.resolve_candidates).to eq([:from_block])
  end

  it "returns the provided value over the block" do
    outfit_with(provisioner: { candidates: [:provided] })
    expect(journey.resolve_candidates).to eq([:provided])
  end

  # A plain Hash is a condoned provisioner, and a Hash answers nil for every
  # key it was never given — so nil means unprovided here, exactly as it
  # already does on the excursion paths. The cost of the symmetry: a
  # provisioner cannot deliberately provide nil; a need whose value may be
  # nil expresses that in its own default block.
  it "falls through to the default when a provisioner answers nil" do
    outfit_with(provisioner: Class.new { def [](_) = nil }.new)
    expect(journey.resolve_candidates).to eq([:from_block])
  end

  it "falls through to the default for a key a Hash provisioner lacks" do
    outfit_with(provisioner: { something_else: :x })
    expect(journey.resolve_candidates).to eq([:from_block])
  end

  it "still raises UnmetNeed when a nil answer meets no default" do
    outfit_with(provisioner: { nothing_here: nil })
    expect { journey.resolve_no_default }
      .to raise_error(Journeys::Journey::UnmetNeed, /nothing_here/)
  end

  it "assigns the ivar for an @-prefixed name but keys on the bare name" do
    outfit_with(provisioner: { selection: :provided_selection })
    expect(journey.assign_selection).to eq(:provided_selection)
    expect(journey.read_selection).to eq(:provided_selection)
  end

  it "falls to the raw bang method when there is no block" do
    expect(journey.resolve_via_raw).to eq(:from_raw_method)
  end

  it "raises UnmetNeed with no provision, block, or raw method" do
    expect { journey.resolve_no_default }.to raise_error(Journeys::Journey::UnmetNeed, /nothing_here/)
  end

  it "runs the default block in the journey's own context" do
    probe = Class.new do
      include Journeys::Journey
      def self.name = "CtxProbe"
      def who = need(:who) { identity }
      private

      def identity = :me
    end.new
    expect(probe.who).to eq(:me)
  end

  describe "an instanced ask" do
    let(:need_address) { Journeys::Journey::Need }
    let(:stage_error) { Journeys::Journey::StageError }
    let(:unmet_need) { Journeys::Journey::UnmetNeed }

    def probe(&body)
      Class.new do
        include Journeys::Journey
        def self.name = "InstancedNeedProbe"
        class_eval(&body) if body
      end.new
    end

    it "resolves an instanced ask through the provisioner's for_need, handed the Need" do
      provisioner = Class.new {
        attr_reader :asked

        def for_need(need) = (@asked = need) && :for_need_answer
      }.new
      outfit_with(provisioner:)

      expect(probe.need(:answer, 3)).to eq(:for_need_answer)
      expect(provisioner.asked).to eq(need_address[:answer, 3])
    end

    it "asks a Hash provisioner by name, so its answer serves every instance" do
      outfit_with(provisioner: { answer: :every_answer })
      journey = probe

      expect([journey.need(:answer, 3), journey.need(:answer, 4)]).to eq(%i[every_answer every_answer])
    end

    it "asks a lambda provisioner by name" do
      asked = []
      outfit_with(provisioner: ->(key) { asked << key; :from_lambda })

      expect(probe.need(:answer, 3)).to eq(:from_lambda)
      expect(asked).to eq([:answer])
    end

    it "raises UnmetNeed naming x[3] from NullProvisioner for an unmet instanced ask" do
      expect { probe.need(:answer, 3) }.to raise_error(unmet_need, /unprovided need answer\[3\] for/)
    end

    it "falls to the inline default for an instanced ask nothing provided" do
      expect(probe.need(:answer, 3) { :inline_default }).to eq(:inline_default)
    end

    it "hands the instance to a default taking |id|" do
      expect(probe.need(:answer, 3) {|id| "answer #{id}" }).to eq("answer 3")
    end

    it "hands the instance to a default taking _1" do
      expect(probe.need(:answer, 3) { "answer #{_1}" }).to eq("answer 3")
    end

    it "hands the instance to a default taking |id = nil|, and nothing extra when asked bare" do
      journey = probe

      expect(journey.need(:answer, 3) {|id = :none| id }).to eq(3)
      expect(journey.need(:answer) {|id = :none| id }).to eq(:none)
    end

    it "hands the instance to a default taking |*ids|" do
      expect(probe.need(:answer, 3) {|*ids| ids }).to eq([3])
    end

    it "hands no argument to a default taking none" do
      expect(probe.need(:answer, 3) { :no_argument }).to eq(:no_argument)
    end

    it "raises StageError for a bare ask of a default that requires the instance" do
      expect { probe.need(:answer) {|id| id } }
        .to raise_error(stage_error, /its default takes an instance; ask need\(:answer, id\)/)
    end

    it "hands the instance to the raw name! method when it takes one" do
      journey = probe { private def answer!(id) = "raw #{id}" }

      expect(journey.need(:answer, 3)).to eq("raw 3")
    end

    it "hands no argument to a raw name! method taking none, asked by instance or bare" do
      journey = probe { private def answer! = :plain }

      expect([journey.need(:answer, 3), journey.need(:answer)]).to eq(%i[plain plain])
    end

    it "raises StageError, not ArgumentError, for a nil instance" do
      expect { probe.need(:answer, nil) }.to raise_error(stage_error, /an instance may not be nil/)
    end

    it "raises StageError for need(:x, 1, 2)" do
      expect { probe.need(:answer, 1, 2) }.to raise_error(stage_error, /coerce takes a name/)
    end

    it "raises StageError describing a whitespace String instance by its length only" do
      expect { probe.need(:answer, "two words") }
        .to raise_error(stage_error, /a String of 9 characters/) {|error|
          expect(error.message).not_to include("two words")
        }
    end

    it "raises StageError for an out-of-grammar name without echoing it" do
      asks = [
        -> { probe.need("Re: Q3 numbers") },
        -> { probe.need(:"a b", 3) },
        -> { probe.need("@x y") },
        -> { probe.need("@x y", 3) },
      ]
      asks.each do |ask|
        expect(&ask).to raise_error(stage_error) {|error|
          expect(error.message).to match(/a (String|Symbol) of \d+ characters/)
          expect(error.message).not_to match(/Q3|a b|x y/)
        }
      end
    end

    it "raises StageError for a name that is neither Symbol nor String" do
      expect { probe.need(42) }.to raise_error(stage_error, /\(got Integer\)/)
    end

    it "raises StageError for an @-prefixed name given an instance" do
      expect { probe.need(:@answer, 3) }.to raise_error(stage_error, /an instanced ask has no backing ivar/)
    end

    it "accepts the written form need(\"x[3]\")" do
      expect(probe.need("answer[3]") {|id| id }).to eq(3)
    end

    it "UnmetNeed prints x[3] for an Integer instance and never the text of a String instance" do
      expect { probe.need(:answer, 3) }.to raise_error(unmet_need, /answer\[3\]/)
      expect { probe.need(:answer, "a@b.c") }
        .to raise_error(unmet_need, /answer\[<a String of 5 characters>\]/) {|error|
          expect(error.message).not_to include("a@b.c")
        }
    end

    it "an unaddressable ask escapes the stage: the journey's error stays nil" do
      klass = Class.new do
        include Journeys::Journey
        def self.name = "UnaddressableProbe"
        stage def ask = need(:answer, nil)
      end
      journey = klass.new

      expect { journey.traverse! }.to raise_error(Journeys::Journey::UnaddressableNeed)
      expect(journey.journey_error).to be_nil
    end

    it "an unmet instanced ask escapes the stage: the journey's error stays nil" do
      klass = Class.new do
        include Journeys::Journey
        def self.name = "UnmetInstancedProbe"
        stage def ask = need(:answer, 3)
      end
      journey = klass.new

      expect { journey.traverse! }.to raise_error(unmet_need)
      expect(journey.journey_error).to be_nil
    end

    it "an instanced ask inside a default of the same name resolves, " \
       "and journey_answering_need reads the name throughout" do
      seen = []
      journey = probe
      answer = journey.need(:answer, 3) {
        seen << journey_answering_need
        inner = need(:answer, 4) { seen << journey_answering_need; :inner }
        seen << journey_answering_need
        [inner, :outer]
      }

      expect(answer).to eq(%i[inner outer])
      expect(seen).to eq(%i[answer answer answer])
    end

    it "UnmetNeed for a bare ask still prints :x" do
      expect { probe.need(:answer) }.to raise_error(unmet_need, /unprovided need :answer for/)
    end
  end
end
# rubocop:enable RSpec/DescribeClass

# rubocop:disable RSpec/DescribeClass
RSpec.describe "Journey#continue with a per-drive provisioner" do
  let(:klass) do
    Class.new do
      include Journeys::Journey
      def self.name = "DriveProbe"
      attr_reader :seen

      stage def only_stage = @seen = need(:token) { :default }
    end
  end

  it "resolves needs through a provisioner passed to continue" do
    journey = klass.new
    journey.continue                                        # runs :embark
    journey.continue(provisioner: { token: :from_drive })   # runs only_stage
    expect(journey.seen).to eq(:from_drive)
  end
end
# rubocop:enable RSpec/DescribeClass, RSpec/MultipleDescribes
