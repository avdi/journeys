# frozen_string_literal: true

require "spec_helper"

# What a journey class declared, and the rules about declaring (ADR-0025): the
# registries plus the two rules the class side used to re-derive for each of
# them — declarations are inherited by copy, and an option nobody reads raises.
RSpec.describe Journeys::Declarations do
  let(:base) do
    Class.new do
      include Journeys::Journey
      def self.name = "DeclarationsProbe"

      stage def only = nil

      need(:repo) { :the_repo }

      enact def deliver! = :sent
    end
  end

  describe "inherited by copy" do
    it "starts a subclass from its parent's declarations" do
      subclass = Class.new(base)
      expect(subclass.journey_declarations.needs.keys).to eq([:repo])
      expect(subclass.journey_declarations.enactments.keys).to eq([:deliver])
      expect(subclass.journey_declarations.stages).to eq([:only])
    end

    it "walks the parent's stages before the subclass's own" do
      subclass = Class.new(base) do
        def self.name = "SubclassProbe"
        stage def after = nil
      end
      expect(subclass.journey_declarations.stages).to eq(%i[only after])
    end

    it "keeps a subclass's own declarations out of the parent" do
      Class.new(base) do
        def self.name = "SubclassProbe"
        enact def extra! = :done
      end
      expect(base.journey_enactments.keys).to eq([:deliver])
    end

    it "keeps a subclass's re-declared enactment out of the parent's" do
      subclass = Class.new(base) do
        def self.name = "MergingSubclassProbe"
        enact :deliver, guaranteed: true
      end
      expect(subclass.journey_enactments.fetch(:deliver).guaranteed).to be(true)
      expect(base.journey_enactments.fetch(:deliver).guaranteed).to be_nil
    end

    it "carries the charter switches down" do
      base.charter :enactments
      expect(Class.new(base).journey_enactments_chartered?).to be(true)
    end

    it "carries the snapshot schema version down, and lets a subclass bump past it" do
      base.snapshot_version 2
      subclass = Class.new(base)
      expect(subclass.snapshot_version).to eq(2)
      subclass.snapshot_version 3
      expect(base.snapshot_version).to eq(2)
    end

    it "does not carry paperwork in flight: a docket is transient, not inherited" do
      base.docket guaranteed: true
      subclass = Class.new(base) do
        def self.name = "DocketlessSubclassProbe"
        enact def extra! = :done
      end
      expect(subclass.journey_enactments.fetch(:extra).guaranteed).to be_nil
    ensure
      base.journey_declarations.consume_docket
    end
  end

  describe "companions" do
    def declaring(&body)
      Class.new do
        include Journeys::Journey
        def self.name = "CompanionDeclarationsProbe"

        class_eval(&body)
      end
    end

    it "refuses an option a companion does not read" do
      expect { declaring { companion(:courier, unique_by: :id) { :c } } }
        .to raise_error(ArgumentError, /companion :courier: unknown option\(s\) \[:unique_by\]/)
    end

    it "refuses an @-prefixed companion, which has no ivar form" do
      expect { declaring { companion(:@courier) { :c } } }
        .to raise_error(ArgumentError, /companion :@courier: a companion is read through its reader/)
    end

    it "refuses a companion named for a need" do
      expect {
        declaring do
          need(:courier) { :c }
          companion(:courier) { :c }
        end
      }.to raise_error(Journeys::StageError,
                       /companion :courier on CompanionDeclarationsProbe: :courier is already a need/)
    end

    it "refuses a companion named for an @-form need, which defines no reader" do
      expect {
        declaring do
          need(:@courier) { :c }
          companion(:courier) { :c }
        end
      }.to raise_error(Journeys::StageError, /:courier is already a need/)
    end

    it "refuses a need named for a companion" do
      expect {
        declaring do
          companion(:courier) { :c }
          need(:@courier) { :c }
        end
      }.to raise_error(Journeys::StageError,
                       /need :courier on CompanionDeclarationsProbe: :courier is already a companion/)
    end

    it "starts a subclass from its parent's companions" do
      base.companion(:courier) { :c }

      expect(Class.new(base).journey_companions.keys).to eq([:courier])
    end

    it "keeps a subclass's own companions out of the parent" do
      base.companion(:courier) { :c }
      Class.new(base) { companion(:vehicle) { :v } }

      expect(base.journey_companions.keys).to eq([:courier])
    end
  end

  describe "need declarations" do
    def declaring(&body)
      Class.new do
        include Journeys::Journey
        def self.name = "NeedDeclarationsProbe"

        stage def only = nil

        class_eval(&body)
      end
    end

    it "holds what the macro was given, with defaults for what it was not" do
      declaration = declaring { need(:clock, as: Time) { :now } }.journey_needs.fetch(:clock)

      expect(declaration).to have_attributes(name: :clock, as: Time, ivar: false, fresh: false)
      expect(declaration.block).to be_a(Proc)
    end

    it "records an @-form need under its bare name" do
      expect(declaring { need(:@secret) { :s } }.journey_needs.fetch(:secret))
        .to have_attributes(name: :secret, ivar: true)
    end

    it "refuses at:, which a need no longer takes" do
      expect { declaring { need(:clock, at: :only) { :now } } }
        .to raise_error(ArgumentError, /need :clock: unknown option\(s\) \[:at\]/)
    end

    it "records fresh: true" do
      expect(declaring { need(:roll, fresh: true) { 4 } }.journey_needs.fetch(:roll).fresh).to be(true)
    end

    it "refuses fresh: given anything but true or false" do
      [nil, 1, "yes", :yes].each do |given|
        expect { declaring { need(:roll, fresh: given) { 4 } } }
          .to raise_error(ArgumentError,
                          /need :roll: fresh: takes true or false \(got #{Regexp.escape(given.inspect)}\)/)
      end
    end

    it "refuses fresh: on an @-form need, naming need_fresh" do
      expect { declaring { need(:@roll, fresh: true) { 4 } } }
        .to raise_error(ArgumentError,
                        /need :@roll: a fresh need is asked through need_fresh and keeps no ivar/)
    end

    it "accepts fresh: with a block and with as:" do
      needs = declaring {
        need(:roll, fresh: true) { 4 }
        need(:token, fresh: true, as: String)
      }.journey_needs

      expect(needs.fetch(:roll)).to have_attributes(fresh: true)
      expect(needs.fetch(:token)).to have_attributes(fresh: true, as: String)
    end

    it "accepts fresh: queued by a docket" do
      klass = declaring {
        docket fresh: true
        need(:roll) { 4 }
      }

      expect(klass.journey_needs.fetch(:roll).fresh).to be(true)
    end

    it "reader? is false for the @ form and for a fresh need, true otherwise" do
      declaration = Journeys::NeedDeclaration

      expect(declaration.new(name: :roll)).to be_reader
      expect(declaration.new(name: :roll, ivar: true)).not_to be_reader
      expect(declaration.new(name: :roll, fresh: true)).not_to be_reader
    end

    it "answers the need's address, bare or for one instance" do
      declaration = base.journey_needs.fetch(:repo)

      expect(declaration.address).to eq(Journeys::Need[:repo])
      expect(declaration.address(3)).to eq(Journeys::Need[:repo, 3])
    end

    it "fills the members not given positionally from their defaults" do
      expect(Journeys::NeedDeclaration.new(:clock))
        .to eq(Journeys::NeedDeclaration.new(name: :clock, ivar: false, fresh: false))
    end

    it "refuses a need name outside the grammar at declaration with ArgumentError" do
      expect { declaring { need(:NotSnake) { :x } } }
        .to raise_error(ArgumentError, /Need: a name is lowercase snake_case/)
    end

    it "stores a String name as a Symbol" do
      expect(Journeys::NeedDeclaration.new(name: "clock").name).to eq(:clock)
    end

    it "keeps a subclass's re-declared need out of the parent's" do
      base.need(:@token) { :t }
      subclass = Class.new(base) { need(:@token, as: String) { :t } }

      expect(subclass.journey_needs.fetch(:token).as).to eq(String)
      expect(base.journey_needs.fetch(:token).as).to be_nil
    end

    it "is a frozen value" do
      declaration = base.journey_needs.fetch(:repo)

      expect(declaration).to be_a(Journeys::NeedDeclaration)
      expect(declaration).to be_frozen
    end

    describe "sharing a default" do
      it "records default_of: as the need it shares, holding no block of its own" do
        declaration = declaring {
          need(:now) { :t }
          need(:time_x, default_of: :now)
        }.journey_needs.fetch(:time_x)

        expect(declaration).to have_attributes(shares: :now, block: nil)
      end

      it "records same_as: as default_of:" do
        expect(declaring { need(:time_x, same_as: :now) }.journey_needs.fetch(:time_x).shares).to eq(:now)
      end

      it "records a String name as a Symbol" do
        expect(declaring { need(:time_x, default_of: "now") }.journey_needs.fetch(:time_x).shares).to eq(:now)
      end

      it "refuses an explicit nil under either spelling" do
        refusal = "need :time_x: default_of:/same_as: names the need whose default to share; got nil"

        expect { declaring { need(:time_x, default_of: nil) } }.to raise_error(ArgumentError, refusal)
        expect { declaring { need(:time_x, same_as: nil) } }.to raise_error(ArgumentError, refusal)
      end

      it "refuses an @-form name" do
        expect { declaring { need(:time_x, same_as: :@now) } }
          .to raise_error(ArgumentError,
                          "need :time_x: default_of:/same_as: :@now names a need by its bare name; " \
                          "drop the @")
      end

      it "refuses a name outside the grammar" do
        expect { declaring { need(:time_x, default_of: :NotSnake) } }
          .to raise_error(ArgumentError, /Need: a name is lowercase snake_case/)
      end

      it "shares nothing when neither is given" do
        expect(declaring { need(:now) { :t } }.journey_needs.fetch(:now).shares).to be_nil
      end

      it "refuses default_of: and same_as: together" do
        expect { declaring { need(:time_x, default_of: :now, same_as: :now) } }
          .to raise_error(ArgumentError, "need :time_x: default_of: and same_as: are one option; give one")
      end

      it "refuses default_of: given with a block" do
        expect { declaring { need(:time_x, default_of: :now) { :own } } }
          .to raise_error(ArgumentError,
                          "need :time_x: default_of:/same_as: :now shares :now's block; " \
                          "drop the block or the option")
      end

      it "refuses same_as: given with a block, as it does default_of:" do
        expect { declaring { need(:time_x, same_as: :now) { :own } } }
          .to raise_error(ArgumentError,
                          "need :time_x: default_of:/same_as: :now shares :now's block; " \
                          "drop the block or the option")
      end

      it "compares two declarations differing only in what they share as unequal" do
        declaration = Journeys::NeedDeclaration
        sharing = declaration.new(name: :time_x, shares: :now)

        expect(sharing).not_to eq(declaration.new(name: :time_x))
        expect(sharing).not_to eq(declaration.new(name: :time_x, shares: :clock))
        expect(sharing).to eq(declaration.new(name: "time_x", shares: :now))
      end
    end
  end

  describe "enactment declarations" do
    def declaring(&body)
      Class.new do
        include Journeys::Journey
        def self.name = "EnactmentDeclarationsProbe"

        class_eval(&body)
      end
    end

    it "accumulates options declared after a def-captured action" do
      klass = declaring {
        enact def deliver!(eml:) = eml
        enact :deliver, guaranteed: true, unique_by: :eml
      }

      expect(klass.journey_enactments.fetch(:deliver))
        .to have_attributes(action: nil, guaranteed: true, unique_by: :eml, signature: [%i[keyreq eml]])
    end

    it "keeps a declared block's action when options follow it" do
      action = proc {|a:| a }
      klass = declaring {
        enact(:mark, &action)
        enact :mark, guaranteed: true
      }
      declaration = klass.journey_enactments.fetch(:mark)

      expect(declaration.action).to equal(action)
      expect(declaration).to have_attributes(guaranteed: true, signature: [%i[keyreq a]])
    end

    it "leaves a declared enactment untouched when a re-declaration is refused" do
      expect { base.enact :deliver, given: { eml: String } }.to raise_error(ArgumentError, /name no keyword/)
      expect(base.journey_enactments.fetch(:deliver).given).to be_nil
    end

    it "records nothing for a declaration that is refused" do
      expect { base.enact :unwritten }.to raise_error(Journeys::StageError, /no unwritten!/)
      expect(base.journey_enactments).not_to have_key(:unwritten)
      expect(base.private_method_defined?(:unwritten)).to be(false)
    end

    it "takes a corrected declaration after refusing one with no action" do
      expect { base.enact :unwritten }.to raise_error(Journeys::StageError)
      base.class_eval { enact def unwritten! = :written }

      expect(base.journey_enactments).to have_key(:unwritten)
    end

    it "authors and records nothing for a first declaration refused over its inputs" do
      base.class_eval { def fresh!(eml:) = eml }
      expect { base.enact :fresh, given: { nope: String } }.to raise_error(ArgumentError, /name no keyword/)

      expect(base.journey_enactments).not_to have_key(:fresh)
      expect(base.private_method_defined?(:fresh)).to be(false)
    end

    it "takes a corrected declaration after refusing one with a bad annotation" do
      base.class_eval { def annotated!(eml:) = eml }
      expect { base.enact :annotated, given: { nope: String } }
        .to raise_error(ArgumentError, /name no keyword/)
      base.enact :annotated, given: { eml: String }

      expect(base.journey_enactments.fetch(:annotated).given).to eq(eml: String)
    end

    it "records nothing when the entry point would clobber a hand-written method" do
      base.class_eval do
        def handwritten = :mine
        def handwritten! = :raw
      end

      expect { base.enact :handwritten }
        .to raise_error(Journeys::StageError, /enact refuses to clobber it/)
      expect(base.journey_enactments).not_to have_key(:handwritten)
    end

    %i[signature action name].each do |member|
      it "refuses #{member}: as an option" do
        expect { base.enact :deliver, member => 1 }.to raise_error(ArgumentError, /unknown option/)
      end
    end

    it "answers the effect's address for one instance" do
      expect(base.journey_enactments.fetch(:deliver).address(4711))
        .to eq(Journeys::Effect[:deliver, 4711])
    end

    it "refuses an enactment name outside the grammar at declaration, withholding it" do
      expect { base.enact(:"Bad Name") { nil } }.to raise_error(ArgumentError) {|error|
        expect(error.message).to include("a name is lowercase snake_case")
        expect(error.message).not_to include("Bad Name")
      }
      expect(base.journey_enactments).not_to have_key(:"Bad Name")
    end

    it "accepts a partial declaration, since re-declaration builds one up" do
      blank = Journeys::EnactmentDeclaration.new(name: :deliver)

      expect(blank.with(guaranteed: true)).to have_attributes(name: :deliver, guaranteed: true, action: nil)
    end

    it "keeps a subclass's re-declared enactment out of the parent's stored value" do
      stored = base.journey_enactments.fetch(:deliver)
      Class.new(base) { enact :deliver, guaranteed: true }

      expect(base.journey_enactments.fetch(:deliver)).to equal(stored)
    end

    it "is a frozen value" do
      declaration = base.journey_enactments.fetch(:deliver)

      expect(declaration).to be_a(Journeys::EnactmentDeclaration)
      expect(declaration).to be_frozen
    end
  end

  describe "the undeclared stand-in" do
    it "answers every question with nothing, for a journey whose class never got the DSL" do
      undeclared = described_class.undeclared
      expect(undeclared.needs).to be_empty
      expect(undeclared.enactment(:anything))
        .to eq(Journeys::EnactmentDeclaration.new(name: :anything))
        .and have_attributes(action: nil, unique_by: nil, guaranteed: nil,
                             given: nil, payload: nil, signature: nil)
      expect(undeclared.declares_enactment?(:anything)).to be(false)
      expect(undeclared.guaranteed_enactments).to be_empty
      expect(undeclared.enactments_chartered?).to be(false)
    end

    it "holds a journey to nothing when its class cannot answer for declarations" do
      hostless = Class.new do
        include Journeys::Journey
        def self.name = "HostlessProbe"
        def hand_over = enact(:improvised) { :done }
      end
      allow(hostless).to receive(:respond_to?).with(:journey_declarations).and_return(false)
      expect { hostless.new.hand_over }.not_to raise_error
    end
  end
end
