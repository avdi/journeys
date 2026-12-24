# frozen_string_literal: true

require "spec_helper"

# §D.3: the bench's provisioner — the ordered rungs a need answers through,
# and the narrower ladder an excursion answers through.
RSpec.describe Journeys::Journey::TestBench::Provisioner do
  # Private on Journey; the ladder's own `[]` never leaks it (the framework
  # falls through to a need's default instead) — only `for_excursion` hands
  # it back directly, which is what these specs assert against.
  let(:unset) { Journeys::Journey.const_get(:UNSET) }

  # A fixture journey class with one macro need, one macro
  # need declaring an `as:` archetype (rung 5 only ever sees a macro-declared
  # archetype — §L), one inline need with an unreachable-on-the-first-walk
  # inline archetype, and a stage that re-reads an inline need after a snag.
  # Memoized with `let` so every call in one example shares the same class.
  let(:journey_class) do
    Class.new do
      include Journeys::Journey
      def self.name = "ProvisionerProbe"

      need(:item_repository) { :production_item_repository }
      need(:candidates, as: [String]) { :production_candidates }

      stage def read_item_repository = @item_repository = need(:item_repository)
      stage def read_candidates = @candidates = need(:candidates)
      stage def ask_answers = @answers = [1, 2].map {|id| need(:answer, id) }

      need(:answer) {|id| "default-#{id}" }
      need(:labels, as: [String])

      stage def retry_after_snag
        @attempt ||= 0
        @attempt += 1
        error!("not yet") if @attempt == 1
        @retried_value = need(:retried) { :production_retried }
      end

      attr_reader :candidates, :retried_value, :answers
    end
  end

  # :reek:BooleanParameter :reek:ControlParameter — `integrated:` names
  # whether the fixture scout starts integrated, opting out of the bench's
  # own isolated-by-default state (ADR-0030).
  def a_scout(registry: Journeys::Journey::TestBench::Registry.new, integrated: false)
    bench = Journeys::Journey::TestBench.new(registry:)
    scout = Journeys::Journey::TestBench::Scout.new(bench:, journey_class:)
    scout.integrate! if integrated
    scout
  end

  def a_started_scout(...)
    a_scout(...).tap {|scout| scout.start(journey_class.new) }
  end

  describe "the six rungs, in order" do
    it "rung 1 (:passthrough): answers UNSET and journals the fall-through" do
      scout = a_scout
      scout.passthrough(:item_repository)

      expect(scout.provisioner[:item_repository]).to be(unset)
      expect(scout.journal.needed(:item_repository).rung).to eq(:passthrough)
    end

    it "rung 2 (:provided): an example-source provision wins and journals :provided" do
      scout = a_scout
      scout.provisioner.provide(:item_repository, :example_repo, source: :example)

      expect(scout.provisioner[:item_repository]).to eq(:example_repo)
      expect(scout.journal.needed(:item_repository).rung).to eq(:provided)
    end

    it "rung 2 (:travelog): a travelog-source provision answers when no example provision exists" do
      scout = a_scout
      scout.provisioner.provide(:item_repository, :travelog_repo, source: :travelog)

      expect(scout.provisioner[:item_repository]).to eq(:travelog_repo)
      expect(scout.journal.needed(:item_repository).rung).to eq(:travelog)
    end

    it "checks a provision's address against the grammar" do
      expect { a_scout.provisioner.provide("Odd Name", :x, source: :example) }
        .to raise_error(ArgumentError, /lowercase snake_case/)
    end

    it "the example's provision wins over the travelog's" do
      scout = a_scout
      scout.provisioner.provide(:item_repository, :travelog_repo, source: :travelog)
      scout.provisioner.provide(:item_repository, :example_repo, source: :example)

      expect(scout.provisioner[:item_repository]).to eq(:example_repo)
    end

    it "a provision may be a callable, called with the journey" do
      scout = a_started_scout
      scout.provisioner.provide(:item_repository, ->(journey) { journey.class }, source: :example)

      expect(scout.provisioner[:item_repository]).to eq(journey_class)
    end

    it "rung 3 (:registry): the registry answers and journals :registry" do
      registry = Journeys::Journey::TestBench::Registry.new
      registry.register(:item_repository) { :registry_repo }
      scout = a_scout(registry:)

      expect(scout.provisioner[:item_repository]).to eq(:registry_repo)
      expect(scout.journal.needed(:item_repository).rung).to eq(:registry)
    end

    it "rung 4 (:default): an integrated scout with nothing said answers UNSET, letting the default run" do
      scout = a_started_scout(integrated: true)

      scout.journey.traverse(through: :read_candidates)

      expect(scout.journal.needed(:candidates).rung).to eq(:default)
      expect(scout.journey.candidates).to eq(:production_candidates)
    end

    it "rung 5 (:archetype): an isolated scout with an archetype falls to the archetype" do
      scout = a_started_scout

      scout.journey.traverse(through: :read_candidates)

      expect(scout.journal.needed(:candidates).rung).to eq(:archetype)
      expect(scout.journey.candidates).to eq([])
    end

    it "rung 6 (:stand_in): an isolated scout with no archetype falls to a stand-in" do
      scout = a_started_scout

      value = scout.provisioner[:item_repository]

      expect(value).to be_a(Journeys::Journey::TestBench::StandIn)
      expect(scout.journal.needed(:item_repository).rung).to eq(:stand_in)
    end
  end

  # ADR-0028's 2026-10-20 amendment: a `Time` archetype's example is the
  # process's own clock, so the archetype rung passes a time need over.
  describe "a need declared as: Time" do
    let(:stamp) { Class.new(Time) }

    let(:journey_class) do
      stamp_class = stamp
      Class.new do
        include Journeys::Journey
        def self.name = "TimeProvisionerProbe"

        stage def ask = nil

        need(:time_checked, as: Time) { Time.current }
        need(:time_stamped, as: stamp_class) { Time.current }
        need(:label, as: String) { "production" }
      end
    end

    it "falls past the archetype to a stand-in, recording the archetype it declined" do
      scout = a_started_scout

      expect(scout.provisioner[:time_checked]).to be_a(Journeys::Journey::TestBench::StandIn)
      expect(scout.journal.needed(:time_checked))
        .to have_attributes(rung: :stand_in, payload: { declined: Time })
      expect(scout.journal.findings.map(&:kind)).not_to include(:archetype_answered)
    end

    it "passes over a subclass of Time too" do
      scout = a_started_scout

      scout.provisioner[:time_stamped]

      expect(scout.journal.needed(:time_stamped))
        .to have_attributes(rung: :stand_in, payload: { declined: stamp })
    end

    it "leaves any other archetype answering" do
      scout = a_started_scout

      expect(scout.provisioner[:label]).to eq("")
      expect(scout.journal.needed(:label)).to have_attributes(rung: :archetype)
    end

    it "records nothing declined on a stand-in for a need declared with no archetype" do
      scout = a_started_scout

      scout.provisioner[:undeclared]

      expect(scout.journal.needed(:undeclared)).to have_attributes(rung: :stand_in, payload: {})
    end
  end

  describe "resolving by address" do
    let(:need) { Journeys::Journey::Need }
    let(:third) { need[:item_repository, 3] }

    it "an example provision for one instance answers ahead of the example's name-level provision" do
      scout = a_scout
      scout.provisioner.provide(third, :third_repo, source: :example)
      scout.provisioner.provide(:item_repository, :every_repo, source: :example)

      expect(scout.provisioner.for_need(third)).to eq(:third_repo)
    end

    it "the example's name-level provision answers an instance nothing provided by address" do
      scout = a_scout
      scout.provisioner.provide(third, :third_repo, source: :example)
      scout.provisioner.provide(:item_repository, :every_repo, source: :example)

      expect(scout.provisioner.for_need(need[:item_repository, 4])).to eq(:every_repo)
    end

    it "an example's name-level provide beats a travelog body's instanced one" do
      scout = a_scout
      scout.provisioner.provide(third, :travelog_third, source: :travelog)
      scout.provisioner.provide(:item_repository, :example_every, source: :example)

      expect(scout.provisioner.for_need(third)).to eq(:example_every)
      expect(scout.journal.needed(third).rung).to eq(:provided)
    end

    it "a travelog instanced provision beats the registry" do
      registry = Journeys::Journey::TestBench::Registry.new
      registry.register(:item_repository) { :registry_repo }
      scout = a_scout(registry:)
      scout.provisioner.provide(third, :travelog_third, source: :travelog)

      expect(scout.provisioner.for_need(third)).to eq(:travelog_third)
      expect(scout.provisioner.for_need(need[:item_repository, 4])).to eq(:registry_repo)
      expect(scout.journal.last_needed_per_address(:item_repository).map(&:rung)).to eq(%i[travelog registry])
    end

    it "a registry instanced entry beats the same layer's name entry" do
      registry = Journeys::Journey::TestBench::Registry.new
      registry.register(:item_repository) { :every_repo }
      registry.register(third) { :third_repo }
      scout = a_scout(registry:)

      expect(scout.provisioner.for_need(third)).to eq(:third_repo)
      expect(scout.journal.needed(third).rung).to eq(:registry)
    end

    it "passthrough(:x) serves need(:x, 3), journaled :passthrough" do
      scout = a_scout
      scout.passthrough(:item_repository)

      expect(scout.provisioner.for_need(third)).to be(unset)
      expect(scout.journal.needed(third).rung).to eq(:passthrough)
    end

    it "an integrated scout journals :default and the declared default receives the instance" do
      scout = a_started_scout(integrated: true)

      scout.journey.traverse(through: :ask_answers)

      expect(scout.journey.answers).to eq(%w[default-1 default-2])
      asked = scout.journal.last_needed_per_address(:answer)
      expect(asked.map {|crossing| [crossing.instance, crossing.rung] }).to eq([[1, :default], [2, :default]])
    end

    it "archetype: two instances get distinct values" do
      scout = a_started_scout

      first = scout.provisioner.for_need(need[:labels, 1])
      second = scout.provisioner.for_need(need[:labels, 2])

      expect(first).to eq([])
      expect(first).not_to equal(second)
      expect(scout.journal.needs(:labels).map(&:written)).to eq(%w[labels[1] labels[2]])
    end

    it "stand-in: two instances get distinct StandIns journaled by written form" do
      scout = a_started_scout

      first = scout.provisioner.for_need(need[:item_repository, 1])
      second = scout.provisioner.for_need(need[:item_repository, 2])
      first.store
      second.store

      expect(scout.journal.needs(:item_repository).map(&:written))
        .to eq(%w[item_repository[1] item_repository[2]])
      expect(first.inspect).to eq("#<StandIn item_repository[1]>")
      expect(first.equal?(second)).to be(false)
      expect(scout.journal.stand_ins_asked)
        .to eq([["item_repository[1]", :store], ["item_repository[2]", :store]])
    end

    it "journals the need crossing with its instance and the provision that answered" do
      scout = a_scout
      scout.provisioner.provide(:item_repository, :every_repo, source: :example)

      scout.provisioner.for_need(third)

      crossing = scout.journal.needed(third)
      expect(crossing).to have_attributes(key: :item_repository, instance: 3, rung: :provided)
      expect(crossing.payload).to eq(value: :every_repo, provision: need[:item_repository])
    end

    it "reads a written String address through []" do
      scout = a_scout
      scout.provisioner.provide(third, :third_repo, source: :example)

      expect(scout.provisioner["item_repository[3]"]).to eq(:third_repo)
    end

    it "[] refuses a Symbol outside the address grammar" do
      expect { a_scout.provisioner[:"Odd Name"] }.to raise_error(ArgumentError, /lowercase snake_case/)
    end

    it "a name-level registry factory gives each asked instance its own value" do
      calls = 0
      registry = Journeys::Journey::TestBench::Registry.new
      registry.register(:item_repository) { calls += 1 }
      scout = a_scout(registry:)

      values = [1, 2, 1].map {|id| scout.provisioner.for_need(need[:item_repository, id]) }

      expect(values).to eq([1, 2, 1])
      expect(calls).to eq(2)
    end

    # Pin: a Symbol reads as the bare address.
    it "[] coerces a Symbol to a bare address" do
      scout = a_scout
      scout.provisioner.provide(:item_repository, :every_repo, source: :example)

      expect(scout.provisioner[:item_repository]).to eq(:every_repo)
      expect(scout.journal.needed(:item_repository).instance).to be_nil
    end

    it "strikes the asked address: a bare fault strikes every instance, an instanced one only its own" do
      scout = a_scout
      scout.provisioner.provide(third, :third_repo, source: :example)
      scout.fail_at(:item_repository, with: Timeout::Error)
      scout.fail_at(:answer, 2, with: ArgumentError)

      expect { scout.provisioner.for_need(third) }.to raise_error(Timeout::Error)
      expect(scout.journal.crossings(kind: :need)).to be_empty
      scout.provisioner.provide(:answer, :every_answer, source: :example)
      expect(scout.provisioner.for_need(need[:answer, 1])).to eq(:every_answer)
      expect { scout.provisioner.for_need(need[:answer, 2]) }
        .to raise_error(ArgumentError, "fail_at(:answer, 2) scripted fault")
      expect(scout.journal.crossings(kind: :fault).map(&:written)).to eq(%w[item_repository[3] answer[2]])
    end
  end

  describe "an inline need re-provided after a snag" do
    it "resolves to the newly provided value on retry" do
      scout = a_started_scout

      scout.journey.continue until scout.journey.cursor == :retry_after_snag
      scout.journey.continue # snags: :attempt is 1
      expect(scout.journey).to be_snagged

      scout.provide(retried: :fixed_value)
      scout.journey.continue

      expect(scout.journey.retried_value).to eq(:fixed_value)
    end
  end

  describe "#for_excursion" do
    it "answers UNSET for a name passed through, never reaching a canning" do
      scout = a_scout
      scout.can(:selection) { :canned_value }
      scout.passthrough(:selection)

      expect(scout.provisioner.for_excursion(:selection)).to be(unset)
    end

    it "answers UNSET for a name with nothing said, even though the registry would answer" do
      registry = Journeys::Journey::TestBench::Registry.new
      registry.register(:selection) { :registry_value }
      scout = a_scout(registry:)

      expect(scout.provisioner.for_excursion(:selection)).to be(unset)
    end

    it "answers a canning's value and journals the excursion at rung :canned" do
      scout = a_scout
      scout.can(:selection) { :canned_value }

      expect(scout.provisioner.for_excursion(:selection)).to eq(:canned_value)
      expect(scout.journal.excursed(:selection).rung).to eq(:canned)
    end

    it "journals the child's construction arguments on the canned crossing" do
      scout = a_scout
      scout.can(:selection) { :canned_value }

      scout.provisioner.for_excursion(:selection, args: [1], kwargs: { a: 2 })

      expect(scout.journal.excursed(:selection).payload)
        .to eq(child: :canned_value, args: [1], kwargs: { a: 2 })
    end

    it "journals nil construction arguments for a canned excursion that reported none" do
      scout = a_scout
      scout.can(:selection) { :canned_value }

      scout.provisioner.for_excursion(:selection)

      expect(scout.journal.excursed(:selection).payload)
        .to eq(child: :canned_value, args: nil, kwargs: nil)
    end
  end

  describe "a scripted fault" do
    let(:journey_class) do
      Class.new do
        include Journeys::Journey
        def self.name = "FaultedProvisionerProbe"

        need(:item_repository) { :production_item_repository }

        stage def read_item_repository = @item_repository = need(:item_repository)
        stage def read_flagged = @flagged = need(:flagged) { @default_ran = :ran }

        attr_reader :flagged, :default_ran
      end
    end

    let(:scout) { a_started_scout }

    def fault_crossing = scout.journal.crossings(kind: :fault).sole

    it "strikes ahead of every rung: no :need crossing, and a passed-through default never runs" do
      scout.passthrough(:flagged)
      scout.fail_at(:flagged, with: Timeout::Error)

      scout.journey.traverse(through: :read_flagged)

      expect(scout.journey).to be_snagged
      expect(scout.journal.crossings(kind: :need, key: :flagged)).to be_empty
      expect(scout.journey.default_ran).to be_nil
      expect(fault_crossing.payload).to eq(at: :need, scripted: Journeys::Journey::Address[:flagged])
    end

    it "lets the retry read the provision, which then counts as read" do
      scout.provide(flagged: :provided)
      scout.fail_at(:flagged, with: Timeout::Error, once: true)

      scout.journey.traverse(through: :read_flagged)
      expect(scout.journey).to be_snagged
      scout.journey.traverse(through: :read_flagged)

      expect(scout.journal.needed(:flagged).rung).to eq(:provided)
      expect(scout.journal.findings).to be_empty
    end

    it "does not report a provision unread when every ask for it was struck" do
      scout.provide(flagged: :provided)
      scout.fail_at(:flagged, with: Timeout::Error)

      scout.journey.traverse(through: :read_flagged)

      expect(scout.journal.findings.map(&:kind)).not_to include(:provision_unread)
    end

    it "notifies no need_resolved for the struck ask" do
      resolved = []
      listener = ->(event, _journey, **payload) { resolved << payload[:need] if event == :need_resolved }
      scout.journey.journey_outfit = scout.journey.journey_outfit.with(
        listeners: scout.journey.journey_outfit.listeners + [listener]
      )
      scout.provide(flagged: :provided)
      scout.fail_at(:flagged, with: Timeout::Error, once: true)

      scout.journey.traverse(through: :read_flagged)
      scout.journey.traverse(through: :read_flagged)

      expect(resolved.count(:flagged)).to eq(1)
    end

    it "strikes a macro need at the stage that asks it" do
      scout.provide(item_repository: :provided)
      scout.fail_at(:item_repository, with: Timeout::Error)

      scout.journey.traverse(through: :read_item_repository)

      expect(scout.journey).to be_snagged
      expect(fault_crossing.stage).to eq(:read_item_repository)
      expect(scout.journal.findings.map(&:kind)).not_to include(:provision_unread)
    end
  end

  describe "provide after a need has been asked" do

    it "does not raise for an inline need re-asked at a later stage" do
      scout = a_started_scout
      scout.journey.continue until scout.journey.cursor == :retry_after_snag
      scout.journey.continue # snags before ever reaching `need(:retried)`
      scout.journey.continue # retries and resolves it, production default
      expect(scout.journal.needed(:retried).stage).to eq(:retry_after_snag)

      expect { scout.provisioner.provide(:retried, :fine, source: :example) }.not_to raise_error
    end

    context "on a journey with a stage of its own named :restore" do
      let(:journey_class) do
        Class.new do
          include Journeys::Journey
          def self.name = "RestoreStageProbe"

          stage def restore = @restored_value = need(:restored_value) { :production_value }
        end
      end

      it "does not raise for an inline need that stage read" do
        scout = a_started_scout
        scout.journey.continue until scout.journey.finished?

        expect(scout.journal.needed(:restored_value).stage).to eq(:restore)
        expect { scout.provisioner.provide(:restored_value, :fine, source: :example) }.not_to raise_error
      end
    end
  end

  describe "#provide_fresh" do
    let(:journey_class) do
      Class.new do
        include Journeys::Journey
        def self.name = "FreshProvisionerProbe"

        need(:roll, fresh: true) { :production_roll }

        stage def roll_twice = @rolls = Array.new(2) { need_fresh(:roll) }
        stage def roll_once = @once = need(:dice) { :production_dice }

        attr_reader :rolls, :once
      end
    end

    let(:refused) { Journeys::Journey::TestBench::ProvisionRefused }

    def fresh(&) = Journeys::Journey::TestBench::FreshProvision.new(proc(&))

    it "journals the provision as fresh, at its source" do
      scout = a_scout
      scout.provisioner.provide_fresh(:roll, fresh { 1 }, source: :travelog)

      expect(scout.journal.crossings(kind: :provision).sole.payload).to eq(source: :travelog, fresh: true)
    end

    it "answers every fresh ask at its source's rung, handing the block the minted instance" do
      scout = a_started_scout
      scout.provisioner.provide_fresh(:roll, fresh {|nth| nth * 10 }, source: :travelog)

      scout.journey.traverse(through: :roll_twice)

      expect(scout.journey.rolls).to eq([10, 20])
      expect(scout.journal.last_needed_per_address(:roll).map(&:rung)).to eq(%i[travelog travelog])
    end

    it "refuses an inline ask that is not fresh, at the ask" do
      scout = a_started_scout
      scout.provisioner.provide_fresh(:dice, fresh { 1 }, source: :example)
      scout.provisioner.provide(:roll, 6, source: :example)
      scout.journey.traverse(through: :roll_twice)

      expect { scout.journey.continue }.to raise_error(
        refused,
        ":dice was asked once per address, not need_fresh(:dice); provide_fresh(:dice) answers " \
        "fresh asks only — provide one value: provide(:dice) { … }"
      )
    end

    it "refuses a block answering nil, at the ask" do
      scout = a_started_scout
      scout.provisioner.provide_fresh(:roll, fresh { nil }, source: :example)

      expect { scout.journey.traverse }.to raise_error(refused, /provide_fresh\(:roll\) answered nil/)
    end
  end
end
