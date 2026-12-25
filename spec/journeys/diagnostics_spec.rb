# frozen_string_literal: true

require "spec_helper"

# ADR-0011: a diagnostic is a listener with an opinion, and a posture is the
# named bundle of them a host wears.
RSpec.describe Journeys::Journey::Diagnostics do
  subject(:diagnostics) { described_class }

  let(:complaints) { [] }

  def said(message) = described_class::Finding.new(diagnostic: :probe, message:)

  around do |example|
    standing_report = described_class.report
    described_class.report = ->(message) { complaints << message }
    example.run
  ensure
    described_class.report = standing_report
  end

  def watched_by(listener, journey)
    ambient_listener(listener)
    journey.traverse
  end

  # :reek:DuplicateMethodCall — naming :candidates twice, once on the class and
  # once in a stage body, is the whole of what this probe is for.
  def shadowing_journey
    Class.new do
      include Journeys::Journey
      def self.name = "ShadowProbe"

      stage def gather = need(:candidates) { [:from_the_body] }

      need(:candidates) { [:from_the_class] }
    end.new
  end

  def off_manifest_journey
    Class.new do
      include Journeys::Journey
      def self.name = "OffManifestProbe"

      stage def hand_over = enact(:unlisted) { :done }

      enact(:listed) { :done }
    end.new
  end

  def manifestless_journey
    Class.new do
      include Journeys::Journey
      def self.name = "ManifestlessProbe"

      stage def hand_over = enact(:unlisted) { :done }
    end.new
  end

  def lopsided_journey
    Class.new do
      include Journeys::Journey
      def self.name = "LopsidedProbe"

      snapshot count: { capture: ->(count) { count }, restore: ->(count) { count.to_i + 1 } }

      stage def tally = @count = 1
    end.new
  end

  describe "a member that does not round-trip" do
    let(:listener) { described_class.registry.fetch(:snapshot_round_trip).new }

    it "is reported with the difference" do
      watched_by(listener, lopsided_journey)
      expect(complaints.first.message).to include("LopsidedProbe does not round-trip")
    end

    it "is reported with both snapshots when super_diff is not installed" do
      allow(listener).to receive(:require).with("super_diff").and_raise(LoadError)
      watched_by(listener, lopsided_journey)
      expect(complaints.first.message).to include("captured: ", "restored: ")
    end
  end

  describe "the registry" do
    it "holds the diagnostics the postures are built from" do
      expect(diagnostics.registry.keys).to contain_exactly(
        :step_cap, :no_shadowed_needs, :undeclared_edges, :need_reasked,
        :effect_wrote_state, :snapshot_round_trip, :unheld_waiting_child, :unheld_state
      )
    end

    it "answers with the class registered under a name" do
      expect(diagnostics.registry.fetch(:step_cap))
        .to eq(Journeys::Journey::StepCapListener)
    end
  end

  describe "reporting to a sink for a block" do
    it "reports there while the block runs" do
      sink = []
      diagnostics.reporting_to(sink.method(:<<)) { diagnostics.complain(said("a word"), mode: :warn) }
      expect(sink).to eq([said("a word")])
    end

    it "reports where it did before once the block raises" do
      expect { diagnostics.reporting_to(->(_) { }) { raise "kaput" } }.to raise_error("kaput")
      diagnostics.complain(said("afterwards"), mode: :warn)
      expect(complaints).to eq([said("afterwards")])
    end
  end

  describe "the postures" do
    it "checks nothing in production" do
      expect(diagnostics.listeners_for(:production)).to be_empty
    end

    it "checks in development what an author can fix where they are looking" do
      expect(diagnostics.listeners_for(:development).map(&:class))
        .to contain_exactly(
          Journeys::Journey::Diagnostics::ShadowedNeedListener,
          Journeys::Journey::Diagnostics::NeedReaskedListener,
          Journeys::Journey::Diagnostics::UnheldWaitingChildListener,
          Journeys::Journey::Diagnostics::UnheldStateListener,
          diagnostics.registry.fetch(:effect_wrote_state)
        )
    end

    it "watches what each action writes in development and under strict, never in production or guarded" do
      watching = ->(posture) { diagnostics.listeners_for(posture).any? { _1.respond_to?(:watches_actions?) } }

      expect(%i[development strict production guarded].map(&watching)).to eq([true, true, false, false])
    end

    it "checks, guarded, only the diagnostics whose whole cost is an event handler" do
      expect(diagnostics.listeners_for(:guarded).map(&:class))
        .to contain_exactly(
          Journeys::Journey::Diagnostics::ShadowedNeedListener,
          Journeys::Journey::Diagnostics::UndeclaredEdgeListener,
          Journeys::Journey::Diagnostics::NeedReaskedListener,
          Journeys::Journey::Diagnostics::UnheldWaitingChildListener,
          Journeys::Journey::Diagnostics::UnheldStateListener
        )
    end

    it "is worn process-wide by name, like any other posture" do
      standing_posture = Journeys::Journey.default_diagnostics
      standing_outfit = Journeys::Journey.default_outfit
      Journeys::Journey.default_diagnostics = :guarded

      expect(Journeys::Journey.default_outfit.posture).to eq(:guarded)
    ensure
      Journeys::Journey.default_diagnostics = standing_posture
      Journeys::Journey.default_outfit = standing_outfit
    end

    it "checks everything on the registry under strict" do
      expect(diagnostics.listeners_for(:strict).size)
        .to eq(diagnostics.registry.size)
    end

    it "checks a stage attempt asking one address twice under strict" do
      expect(diagnostics.listeners_for(:strict).map(&:class))
        .to include(Journeys::Journey::Diagnostics::NeedReaskedListener)
    end

    it "hands out fresh listeners, so one run's tally never reaches the next" do
      expect(diagnostics.listeners_for(:strict).first)
        .not_to equal(diagnostics.listeners_for(:strict).first)
    end

    it "names the postures it knows when asked for one it does not" do
      expect { diagnostics.listeners_for(:paranoid) }
        .to raise_error(ArgumentError, /:production, :guarded, :development, :strict/)
    end
  end

  describe "the shadowed-need diagnostic" do
    let(:listener) do
      Journeys::Journey::Diagnostics::ShadowedNeedListener.new(mode:)
    end

    context "with a raising posture" do
      let(:mode) { :raise }

      it "stops a stage body resolving a key its class already declares" do
        expect { watched_by(listener, shadowing_journey) }
          .to raise_error(described_class::Complaint,
                          /ShadowProbe.*:candidates.*one name, one default/m)
      end

      it "complains in the StageError family, which no snag path swallows" do
        expect(described_class::Complaint.ancestors)
          .to include(Journeys::Journey::StageError)
      end

      # A provisioner answering ahead of the inline block (a bench stand-in
      # or archetype under an isolated scout, ADR-0030, or here a bare
      # Hash-as-provisioner standing in for one) never runs that block —
      # `via: :provisioner`, not `:inline` — but the shadow it would have
      # caused exists regardless of which rung actually answered.
      it "still reports when a provisioner answers ahead of the inline block it would have shadowed" do
        journey = shadowing_journey
        journey.provisioner = { candidates: [:from_a_provisioner] }

        expect { watched_by(listener, journey) }
          .to raise_error(described_class::Complaint, /ShadowProbe.*:candidates.*one name, one default/m)
      end
    end

    context "with a warning posture" do
      let(:mode) { :warn }

      it "says so and lets the run finish" do
        journey = shadowing_journey
        watched_by(listener, journey)

        expect(journey).to be_succeeded
        expect(complaints.sole.message).to match(/shadowing the declaration/)
        expect(complaints.sole.key.to_h)
          .to eq(diagnostic: :no_shadowed_needs, journey: "ShadowProbe",
                 stage: "gather", subject: :candidates)
      end
    end
  end

  describe "an instanced ask under the need diagnostics" do
    let(:mode) { :warn }

    def instanced_shadowing_journey
      Class.new do
        include Journeys::Journey
        def self.name = "InstancedShadowProbe"

        stage def gather = need(:candidates, 3) { [:from_the_body] }

        need(:candidates) { [:from_the_class] }
      end.new
    end

    it "no_shadowed_needs: an inline instanced ask shadowing a declaration complains with :x and never [3]" do
      watched_by(described_class::ShadowedNeedListener.new(mode:), instanced_shadowing_journey)

      expect(complaints.sole.message).to include(":candidates")
      expect(complaints.sole.message).not_to include("[3]")
      expect(complaints.sole.subject).to eq(:candidates)
    end

  end

  describe "a fresh ask under the need diagnostics" do
    def fresh_asking_journey
      Class.new do
        include Journeys::Journey
        def self.name = "FreshAskProbe"

        stage def roll_once = need_fresh(:roll) { :rolled }
      end.new
    end

    it "the need diagnostics key a fresh ask on :roll, never its instance, and find nothing to complain of" do
      keyed_on = []
      outfit_with(minter: Class.new { def mint(_name) = "minted-token" }.new)
      ambient_listener(described_class::ShadowedNeedListener.new(mode: :warn))
      watched_by(->(event, _journey, **payload) { keyed_on << payload[:need] if event == :need_resolved },
                 fresh_asking_journey)

      expect(keyed_on).to eq([:roll])
      expect(complaints).to be_empty
    end

    def fresh_shadowing_journey
      Class.new do
        include Journeys::Journey
        def self.name = "FreshShadowProbe"

        stage def roll_once = need_fresh(:roll) { :from_the_body }

        need(:roll, fresh: true) { :from_the_class }
      end.new
    end

    it "no_shadowed_needs: an inline need_fresh(:roll) { } shadowing a fresh declaration " \
       "complains with :roll and never the instance" do
      outfit_with(minter: Class.new { def mint(_name) = "minted-token" }.new)
      watched_by(described_class::ShadowedNeedListener.new(mode: :warn), fresh_shadowing_journey)

      expect(complaints.sole.message).to include("FreshShadowProbe resolved :roll")
      expect(complaints.sole.message).not_to include("minted-token")
      expect(complaints.sole.key.to_h.values).not_to include("minted-token")
    end

  end

  describe "the undeclared-edge diagnostic" do
    let(:listener) do
      Journeys::Journey::Diagnostics::UndeclaredEdgeListener.new(mode:)
    end

    context "with a raising posture" do
      let(:mode) { :raise }

      it "stops a handover the declaring class never listed" do
        expect { watched_by(listener, off_manifest_journey) }
          .to raise_error(described_class::Complaint,
                          /OffManifestProbe handed over :unlisted/)
      end

      it "stays quiet for a class that declares no enactment at all" do
        expect { watched_by(listener, manifestless_journey) }
          .not_to raise_error
      end
    end

    context "with a warning posture" do
      let(:mode) { :warn }

      it "says so and lets the run finish" do
        journey = off_manifest_journey
        watched_by(listener, journey)

        expect(journey).to be_succeeded
        expect(complaints.sole.message).to match(/:unlisted/)
        expect(complaints.sole.key.to_h)
          .to eq(diagnostic: :undeclared_edges, journey: "OffManifestProbe",
                 stage: "hand_over", subject: :undeclared)
      end
    end
  end

  describe "the step cap under a posture" do
    it "says so instead of stopping the run when its posture only warns" do
      journey = shadowing_journey
      listener = Journeys::Journey::StepCapListener.new(cap: 0, mode: :warn)

      expect { 2.times { listener.call(:stage_started, journey) } }
        .not_to raise_error
      expect(complaints.sole.message).to match(/exceeded 0 stage attempts/)
      expect(complaints.sole.diagnostic).to eq(:step_cap)
    end

    it "still stops the run by default, which is what a cap is for" do
      journey = shadowing_journey
      listener = Journeys::Journey::StepCapListener.new(cap: 0)

      expect { listener.call(:stage_started, journey) }
        .to raise_error(Journeys::Journey::StepCapExceeded)
    end
  end

  describe "the warn funnel" do
    it "goes wherever the host points it, since the framework has no facade" do
      elsewhere = []
      described_class.report = elsewhere.method(:<<)

      described_class.complain(said("a word about it"), mode: :warn)

      expect(elsewhere).to eq([said("a word about it")])
      expect(complaints).to be_empty
    end
  end

  describe "a finding" do
    let(:finding) do
      described_class::Finding.new(diagnostic: :need_reasked, journey: "LoopProbe", stage: "stamp",
                                   subject: :summary, message: "LoopProbe asked :summary twice")
    end

    it "says its message alone when nothing was suppressed before it" do
      expect([finding.to_s, finding.with(suppressed: 0).to_s]).to all(eq("LoopProbe asked :summary twice"))
    end

    it "says how many repeats went unreported before it" do
      expect(finding.with(suppressed: 8).to_s)
        .to eq("LoopProbe asked :summary twice (8 more since last report)")
    end

    it "is keyed on its names, never its message or its count" do
      reworded = finding.with(message: "said otherwise", suppressed: 3)

      expect(reworded.key).to eq(finding.key)
      expect(finding.key.to_h).to eq(diagnostic: :need_reasked, journey: "LoopProbe", stage: "stamp",
                                     subject: :summary)
    end

    it "warns about a tally still pending at exit by those names alone" do
      expect(finding.key.residual_warning(4))
        .to eq("need_reasked: LoopProbe at stamp (summary) repeated 4 more time(s) before the process exited")
    end

    it "is said on stderr, as its message, by the default funnel" do
      expect { described_class::DEFAULT_REPORT.call(finding) }
        .to output("LoopProbe asked :summary twice\n").to_stderr
    end
  end

  describe "complaining in each mode" do
    let(:finding) { said("a word about it") }

    it "raises the finding as a Complaint, saying exactly its message" do
      expect { diagnostics.complain(finding, mode: :raise) }
        .to raise_error(described_class::Complaint) {|raised|
          expect(raised.finding).to equal(finding)
          expect(raised.message).to eq("a word about it")
        }
    end

    it "reports every finding when it warns" do
      3.times { diagnostics.complain(finding, mode: :warn) }

      expect(complaints).to eq([finding] * 3)
    end

    it "tallies through the process's throttle, reporting the first with nothing suppressed" do
      throttle = Journeys::Journey::RepeatThrottle.new
      allow(throttle).to receive(:report).and_call_original
      diagnostics.throttling_with(throttle) { 3.times { diagnostics.complain(finding, mode: :tally) } }

      expect(throttle).to have_received(:report).with(finding.key).exactly(3).times
      expect(complaints).to eq([finding.with(suppressed: 0)])
    end
  end

  describe "tallying with a throttle for a block" do
    let(:throttle) { Journeys::Journey::RepeatThrottle.new }

    it "tallies there while the block runs" do
      seen = diagnostics.throttling_with(throttle) { diagnostics.throttle }

      expect(seen).to equal(throttle)
    end

    it "tallies where it did before once the block ends, however it ends" do
      standing = diagnostics.throttle
      expect { diagnostics.throttling_with(throttle) { raise "kaput" } }.to raise_error("kaput")

      expect(diagnostics.throttle).to equal(standing)
    end
  end

  # ADR-0043: a finding's fingerprint holds names, never an instance, so how
  # often a guarded process reports is a property of its code, not its
  # traffic. Each re-asking run asks under an instance of its own.
  describe "a guarded process cannot be flooded" do
    let(:reasking_class) do
      Class.new do
        include Journeys::Journey
        def self.name = "ReaskFloodProbe"

        attr_accessor :message_id

        stage def stamp = 100.times { need(:summary, message_id) }

        need(:summary) { :same }
      end
    end

    let(:payload_naming_class) do
      Class.new do
        include Journeys::Journey
        def self.name = "PayloadNamingProbe"

        attr_accessor :payload_name

        stage def hand_over = enact(payload_name) { :done }

        enact(:listed) { :done }
      end
    end

    def counted(events)
      seen = []
      ambient_listener(->(event, *, **payload) { seen << payload if events.include?(event) })
      seen
    end

    def traversed_guarded(runs)
      diagnostics.listeners_for(:guarded).each { ambient_listener(_1) }
      diagnostics.throttling_with(Journeys::Journey::RepeatThrottle.new) do
        runs.times { yield(_1).traverse }
      end
    end

    it "30 runs of a 100-ask loop, each under its own instance, are 30 findings, one fingerprint " \
       "and two reports, the 1st and the 10th; with one fingerprint, 10,000 runs are the decade " \
       "cadence's five releases in 10,000 occurrences" do
      resolutions = counted(%i[need_resolved])
      traversed_guarded(30) {|run| reasking_class.new.tap { _1.message_id = "msg-#{run}" } }

      expect(resolutions.count { _1[:attempt_ask_count] == 2 }).to eq(30)
      expect(complaints.map(&:suppressed)).to eq([0, 8])
      expect(complaints.map(&:key).uniq.sole.subject).to eq(:summary)
      expect((1..10_000).count(&Journeys::Journey::RepeatThrottle::EVERY_DECADE)).to eq(5)
    end

    it "30 runs handing over an undeclared effect named from their payload are one fingerprint, " \
       "subject :undeclared, and two reports" do
      traversed_guarded(30) {|run| payload_naming_class.new.tap { _1.payload_name = "from_payload_#{run}" } }

      expect(complaints.map(&:key).uniq.sole.subject).to eq(:undeclared)
      expect(complaints.map(&:suppressed)).to eq([0, 8])
    end

  end

  describe "wearing a posture on an outfit" do
    let(:parent) { Journeys::Journey::Outfit.null }

    it "records which posture the outfit is checking under" do
      expect(parent.with(diagnostics: :development).posture).to eq(:development)
    end

    it "attaches the posture's listeners on top of the ones already watching" do
      watcher = ->(*) { }
      derived = parent.with(listeners: [watcher])
        .with(diagnostics: :development)

      expect(derived.listeners.first).to equal(watcher)
      expect(derived.listeners.size).to eq(6)
    end

    it "attaches nothing for a posture the outfit already wears" do
      worn = parent.with(diagnostics: :strict)
      derived = worn.with(diagnostics: :strict)

      expect(derived.listeners).to eq(worn.listeners)
      expect(derived.posture).to eq(:strict)
    end

    it "grows a new list, so the posture never reaches the parent's other kin" do
      shared = parent.listeners
      derived = parent.with(diagnostics: :strict)

      expect(parent.listeners).to equal(shared)
      expect(parent.listeners).to be_empty
      expect(derived.listeners).not_to equal(shared)
    end

    it "leaves a derivation that says nothing about diagnostics as it was" do
      derived = parent.with(on_error: :return)

      expect(derived.posture).to be_nil
      expect(derived.listeners).to equal(parent.listeners)
    end
  end
end
