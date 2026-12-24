# frozen_string_literal: true

require "spec_helper"

# A transact on the bench (ADR-0041): a spec's `provide` answers it, a
# passthrough or an integrated scout runs it for real, nothing else does, and
# a provision a replay left unread is named for what happened to it.
RSpec.describe "A transact on the bench" do # rubocop:disable RSpec/DescribeClass
  let(:journey_class) do
    Class.new do
      include Journeys::Journey
      def self.name = "BenchTransactProbe"

      attr_reader :answers

      # The world the effect launches into, outside the journey (ADR-0041).
      def self.launches = @launches ||= Hash.new(0).compare_by_identity

      def runs = self.class.launches.fetch(self, nil)

      stage def relaunch = @answers = [relaunch_chunk(chunk: 3), relaunch_chunk(chunk: 4)]

      need(:greeting, as: String) { "hello" }

      docket unique_by: :chunk, as: Integer
      transact def relaunch_chunk!(chunk:)
        self.class.launches[self] += 1
        chunk * 10
      end
    end
  end

  let(:needs_registry) { Journeys::Journey::TestBench::Registry.new }
  let(:bench) { Journeys::Journey::TestBench.new(registry: needs_registry) }

  # :reek:BooleanParameter :reek:ControlParameter — `integrated:` names which
  # of the bench's two states the scout starts in, as enactor_spec's does.
  def a_scout(integrated: false)
    scout = Journeys::Journey::TestBench::Scout.new(bench:, journey_class:)
    scout.integrate! if integrated
    scout.start(journey_class.new)
    scout
  end

  def provide(scout, key, value, source: :example) = scout.provisioner.provide(key, value, source:)

  def ask(scout, chunk) = scout.journey.__send__(:relaunch_chunk, chunk:)

  def handovers(scout) = scout.journal.enacted(:relaunch_chunk)

  def finding_kinds(scout) = scout.journal.findings.map {|finding| [finding.kind, finding.reported] }

  describe "answering one" do
    it "takes an example provision's answer without running the effect" do
      scout = a_scout
      provide(scout, :relaunch_chunk, 70)
      scout.journey.traverse(through: :relaunch)
      expect([scout.journey.answers, scout.journey.runs]).to eq([[70, 70], nil])
    end

    it "files and journals the handover with the provision it read" do
      scout = a_scout
      provide(scout, :relaunch_chunk, 70)
      ask(scout, 3)
      crossing = handovers(scout).sole
      expect(crossing).to have_attributes(rung: :provided, instance: 3)
      expect(crossing.payload).to eq(args: [], kwargs: { chunk: 3 }, source: :example,
                                     provision: Journeys::Journey::Need[:relaunch_chunk])
      expect(scout.enactor.manifest.sole).to have_attributes(name: :relaunch_chunk, instance: 3)
    end

    it "records the provided answer, so the next ask replays it" do
      scout = a_scout
      served = 0
      provide(scout, :relaunch_chunk, ->(_journey) { (served += 1) * 100 })
      2.times { ask(scout, 3) }
      expect(scout.journey.enacted.answer(:relaunch_chunk, 3)).to eq(100)
      expect([handovers(scout).size, scout.journal.replayed(:relaunch_chunk).size]).to eq([1, 1])
    end

    it "reads an address's own provision before its name's" do
      scout = a_scout
      provide(scout, :relaunch_chunk, 70)
      provide(scout, "relaunch_chunk[3]", 33)
      expect([ask(scout, 3), ask(scout, 4)]).to eq([33, 70])
    end

    it "reads the example's provision before the travelog's, and the travelog's before the registry's" do
      scout = a_scout
      bench.provisions.provide(relaunch_chunk: 1)
      provide(scout, :relaunch_chunk, 2, source: :travelog)
      provide(scout, "relaunch_chunk[3]", 3)
      expect([ask(scout, 3), ask(scout, 4)]).to eq([3, 2])
      expect(handovers(scout).map(&:rung)).to eq(%i[provided travelog])
    end

    it "falls to the registry when no scout provision answers" do
      scout = a_scout
      bench.provisions.provide(relaunch_chunk: 1)
      expect(ask(scout, 3)).to eq(1)
      expect(handovers(scout).sole.rung).to eq(:registry)
    end

    it "runs the effect for a name passed through, over a provision" do
      scout = a_scout
      provide(scout, :relaunch_chunk, 70)
      scout.passthrough(:relaunch_chunk)
      expect([ask(scout, 3), scout.journey.runs, handovers(scout).sole.rung]).to eq([30, 1, :ran])
    end

    it "runs the effect under an integrated scout when nothing provides it" do
      scout = a_scout(integrated: true)
      expect([ask(scout, 3), scout.journey.runs]).to eq([30, 1])
    end

    it "takes a provision under an integrated scout too" do
      scout = a_scout(integrated: true)
      provide(scout, :relaunch_chunk, 70)
      expect([ask(scout, 3), scout.journey.runs]).to eq([70, nil])
    end

    it "is refused when nothing answers it, where a need would get an archetype" do
      scout = a_scout
      expect(scout.journey.__send__(:greeting)).to eq("")
      expect { ask(scout, 3) }
        .to raise_error(Journeys::Journey::UnmetNeed,
                        /unprovided transact relaunch_chunk\[3\] for BenchTransactProbe — provide its answer/)
      expect(scout.journey.runs).to be_nil
    end

    it "holds a provided answer to the declared type" do
      scout = a_scout
      provide(scout, :relaunch_chunk, "thirty")
      expect { ask(scout, 3) }.to raise_error(Journeys::Journey::UnanswerableTransact, /answered String/)
    end
  end

  describe "faults" do
    it "strikes before the effect, leaving nothing filed or recorded" do
      scout = a_scout
      provide(scout, :relaunch_chunk, 70)
      scout.fail_at(:relaunch_chunk, 3, with: Timeout::Error, once: true)
      expect { ask(scout, 3) }.to raise_error(Timeout::Error)
      expect([scout.enactor.manifest, scout.journey.enacted.include?(:relaunch_chunk)]).to eq([[], false])
    end

    it "strikes after the effect before the ledger records it, so the next ask hands it over again" do
      scout = a_scout
      scout.passthrough(:relaunch_chunk)
      scout.fail_at(:relaunch_chunk, 3, with: Timeout::Error, once: true, after_effect: true)
      expect { ask(scout, 3) }.to raise_error(Timeout::Error)
      expect(scout.journey.enacted.include?(:relaunch_chunk)).to be(false)
      expect([ask(scout, 3), scout.journey.runs]).to eq([30, 2])
    end
  end

  describe "a provision a replay shadowed" do
    def recorded(scout, chunk, answer)
      scout.journey.enacted.record_answered(:relaunch_chunk, chunk, answer:, at: "2026-10-21T12:00:00Z")
    end

    it "is a transact_replayed finding, in place of provision_unread" do
      scout = a_scout
      recorded(scout, 3, 30)
      provide(scout, "relaunch_chunk[3]", 70)
      expect(ask(scout, 3)).to eq(30)
      expect(finding_kinds(scout)).to eq([[:transact_replayed, "relaunch_chunk[3]"]])
    end

    it "is one when a name's provision covers the replayed address" do
      scout = a_scout
      recorded(scout, 3, 30)
      provide(scout, :relaunch_chunk, 70)
      ask(scout, 3)
      expect(finding_kinds(scout)).to eq([[:transact_replayed, ":relaunch_chunk"]])
    end

    it "stays provision_unread for another address's provision" do
      scout = a_scout
      recorded(scout, 3, 30)
      provide(scout, "relaunch_chunk[7]", 70)
      ask(scout, 3)
      expect(finding_kinds(scout)).to eq([[:provision_unread, "relaunch_chunk[7]"]])
    end

    it "stays provision_unread for a provision nothing asked or replayed" do
      scout = a_scout
      provide(scout, :relaunch_chunk, 70)
      expect(finding_kinds(scout)).to eq([[:provision_unread, ":relaunch_chunk"]])
    end

    it "is no finding once a provision was read, however often it replays after" do
      scout = a_scout
      provide(scout, :relaunch_chunk, 70)
      3.times { ask(scout, 3) }
      expect(finding_kinds(scout)).to eq([])
    end

    it "is one for a travelog's provision the replay shadowed, as for an example's" do
      scout = a_scout
      recorded(scout, 3, 30)
      provide(scout, "relaunch_chunk[3]", 70, source: :travelog)
      ask(scout, 3)
      expect(finding_kinds(scout)).to eq([[:transact_replayed, "relaunch_chunk[3]"]])
    end

    it "journals the replay by its address alone" do
      scout = a_scout
      recorded(scout, 3, 30)
      ask(scout, 3)
      expect(scout.journal.replayed("relaunch_chunk[3]").sole).to have_attributes(payload: {}, instance: 3)
    end

    it "is no finding for a replay no provision stood behind" do
      scout = a_scout
      recorded(scout, 3, 30)
      ask(scout, 3)
      expect(finding_kinds(scout)).to eq([])
    end
  end

  describe "under the standing outfit, with no scout" do
    def bare_journey
      journey = journey_class.new
      journey.journey_outfit = bench.standing_outfit
      journey
    end

    it "answers a transact from the bench's own provisions, as a scout's registry rung does" do
      bench.provisions.provide(relaunch_chunk: 70)
      journey = bare_journey
      expect([journey.__send__(:relaunch_chunk, chunk: 3), journey.runs]).to eq([70, nil])
      expect(ask(a_scout, 3)).to eq(70)
    end

    it "refuses an unprovided transact without filing it" do
      journey = bare_journey
      expect { journey.__send__(:relaunch_chunk, chunk: 3) }.to raise_error(Journeys::Journey::UnmetNeed)
      expect(journey.journey_enactor.manifest).to be_empty
    end
  end

  describe "under an armed crash point" do
    def armed(scout, after:)
      scout.enactor.crash_point = Journeys::Journey::TestBench::CrashPoint.new(stage: :relaunch, after:)
      scout.enactor
    end

    def hand_over(enactor)
      Journeys::Journey::TransactHandover.deliver(
        enactor, Journeys::Journey::Effect[:relaunch_chunk, 3], [], { chunk: 3 }, ->(**) { 1 }
      )
    end

    it "answers the transact as an unarmed enactor would" do
      scout = a_scout
      provide(scout, :relaunch_chunk, 70)

      expect(hand_over(armed(scout, after: :elsewhere))).to eq(70)
    end

    it "crashes once the armed transact's handover has landed" do
      scout = a_scout
      provide(scout, :relaunch_chunk, 70)

      expect { hand_over(armed(scout, after: :relaunch_chunk)) }
        .to raise_error(Journeys::Journey::TestBench::Crashed)
      expect(scout.enactor.manifest).not_to be_empty
    end
  end
end
