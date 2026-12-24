# frozen_string_literal: true

require "spec_helper"

# Charter completeness (ADR-0006): `charter`, the inheritable requirement
# switch, and `guaranteed:` — the levels above a bare declaration, each opt-in.
# rubocop:disable RSpec/DescribeClass
RSpec.describe "Journey charter completeness" do
  describe "charter :enactments" do
    let(:klass) do
      Class.new do
        include Journeys::Journey
        def self.name = "CharteredEnactProbe"

        attr_reader :performed

        def hand_over_undeclared = enact(:improvised)

        enact def deliver! = @performed = true
        charter :enactments
      end
    end

    it "lets a declared effect through" do
      journey = klass.new
      journey.__send__(:deliver)
      expect(journey.performed).to be(true)
    end

    it "rejects an effect the charter does not declare" do
      expect { klass.new.hand_over_undeclared }
        .to raise_error(Journeys::Journey::UndeclaredEnactment, /improvised/)
    end

    it "is inherited, over the declarations a subclass adds" do
      subclass = Class.new(klass) do
        def self.name = "CharteredSubclassProbe"
        enact def extra! = :done
      end
      journey = subclass.new
      expect { journey.__send__(:extra) }.not_to raise_error
      expect { journey.hand_over_undeclared }
        .to raise_error(Journeys::Journey::UndeclaredEnactment)
    end

    it "leaves an unchartered journey free to enact by symbol" do
      unchartered = Class.new do
        include Journeys::Journey
        def self.name = "UncharteredProbe"
        def hand_over = enact(:improvised) { :done }
      end
      expect { unchartered.new.hand_over }.not_to raise_error
    end
  end

  describe "charter :needs" do
    let(:klass) do
      Class.new do
        include Journeys::Journey
        def self.name = "CharteredNeedProbe"

        def read_declared   = repo
        def read_undeclared = need(:improvised) { :from_the_world }

        need(:repo) { :the_repo }
        charter :needs
      end
    end

    it "lets a declared need resolve" do
      expect(klass.new.read_declared).to eq(:the_repo)
    end

    it "rejects a need the macro never declared, even with a default block" do
      expect { klass.new.read_undeclared }
        .to raise_error(Journeys::Journey::UndeclaredNeed, /improvised/)
    end

    it "a fresh declaration satisfies charter :needs" do
      fresh = Class.new(klass) { need(:roll, fresh: true) { 4 } }

      expect(fresh.new.need_fresh(:roll)).to eq(4)
    end
  end

  describe "charter :companions" do
    let(:chartered) do
      Class.new do
        include Journeys::Journey
        def self.name = "CharteredCompanionProbe"

        companion :repo, queries: %i[find]
        charter :companions
      end
    end

    it "accepts a companion that declares its surface" do
      expect(chartered.journey_companions_chartered?).to be(true)
    end

    it "refuses a companion declared open after the charter" do
      expect { chartered.companion(:store) { :open } }
        .to raise_error(ArgumentError, %r{charters its companions.*:store.*queries:/commands:/transactions:})
    end

    it "refuses an open companion declared before the charter" do
      expect {
        Class.new do
          include Journeys::Journey
          def self.name = "OpenThenChartered"

          companion(:store) { :open }
          charter :companions
        end
      }.to raise_error(ArgumentError, /companion :store/)
    end

    it "is inherited, so a subclass cannot add an open companion" do
      subclass = Class.new(chartered) { def self.name = "CharteredCompanionChild" }

      expect { subclass.companion(:extra) { :open } }.to raise_error(ArgumentError, /charters its companions/)
    end

    it "is covered by a bare charter, with enactments and needs" do
      bare = Class.new do
        include Journeys::Journey
        def self.name = "BareCharterProbe"
        charter
      end

      expect(bare.journey_companions_chartered?).to be(true)
    end
  end

  describe "charter with no axis" do
    let(:klass) do
      Class.new do
        include Journeys::Journey
        def self.name = "CharterBothProbe"
        charter
      end
    end

    it "charters every axis, so a caller never has to learn the distinction" do
      expect(klass.journey_enactments_chartered?).to be(true)
      expect(klass.journey_needs_chartered?).to be(true)
      expect(klass.journey_companions_chartered?).to be(true)
      expect(klass.journey_chartered?).to be(true)
    end

    it "refuses an axis it does not know, rather than chartering nothing" do
      expect {
        Class.new do
          include Journeys::Journey
          def self.name = "BogusAxisProbe"
          charter :vibes
        end
      }.to raise_error(ArgumentError, /unknown charter axis.*:vibes/)
    end

    it "reads as unchartered until it is asked for" do
      bare = Class.new do
        include Journeys::Journey
        def self.name = "UncharteredProbe"
      end
      expect(bare.journey_chartered?).to be(false)
    end
  end

  describe "require_charter" do
    let(:base) do
      Class.new do
        include Journeys::Journey
        def self.name = "AuditedBaseProbe"
        require_charter
      end
    end

    it "catches an unchartered subclass on its first drive, naming who imposed it" do
      subclass = Class.new(base) do
        def self.name = "UncharteredSubclassProbe"
        stage def only = nil
      end
      expect { subclass.new.traverse }
        .to raise_error(Journeys::Journey::StageError,
                        /must charter its enactments .* required by/)
    end

    it "is satisfied by a subclass that charters" do
      subclass = Class.new(base) do
        def self.name = "CharteredSubclassOfRequiredProbe"
        stage def only = nil
        charter
      end
      expect { subclass.new.traverse! }.not_to raise_error
    end

    it "requires the needs axis too, separately" do
      subclass = Class.new(base) do
        def self.name = "HalfCharteredSubclassProbe"
        stage def only = nil
        charter :enactments
      end
      expect { subclass.new.traverse }
        .to raise_error(Journeys::Journey::StageError, /must charter its needs/)
    end
  end

  describe "guaranteed:" do
    it "raises at success when the promise was not kept" do
      klass = Class.new do
        include Journeys::Journey
        def self.name = "BrokenPromiseProbe"

        stage def do_nothing = nil

        docket guaranteed: true
        enact def deliver! = :done
      end
      expect { klass.new.traverse! }
        .to raise_error(Journeys::Journey::UnfulfilledEnactment, /:deliver/)
    end

    it "is satisfied by a handover anywhere in the run" do
      klass = Class.new do
        include Journeys::Journey
        def self.name = "KeptPromiseProbe"

        stage def hand_over = deliver

        docket guaranteed: true
        enact def deliver! = :done
      end
      expect { klass.new.traverse! }.not_to raise_error
    end

    it "promises nothing on a snag" do
      klass = Class.new do
        include Journeys::Journey
        def self.name = "SnagPromiseProbe"

        stage def snag = error!(:not_yet)

        docket guaranteed: true
        enact def deliver! = :done
      end
      journey = klass.new.traverse
      expect(journey).to be_snagged
    end

    it "promises nothing on a failure" do
      klass = Class.new do
        include Journeys::Journey
        def self.name = "FailedPromiseProbe"

        stage def give_up = fail!(:no)

        docket guaranteed: true
        enact def deliver! = :done
      end
      journey = klass.new.traverse
      expect(journey).to be_failed
    end

    it "counts an entry made under a unique_by discriminator" do
      klass = Class.new do
        include Journeys::Journey
        def self.name = "GuaranteedPerItemProbe"

        stage def hand_over = store_canonical_item(item_id: 7)

        docket guaranteed: true, unique_by: :item_id
        enact def store_canonical_item!(item_id:) = item_id
      end
      expect { klass.new.traverse! }.not_to raise_error
    end
  end
end
# rubocop:enable RSpec/DescribeClass
