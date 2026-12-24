# frozen_string_literal: true

require "spec_helper"

# ADR-0038: a fresh need, where every ask is a new question. The outfit's
# minter names each ask before the provisioner hears it.
# rubocop:disable RSpec/DescribeClass
RSpec.describe "Journey#need_fresh" do
  let(:need_address) { Journeys::Journey::Need }
  let(:stage_error) { Journeys::Journey::StageError }

  let(:minter) do
    Class.new {
      attr_reader :asked

      def initialize = @asked = []

      def mint(name) = (@asked << name).size
    }.new
  end

  let(:recording_provisioner) do
    Class.new {
      attr_reader :heard

      def initialize = @heard = []

      def for_need(need) = (@heard << need) && nil
    }.new
  end

  def probe(&body)
    Class.new do
      include Journeys::Journey
      def self.name = "FreshNeedProbe"
      class_eval(&body) if body
    end.new
  end

  def minting_constantly(instance)
    Class.new {
      def self.name = "ConstantMinter"

      define_method(:mint) {|_name| instance }
    }.new
  end

  describe "under the null kit" do
    let(:two_asks) do
      Class.new do
        include Journeys::Journey
        def self.name = "TwoFreshAsksProbe"

        stage def ask_twice = 2.times { need_fresh(:roll) { :rolled } }
      end
    end

    it "two asks reach a recording provisioner's for_need as two different Needs, " \
       "whose instances are Strings" do
      null_kit = Journeys::Journey::Outfit.null
      two_asks.new.traverse(outfit: null_kit.with(provisioner: recording_provisioner))

      first, second = recording_provisioner.heard
      expect([first.name, second.name]).to eq(%i[roll roll])
      expect([first.instance, second.instance]).to all(be_a(String))
      expect(first).not_to eq(second)
    end

    it "an unmet fresh ask raises UnmetNeed naming :roll and holding no minted text" do
      unmet = Class.new do
        include Journeys::Journey
        def self.name = "UnmetFreshProbe"

        stage def ask = need_fresh(:roll)
      end

      expect { unmet.new.traverse!(outfit: Journeys::Journey::Outfit.null) }
        .to raise_error(Journeys::Journey::UnmetNeed,
                        /unprovided need roll\[<a String of 36 characters>\] for UnmetFreshProbe/)
    end
  end

  describe "minting" do
    before { outfit_with(minter:) }

    it "mints from the outfit's minter, asking it by name, before the provisioner hears the ask" do
      minted_by_then = []
      asked = minter.asked
      provisioner = Class.new {
        define_method(:for_need) {|need| (minted_by_then << [need, asked.dup]) && nil }
      }.new
      outfit_with(provisioner:)

      probe.need_fresh(:roll) { :rolled }

      expect(minted_by_then).to eq([[need_address[:roll, 1], [:roll]]])
    end

    it "hands the provisioner a minted address, and an instanced need(:x, 3) an unminted one" do
      outfit_with(provisioner: recording_provisioner)
      journey = probe

      journey.need_fresh(:roll) { :rolled }
      journey.need(:roll, 3) { :rolled }

      expect(recording_provisioner.heard.map(&:minted?)).to eq([true, false])
    end

    it "a Hash provisioner answers every fresh ask by name" do
      outfit_with(provisioner: { roll: :every_roll })
      journey = probe

      expect([journey.need_fresh(:roll), journey.need_fresh(:roll)]).to eq(%i[every_roll every_roll])
      expect(minter.asked).to eq(%i[roll roll])
    end

    it "an inline need_fresh(:roll) { } on an undeclared name resolves through its block" do
      expect(probe.need_fresh(:roll) {|id| "rolled #{id}" }).to eq("rolled 1")
    end

    it "a fresh sharer receives the minted instance when the default it shares takes one" do
      journey = probe {
        need(:dice_roll, fresh: true) {|id| "rolled #{id}" }
        need(:roll, fresh: true, default_of: :dice_roll)
      }

      expect([journey.need_fresh(:roll), journey.need_fresh(:roll)]).to eq(["rolled 1", "rolled 2"])
    end

    it "an undeclared need_fresh(:roll) with no block falls to the raw roll! rung" do
      journey = probe { private def roll!(id) = "raw #{id}" }

      expect([journey.need_fresh(:roll), journey.need_fresh(:roll)]).to eq(["raw 1", "raw 2"])
    end

    it "a snagged stage, traversed again, asks a new instance on its retry" do
      outfit_with(provisioner: recording_provisioner)
      klass = Class.new do
        include Journeys::Journey
        def self.name = "RetriedFreshProbe"

        stage def ask
          need_fresh(:roll) { :rolled }
          retrying = @tried
          @tried = true
          error!(:try_again) unless retrying
        end
      end
      journey = klass.new

      journey.traverse
      expect(journey).to be_snagged
      expect(journey.cursor).to eq(:ask)

      journey.traverse
      expect(journey).to be_succeeded
      expect(recording_provisioner.heard).to eq([need_address[:roll, 1], need_address[:roll, 2]])
    end

    it "a fresh ask inside another need's default resolves, " \
       "and journey_answering_need reads the inner name during it and the outer name after" do
      seen = []
      journey = probe
      answer = journey.need(:outer) {
        seen << journey_answering_need
        inner = need_fresh(:roll) { seen << journey_answering_need; :inner }
        seen << journey_answering_need
        [inner, :outer]
      }

      expect(answer).to eq(%i[inner outer])
      expect(seen).to eq(%i[outer roll outer])
    end

    it "a companion's default asking need_fresh is refused as any need is" do
      journey = probe {
        companion(:courier) { need_fresh(:roll) { 1 } }

        def read_courier = courier
      }

      expect { journey.read_courier }
        .to raise_error(stage_error, /companion :courier's default asked need :roll/)
    end

    it "fires need_resolved carrying need: :roll and address: the minted Need" do
      seen = []
      journey = probe
      journey.journey_listeners << ->(event, _journey, **payload) { seen << [event, payload] }

      journey.need_fresh(:roll) { :rolled }

      resolved = seen.find {|event,| event == :need_resolved }
      expect(resolved.last).to include(need: :roll, address: need_address[:roll, 1])
    end

    it "an undeclared need_fresh under charter :needs raises UndeclaredNeed" do
      journey = probe {
        need(:declared) { :present }
        charter :needs
      }

      expect { journey.need_fresh(:roll) { :rolled } }
        .to raise_error(Journeys::Journey::UndeclaredNeed, /roll/)
    end

    it "an @-form inline need of another name still assigns its ivar" do
      journey = probe { attr_reader :selection }
      journey.need(:@selection) { :computed }

      expect(journey.selection).to eq(:computed)
    end
  end

  describe "a minted instance the address grammar refuses" do
    [nil, 0, "123", "a b", 1.5, Journeys::Journey::Need[:other]].each do |instance|
      it "raises UnaddressableNeed naming the minter's class, withholding any String, " \
         "when the minter mints #{instance.inspect}" do
        outfit_with(minter: minting_constantly(instance))
        refusal = /the outfit's minter \(ConstantMinter\) minted no legal instance for need_fresh\(:roll\)/

        expect { probe.need_fresh(:roll) { :rolled } }
          .to raise_error(Journeys::Journey::UnaddressableNeed, refusal) {|error|
            expect(error.message).not_to include(instance) if instance.is_a?(String)
          }
      end
    end

    it "lets a minter's own ArgumentError propagate unwrapped: no StageError carries its text" do
      raising = Class.new { def mint(_name) = raise(ArgumentError, "a@b.c") }.new
      outfit_with(minter: raising)
      klass = Class.new do
        include Journeys::Journey
        def self.name = "RaisingMinterProbe"

        stage def ask = need_fresh(:roll) { :rolled }
      end
      journey = klass.new

      expect { journey.traverse! }.to raise_error(ArgumentError, "a@b.c") {|error|
        expect(error).not_to be_a(stage_error)
      }
      expect(journey.journey_error).to be_a(ArgumentError)
    end
  end

  describe "refusals" do
    before { outfit_with(minter:) }

    it "refuses a minter that does not answer mint, and a nil minter, with StageError" do
      [Object.new, nil].each do |unfit|
        outfit_with(minter: unfit)

        refusal = /need_fresh\(:roll\) on FreshNeedProbe: the outfit's minter \(#{unfit.class}\) does not/

        expect { probe.need_fresh(:roll) { :rolled } }.to raise_error(stage_error, refusal)
      end
    end

    it "refuses need_fresh(:roll, 3) with StageError: a fresh ask's instance is minted" do
      expect { probe.need_fresh(:roll, 3) }
        .to raise_error(stage_error, /need_fresh\(:roll, …\) on FreshNeedProbe: .* is minted; pass none/)
    end

    it "need_fresh(\"a@b c\", 3) fails on the name, and its message lacks the text" do
      expect { probe.need_fresh("a@b c", 3) }
        .to raise_error(Journeys::Journey::UnaddressableNeed) {|error|
          expect(error.message).not_to include("a@b c")
        }
    end

    it "refuses need_fresh(:@roll) with StageError" do
      expect { probe.need_fresh(:@roll) { :rolled } }
        .to raise_error(stage_error, /need_fresh\(:@roll\) on FreshNeedProbe: .*keeps no ivar/)
    end

    it "need_fresh(:count) on a non-fresh need raises StageError naming need(:count) and fresh: true" do
      journey = probe { need(:count) { 1 } }
      remedy = "ask need(:count), or declare need(:count, fresh: true)"

      expect { journey.need_fresh(:count) }
        .to raise_error(stage_error, /:count is not declared fresh; #{Regexp.escape(remedy)}\z/)
    end

    it "a refused ask asks the minter nothing" do
      journey = probe { need(:count) { 1 } }
      refused = [-> { journey.need_fresh(:roll, 3) }, -> { journey.need_fresh(:@roll) },
                 -> { journey.need_fresh(:count) }, -> { journey.need_fresh("a@b c") },]

      refused.each {|ask| expect(&ask).to raise_error(stage_error) }
      expect(minter.asked).to be_empty
    end

    it "an undeclared need_fresh under charter :needs asks the minter nothing" do
      journey = probe {
        need(:declared) { :present }
        charter :needs
      }

      expect { journey.need_fresh(:roll) { :rolled } }.to raise_error(Journeys::Journey::UndeclaredNeed)
      expect(minter.asked).to be_empty
    end

    it "a fresh ask inside a companion's default asks the minter nothing" do
      journey = probe {
        companion(:courier) { need_fresh(:roll) { 1 } }

        def read_courier = courier
      }

      expect { journey.read_courier }.to raise_error(stage_error, /default asked need :roll/)
      expect(minter.asked).to be_empty
    end

    it "the StageErrors escape the stage: the journey's error stays nil" do
      klass = Class.new do
        include Journeys::Journey
        def self.name = "SuppliedInstanceProbe"

        stage def ask = need_fresh(:roll, 3)
      end
      journey = klass.new

      expect { journey.traverse! }.to raise_error(stage_error)
      expect(journey.journey_error).to be_nil
    end
  end
end
# rubocop:enable RSpec/DescribeClass
