# frozen_string_literal: true

require "spec_helper"

# rubocop:disable RSpec/DescribeClass
RSpec.describe "Journey.need macro" do

  let(:klass) do
    Class.new do
      include Journeys::Journey
      def self.name = "MacroProbe"
      need(:repo)               { :real_repo }
      need(:clock, as: Time)    { :real_clock }
      need(:@secret)            { :hidden }
      def read_repo   = repo
      def read_secret = @secret
    end
  end

  it "registers needs in journey_needs keyed on the bare name" do
    expect(klass.journey_needs.keys).to include(:repo, :clock, :secret)
    expect(klass.journey_needs.fetch(:clock).as).to eq(Time)
    expect(klass.journey_needs.fetch(:repo).block).to be_a(Proc)
    expect(klass.journey_needs.fetch(:repo).ivar).to be(false)
    expect(klass.journey_needs.fetch(:secret).ivar).to be(true)
  end

  it "defines a private accessor resolving via need" do
    journey = klass.new
    expect(klass.private_instance_methods).to include(:repo)
    expect(journey.read_repo).to eq(:real_repo)
  end

  it "lets a provide override the macro default" do
    outfit_with(provisioner: { repo: :fake_repo })
    expect(klass.new.read_repo).to eq(:fake_repo)
  end

  it "defines no accessor for an @-prefixed key" do
    expect(klass.private_instance_methods).not_to include(:secret)
  end

  it "refuses to clobber a hand-written method with the generated accessor" do
    expect {
      Class.new do
        include Journeys::Journey
        def self.name = "ClobberProbe"
        def repo = :hand_written
        need(:repo) { :real_repo }
      end
    }.to raise_error(Journeys::Journey::StageError, /repo!/)
  end

  it "leaves a same-named method alone for an @-prefixed key, which generates no accessor" do
    klass = Class.new do
      include Journeys::Journey
      def self.name = "IvarClobberProbe"
      def secret = :hand_written
      need(:@secret) { :hidden }
    end

    expect(klass.new.secret).to eq(:hand_written)
  end

  it "accumulates needs across inheritance" do
    subclass = Class.new(klass) { need(:extra) { :more } }
    expect(subclass.journey_needs.keys).to include(:repo, :extra)
    expect(klass.journey_needs.keys).not_to include(:extra)
  end

  it "asks again on every read of the reader, holding no answer" do
    calls = []
    falsey_klass = Class.new do
      include Journeys::Journey
      def self.name = "FalseyMacroProbe"
      need(:falsey) { calls << :ran; nil }
      stage def only = nil
    end
    journey = falsey_klass.new
    expect(journey.__send__(:falsey)).to be_nil
    expect(journey.__send__(:falsey)).to be_nil
    expect(calls).to eq(%i[ran ran])
  end

  describe "instanced asks of a declared need" do
    let(:stage_error) { Journeys::Journey::StageError }

    def declaring(&body)
      Class.new do
        include Journeys::Journey
        def self.name = "InstancedMacroProbe"
        class_eval(&body)
      end
    end

    it "allows an instanced ask of a declared need" do
      klass = declaring {
        attr_reader :answers

        stage def ask_all = @answers = [1, 2].map { need(:answer, _1) }
        need(:answer) {|id| "answer #{id}" }
      }
      journey = klass.new
      journey.traverse!

      expect(journey.answers).to eq(["answer 1", "answer 2"])
    end

    it "refuses a bare ask of a need whose default takes an instance" do
      journey = declaring { need(:answer) {|id| id } }.new

      expect { journey.need(:answer) }.to raise_error(stage_error, /its default takes an instance/)
    end

    it "the generated reader stays bare" do
      journey = declaring { need(:answer) { :one_answer } }.new

      expect(journey.method(:answer).arity).to eq(0)
      expect(journey.__send__(:answer)).to eq(:one_answer)
    end

  end

  describe "a need declared fresh" do
    let(:stage_error) { Journeys::Journey::StageError }
    let(:declared_fresh) do
      /:roll is declared fresh, so every ask is a new question; ask need_fresh\(:roll\)\z/
    end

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

    before { outfit_with(minter:) }

    def declaring(&body)
      Class.new do
        include Journeys::Journey
        def self.name = "FreshMacroProbe"
        class_eval(&body)
      end
    end

    it "defines no reader for a fresh need" do
      journey = declaring { need(:roll, fresh: true) { 4 } }.new

      expect(journey.respond_to?(:roll, true)).to be(false)
    end

    it "embark asks no need, fresh or not" do
      outfit_with(provisioner: recording_provisioner)
      journey = declaring {
        need(:roll, fresh: true) { 4 }
        need(:count) { 1 }
      }.new
      journey.traverse!(through: :embark)

      expect(recording_provisioner.heard).to be_empty
      expect(minter.asked).to be_empty
    end

    it "need(:roll) on a fresh declaration raises StageError naming need_fresh(:roll)" do
      journey = declaring { need(:roll, fresh: true) { 4 } }.new

      expect { journey.need(:roll) }
        .to raise_error(stage_error, /need\(:roll\) on FreshMacroProbe: #{declared_fresh}/)
    end

    it "need(:roll, 3) on a fresh declaration raises the same StageError" do
      journey = declaring { need(:roll, fresh: true) { 4 } }.new

      expect { journey.need(:roll, 3) }.to raise_error(stage_error, declared_fresh)
    end

    it "need(:@roll) on a fresh declaration raises the StageError as written and assigns no ivar" do
      journey = declaring { need(:roll, fresh: true) { 4 } }.new

      expect { journey.need(:@roll) }
        .to raise_error(stage_error, /need\(:@roll\) on FreshMacroProbe: #{declared_fresh}/)
      expect(journey.instance_variable_defined?(:@roll)).to be(false)
    end

    it "need on a fresh declaration raises before resolving" do
      outfit_with(provisioner: recording_provisioner)
      journey = declaring { need(:roll, fresh: true) { 4 } }.new

      expect { journey.need(:roll) }.to raise_error(stage_error)
      expect(recording_provisioner.heard).to be_empty
    end

    it "a parent's reader of a need its subclass redeclares fresh raises naming need_fresh" do
      parent = declaring {
        need(:roll) { 4 }
        def read_roll = roll
      }
      child = Class.new(parent) {
        def self.name = "FreshSubclassProbe"
        need(:roll, fresh: true) { 5 }
      }

      expect { child.new.read_roll }
        .to raise_error(stage_error, /need\(:roll\) on FreshSubclassProbe: #{declared_fresh}/)
    end

    it "need_fresh(:roll) resolves through the declared default on every ask, minting each time" do
      runs = []
      journey = declaring { need(:roll, fresh: true) { (runs << :ran).size } }.new

      expect([journey.need_fresh(:roll), journey.need_fresh(:roll)]).to eq([1, 2])
      expect(minter.asked).to eq(%i[roll roll])
    end

    it "a fresh default taking |id| receives the minted instance" do
      journey = declaring { need(:roll, fresh: true) {|id| "rolled-#{id}" } }.new

      expect([journey.need_fresh(:roll), journey.need_fresh(:roll)]).to eq(%w[rolled-1 rolled-2])
    end

    it "a fresh declaration's default taking an instance is not refused at declaration" do
      expect { declaring { need(:roll, fresh: true) {|id| id } } }.not_to raise_error
    end

    it "an instanced ask of a fresh need is never refused as warmed" do
      outfit_with(provisioner: recording_provisioner)
      journey = declaring { need(:roll, fresh: true) { 4 } }.new

      expect(journey.need_fresh(:roll)).to eq(4)
      expect(recording_provisioner.heard).to eq([Journeys::Journey::Need[:roll, 1]])
    end

    it "a fresh need declared without a block falls to the raw roll! rung" do
      journey = declaring {
        need(:roll, fresh: true)
        define_method(:roll!) { :raw }
      }.new

      expect(journey.need_fresh(:roll)).to eq(:raw)
    end
  end

  describe "a need sharing another need's default (default_of:)" do
    let(:stage_error) { Journeys::Journey::StageError }
    let(:need_address) { Journeys::Journey::Need }

    let(:minter) do
      Class.new {
        def mint(name) = (@counts ||= Hash.new(0))[name] += 1
      }.new
    end

    let(:recording_provisioner) do
      Class.new {
        attr_reader :heard

        def initialize = @heard = []

        def for_need(need) = (@heard << need) && nil
      }.new
    end

    before { outfit_with(minter:) }

    def declaring(&body)
      Class.new do
        include Journeys::Journey
        def self.name = "SharingProbe"
        stage def only = nil
        class_eval(&body)
      end
    end

    def expect_refused_at_drive(klass, message)
      expect { klass.new.traverse! }.to raise_error(stage_error, "need #{message}")
    end

    it "runs the shared block as the sharer's own default, under its own address" do
      outfit_with(provisioner: recording_provisioner)
      journey = declaring {
        need(:now, fresh: true) { :source }
        need(:time_x, fresh: true, default_of: :now)
      }.new

      expect(journey.need_fresh(:time_x)).to eq(:source)
      expect(recording_provisioner.heard).to eq([need_address[:time_x, 1]])
    end

    it "is not answered by a provision for the need it shares" do
      outfit_with(provisioner: { now: 1 })
      journey = declaring {
        need(:now, fresh: true) { :source }
        need(:time_x, fresh: true, default_of: :now)
      }.new

      expect(journey.need_fresh(:time_x)).to eq(:source)
    end

    it "refuses at the first drive a shared need nothing declares" do
      klass = declaring { need(:time_x, default_of: :now) }

      expect_refused_at_drive(klass, ":time_x on SharingProbe: default_of:/same_as: :now names no need " \
                                     "SharingProbe declares; declare need(:now) { … }, " \
                                     "or include the module that does")
    end

    it "blames a name nothing declares on the link in the chain that names it" do
      klass = declaring {
        need(:a, default_of: :b)
        need(:b, default_of: :missing)
      }

      expect_refused_at_drive(klass, ":b on SharingProbe: default_of:/same_as: :missing names no need " \
                                     "SharingProbe declares; declare need(:missing) { … }, " \
                                     "or include the module that does")
    end

    it "blames a blockless need on the link in the chain that names it" do
      klass = declaring {
        need(:a, default_of: :b)
        need(:b, default_of: :c)
        need(:c)
      }

      expect_refused_at_drive(klass, ":b on SharingProbe: default_of:/same_as: :c has no default " \
                                     "block to share; give :c a block, or give :b its own")
    end

    it "refuses at the first drive a shared need with no block" do
      klass = declaring {
        need(:now)
        need(:time_x, default_of: :now)
      }

      expect_refused_at_drive(klass, ":time_x on SharingProbe: default_of:/same_as: :now has no default " \
                                     "block to share; give :now a block, or give :time_x its own")
    end

    it "refuses at the first drive a cycle, naming it" do
      klass = declaring {
        need(:a, default_of: :b)
        need(:b, default_of: :a)
      }

      expect_refused_at_drive(klass, ":a on SharingProbe: default_of:/same_as: forms a cycle: :a → :b → :a")
    end

    it "blames a cycle on the need it returns to, naming the sharer that reached it" do
      klass = declaring {
        need(:a, default_of: :b)
        need(:b, default_of: :c)
        need(:c, default_of: :b)
      }

      expect_refused_at_drive(klass, ":b on SharingProbe: default_of:/same_as: forms a cycle: " \
                                     ":b → :c → :b, reached from :a")
    end

    it "refuses at the first drive a need sharing its own default" do
      klass = declaring { need(:a, default_of: :a) }

      expect_refused_at_drive(klass, ":a on SharingProbe: default_of:/same_as: forms a cycle: :a → :a")
    end

    it "resolves a chain to the last block in it" do
      journey = declaring {
        need(:now) { :source }
        need(:b, default_of: :now)
        need(:a, same_as: :b)
      }.new
      journey.traverse!

      expect(journey.__send__(:a)).to eq(:source)
    end

    describe "a shared default taking an instance" do

      it "receives the minted instance on a fresh sharer" do
        journey = declaring {
          need(:now, fresh: true) {|id| "at #{id}" }
          need(:time_x, fresh: true, default_of: :now)
        }.new

        expect([journey.need_fresh(:time_x), journey.need_fresh(:time_x)]).to eq(["at 1", "at 2"])
      end

      it "receives the asked instance on a non-fresh sharer" do
        klass = declaring {
          attr_reader :answer

          stage def ask = @answer = need(:time_x, 7)
          need(:now, fresh: true) {|id| "at #{id}" }
          need(:time_x, default_of: :now)
        }
        journey = klass.new
        journey.traverse!

        expect(journey.answer).to eq("at 7")
      end
    end

    it "settles lazily, so the need it shares may be declared later, by an included module" do
      announcing_now = Module.new do
        extend ActiveSupport::Concern

        included { need(:now) { :source } }
      end
      journey = declaring {
        need(:time_x, default_of: :now)
        include announcing_now
      }.new
      journey.traverse!

      expect(journey.__send__(:time_x)).to eq(:source)
    end

    describe "keeps each declaration's own options" do
      it "fresh: is the sharer's own" do
        journey = declaring {
          need(:now, fresh: true) { :source }
          need(:time_x, default_of: :now)
        }.new
        journey.traverse!

        expect(journey.need(:time_x)).to eq(:source)
        expect(journey.class.journey_needs.fetch(:time_x).fresh).to be(false)
      end

      it "the name is the sharer's own, which is what a provisioner is asked" do
        outfit_with(provisioner: recording_provisioner)
        journey = declaring {
          need(:now) { :source }
          need(:time_x, default_of: :now)
        }.new

        expect(journey.need(:time_x)).to eq(:source)
        expect(recording_provisioner.heard).to eq([need_address[:time_x]])
      end

      it "as: is the sharer's own" do
        journey = declaring {
          need(:now, as: Time) { :source }
          need(:time_x, as: String, default_of: :now)
        }.new
        journey.traverse!

        expect(journey.class.journey_needs.fetch(:time_x).as).to eq(String)
      end

      it "the @ form is the sharer's own" do
        journey = declaring {
          need(:y) { :source }
          need(:@x, default_of: :y)
          def read_x = @x
          stage def ask = need(:@x)
        }.new
        journey.traverse!

        expect(journey.read_x).to eq(:source)
        expect(journey.respond_to?(:x, true)).to be(false)
        expect(journey.class.journey_needs.fetch(:x).ivar).to be(true)
        expect(journey.class.journey_needs.fetch(:y).ivar).to be(false)
      end
    end

    it "runs the shared block on the asking journey" do
      klass = declaring {
        attr_reader :identity

        def initialize(identity) = @identity = identity

        need(:now) { "read by #{identity}" }
        need(:time_x, default_of: :now)
      }
      journey = klass.new("asker")
      journey.traverse!

      expect(journey.__send__(:time_x)).to eq("read by asker")
    end

    it "still names the need it shares once settled" do
      klass = declaring {
        need(:now) { :source }
        need(:time_x, default_of: :now)
      }
      klass.new.traverse!

      expect(klass.journey_needs.fetch(:time_x).shares).to eq(:now)
    end

    it "settles a subclass against its own needs, after its parent settled" do
      parent = declaring {
        need(:@now) { :parent }
        need(:time_x, default_of: :now)
      }
      parent.new.traverse!
      child = Class.new(parent) { need(:@now) { :child } }
      journey = child.new
      journey.traverse!

      expect(journey.__send__(:time_x)).to eq(:child)
    end

    it "reads the need its class declares by then, after a drive read an earlier one" do
      klass = declaring {
        need(:@now) { :first }
        need(:time_x, default_of: :now)
      }
      klass.new.traverse!
      klass.need(:@now) { :redeclared }
      journey = klass.new
      journey.traverse!

      expect(journey.__send__(:time_x)).to eq(:redeclared)
    end

    it "settles a subclass against its own copy of the needs, not its parent's later ones" do
      parent = declaring {
        need(:@now) { :parent }
        need(:time_x, default_of: :now)
      }
      child = Class.new(parent).tap(&:journey_needs)
      parent.need(:@now) { :parent_later }
      journey = child.new
      journey.traverse!

      expect(journey.__send__(:time_x)).to eq(:parent)
    end
  end
end
# rubocop:enable RSpec/DescribeClass
