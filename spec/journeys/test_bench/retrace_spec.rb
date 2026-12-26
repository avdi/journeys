# frozen_string_literal: true

require "spec_helper"

# §D.4: replays a travelog to a stage, a checkpoint, or its end, branching
# from a parent declared with from:/at:.
RSpec.describe Journeys::Journey::TestBench::Retrace do
  let(:journey_class) do
    Class.new do
      include Journeys::Journey
      def self.name = "RetraceProbe"

      stage def embark_step = nil
      stage def select_candidates = nil
      stage def call_transcriber = @transcriber_called = true
      stage def apply_results = nil

      attr_reader :transcriber_called
    end
  end

  def a_bench = Journeys::Journey::TestBench.new(registry: Journeys::Journey::TestBench::Registry.new)

  def travelogs = Journeys::Journey::TestBench::Travelogs.for(journey_class)

  def a_scout(bench: a_bench) = Journeys::Journey::TestBench::Scout.new(bench:, journey_class:)

  def subject_maker = -> { journey_class.new }

  def stage_list
    "it declares [:embark, :embark_step, :select_candidates, " \
      ":call_transcriber, :apply_results, :arrive]"
  end

  def retrace_failure_saying(*fragments)
    an_instance_of(Journeys::Journey::TestBench::RetraceFailed)
      .and having_attributes(message: a_string_including(*fragments))
  end

  describe "replaying a two-deep from:/at: chain" do
    it "replays the root, then the middle, then the target travelog in order" do
      travelogs.declare(:root) do |scout|
        scout.traverse(through: :select_candidates)
        scout.checkpoint(:root_checkpoint)
      end
      travelogs.declare(:middle, from: :root, at: :root_checkpoint) do |scout|
        scout.traverse(through: :call_transcriber)
        scout.checkpoint(:middle_checkpoint)
      end
      travelogs.declare(:leaf, from: :middle, at: :middle_checkpoint) do |scout|
        scout.checkpoint(:leaf_checkpoint)
      end

      scout = a_scout
      described_class.new(scout:, travelogs:, target: :leaf_checkpoint, travelog: :leaf,
                          subject: subject_maker).call

      expect(scout.journal.crossings(kind: :checkpoint).map(&:key))
        .to eq(%i[root_checkpoint middle_checkpoint leaf_checkpoint])
      expect(scout.journey.transcriber_called).to be(true)
    end
  end

  # §D.4 point 2: "scout.start(subject.call) unless the body's first verb is
  # start" — deferred rather than checked, since Ruby cannot inspect a block
  # to see which verb comes first (§D.4 point 2, `Scout#start_lazily`).
  describe "lazy start of a bodied root" do
    def exploding_subject = -> { raise "should not be called" }

    it "a body whose first verb is start uses its own journey; the subject thunk is never called" do
      travelogs.declare(:a_story) do |scout|
        scout.start(journey_class.new)
        scout.checkpoint(:midpoint)
      end
      scout = a_scout

      described_class.new(scout:, travelogs:, target: :midpoint, travelog: :a_story,
                          subject: exploding_subject).call

      expect(scout.journey).to be_a(journey_class)
    end

    it "a body whose first verb is something else calls the subject thunk once, first" do
      calls = 0
      travelogs.declare(:a_story) do |scout|
        scout.traverse(through: :embark_step)
        scout.checkpoint(:midpoint)
      end
      scout = a_scout
      counting_subject = lambda {
        calls += 1
        journey_class.new
      }

      described_class.new(scout:, travelogs:, target: :midpoint, travelog: :a_story,
                          subject: counting_subject).call

      expect(calls).to eq(1)
    end

    it "a body that provides then starts is allowed" do
      travelogs.declare(:a_story) do |scout|
        scout.provide(item_repository: :fake)
        scout.start(journey_class.new)
        scout.checkpoint(:midpoint)
      end
      scout = a_scout

      expect {
        described_class.new(scout:, travelogs:, target: :midpoint, travelog: :a_story,
                            subject: subject_maker).call
      }.not_to raise_error
    end

    it "a body that drives a verb, then calls start, raises already started" do
      travelogs.declare(:a_story) do |scout|
        scout.traverse(through: :embark_step)
        scout.start(journey_class.new)
      end
      scout = a_scout

      expect {
        described_class.new(scout:, travelogs:, target: :a_story, subject: subject_maker).call
      }.to raise_error(ArgumentError, /already started/)
    end

    it "an untouched journey still gets a real contract failure, not a NoMethodError on nil" do
      travelogs.declare(:a_story) {|scout| } # rubocop:disable Lint/EmptyBlock -- the no-op body under test
      scout = a_scout

      expect {
        described_class.new(scout:, travelogs:, target: :a_story, subject: subject_maker).call
      }.to raise_error(Journeys::Journey::TestBench::RetraceFailed, /was to finish/)
      expect(scout.journey).to be_a(journey_class) # Retrace#call's own ensure_started! fallback ran
    end

    # By the time the child's body runs, the parent's own body has already
    # driven a journey-needing verb (`traverse`), so `ensure_started!` fired
    # from inside that verb — the root is already started before the child
    # gets a turn.
    it "a child's own start is refused once the parent's driving already started the root" do
      travelogs.declare(:root) do |scout|
        scout.traverse(through: :select_candidates)
        scout.checkpoint(:root_checkpoint)
      end
      travelogs.declare(:child, from: :root, at: :root_checkpoint) do |scout|
        scout.start(journey_class.new)
      end
      scout = a_scout

      expect {
        described_class.new(scout:, travelogs:, target: :child, subject: subject_maker).call
      }.to raise_error(ArgumentError, /already started/)
    end

    it "never touches the subject thunk for a snapshot-form root, unaffected by lazy start" do
      travelogs.declare_snapshot(:parked, at: :apply_results)
      scout = a_scout

      expect {
        described_class.new(scout:, travelogs:, target: :parked, subject: exploding_subject).call
      }.not_to raise_error
      expect(scout.journey.cursor).to eq(:apply_results)
    end
  end

  describe "the contract" do
    it "checkpoint reached: shuts the scout and hands it back, whatever the outcome" do
      travelogs.declare(:a_story) {|scout| scout.checkpoint(:midpoint) }
      scout = a_scout

      result = described_class.new(scout:, travelogs:, target: :midpoint, travelog: :a_story,
                                   subject: subject_maker).call

      expect(result).to be(scout)
    end

    # A stage-name target with no `travelog:` given walks the `:default`
    # travelog — declaring `:default`
    # explicitly is how these fixtures put the journey somewhere specific by
    # the time the target is checked.
    #
    # A journey standing on the target because it genuinely snagged there
    # — as against merely arriving to attempt it for the first time — is
    # constructed by parking it there directly (a snapshot-form root):
    # driving into a fresh snag would have the scout's own per-stage target
    # check throw the moment the cursor *arrives*, before the stage snags.
    it "a stage-name target reached snagged is not reached" do
      travelogs.declare_snapshot(:default, at: :select_candidates, error: "nope")
      scout = a_scout

      expect {
        described_class.new(scout:, travelogs:, target: :select_candidates, subject: subject_maker).call
      }.to raise_error(Journeys::Journey::TestBench::RetraceFailed, /reached :select_candidates snagged/)
    end

    it "a stage-name target never reached fails naming where it ended up" do
      travelogs.declare(:default) {|scout| scout.traverse(through: :embark_step) }
      scout = a_scout

      expect {
        described_class.new(scout:, travelogs:, target: :call_transcriber, subject: subject_maker).call
      }.to raise_error(Journeys::Journey::TestBench::RetraceFailed,
                       /never reached :call_transcriber; at :select_candidates/)
    end

    it "a typo'd stage fails once the walk ends, listing the class's stages" do
      travelogs.declare(:default, &:traverse)
      scout = a_scout

      expect {
        described_class.new(scout:, travelogs:, target: :cal_transcriber, subject: subject_maker).call
      }.to raise_error(retrace_failure_saying(
        "never reached :cal_transcriber; finished. :cal_transcriber is not a stage of RetraceProbe (#{stage_list})"
      ))
    end

    it ":finished keeps its own refusal" do
      scout = a_scout

      expect {
        described_class.new(scout:, travelogs:, target: :finished, subject: subject_maker).call
      }.to raise_error(Journeys::Journey::StageError, /finished.*not a stage it stops on/)
    end

    it "a travelog with ends_at: that stops short fails naming the actual outcome" do
      travelogs.declare(:falls_short_of_ends_at, ends_at: :call_transcriber) do |scout|
        scout.traverse(through: :embark_step)
      end
      scout = a_scout

      expect {
        described_class.new(scout:, travelogs:, target: :falls_short_of_ends_at, subject: subject_maker).call
      }.to raise_error(
        Journeys::Journey::TestBench::RetraceFailed,
        /was to end at :call_transcriber; at :select_candidates instead/
      )
    end

    it "a travelog with no ends_at: that does not finish fails naming the actual outcome" do
      travelogs.declare(:falls_short_of_finish) {|scout| scout.traverse(through: :embark_step) }
      scout = a_scout

      expect {
        described_class.new(scout:, travelogs:, target: :falls_short_of_finish, subject: subject_maker).call
      }.to raise_error(
        Journeys::Journey::TestBench::RetraceFailed,
        /was to finish; at :select_candidates instead/
      )
    end

    it "retracing with no target runs :default to the end" do
      scout = a_scout

      described_class.new(scout:, travelogs:, target: nil, subject: subject_maker).call

      expect(scout.journey).to be_finished
    end

    it "retracing a bare travelog name (no to:) runs it to its own end" do
      travelogs.declare(:whole_story, &:traverse)
      scout = a_scout

      described_class.new(scout:, travelogs:, target: :whole_story, subject: subject_maker).call

      expect(scout.journey).to be_finished
    end

    it "raises RetraceFailed, a StandardError not a journey StageError, carrying stage/outcome/journal" do
      travelogs.declare(:default) {|scout| scout.traverse(through: :embark_step) }
      scout = a_scout

      begin
        described_class.new(scout:, travelogs:, target: :call_transcriber, subject: subject_maker).call
      rescue Journeys::Journey::TestBench::RetraceFailed => failure
        expect(failure).to be_a(StandardError)
        expect(failure).not_to be_a(Journeys::Journey::StageError)
        expect(failure.stage).to eq(:select_candidates)
        expect(failure.outcome).to eq(:running)
        expect(failure.journal).to be(scout.journal)
      else
        raise "expected RetraceFailed"
      end
    end

    # A reader chasing "snagged at :x" off a RetraceFailed used to have to go
    # find the actual exception on scout.journal/scout.outcome themselves;
    # chained as this error's own `cause:`, it now shows up in the same
    # "Caused by:" block Ruby already prints for a raise inside a rescue.
    # The target is the stage *after* the one that raises: reaching a bare
    # stage-name target parks the drive on it, ready for `continue`, so the
    # target stage is never itself attempted during the replay — only an
    # earlier stage the replay drives through for real can be the one that
    # actually snags.
    it "chains the exception that actually snagged an earlier stage as its own cause" do
      snagging_class = Class.new do
        include Journeys::Journey
        def self.name = "SnaggingProbe"

        stage def embark_step = nil
        stage def select_candidates = raise(ArgumentError, "card declined")
        stage def call_transcriber = nil
      end
      snagging_travelogs = Journeys::Journey::TestBench::Travelogs.for(snagging_class)
      snagging_travelogs.declare(:default, &:traverse)
      scout = Journeys::Journey::TestBench::Scout.new(bench: a_bench, journey_class: snagging_class)

      begin
        described_class.new(scout:, travelogs: snagging_travelogs, target: :call_transcriber,
                            subject: -> { snagging_class.new }).call
      rescue Journeys::Journey::TestBench::RetraceFailed => failure
        expect(failure.message).to match(/never reached :call_transcriber; snagged at :select_candidates/)
        expect(failure.cause).to be_a(ArgumentError)
        expect(failure.cause.message).to eq("card declined")
      else
        raise "expected RetraceFailed"
      end
    end

    # A snapshot-form root's `error:` may be any value the class chose —
    # never necessarily a real exception — and `raise` refuses a `cause:`
    # that is not one.
    it "chains no cause when the snag's own error is not an Exception" do
      travelogs.declare_snapshot(:default, at: :select_candidates, error: "nope")
      scout = a_scout

      begin
        described_class.new(scout:, travelogs:, target: :select_candidates, subject: subject_maker).call
      rescue Journeys::Journey::TestBench::RetraceFailed => failure
        expect(failure.cause).to be_nil
      else
        raise "expected RetraceFailed"
      end
    end
  end

  describe "the snapshot-form root" do
    it "parks through Waypoint#park and starts the scout there" do
      travelogs.declare_snapshot(:parked, at: :apply_results)
      scout = a_scout

      described_class.new(scout:, travelogs:, target: :parked, subject: subject_maker).call

      expect(scout.journey.cursor).to eq(:apply_results)
    end
  end

  # §D.4: `travelog:` disambiguates a bare stage-name target — the piece of
  # information "retrace(travelog: :a_merge, to: :embark)" assumes is available.
  describe "travelog: disambiguating a bare stage-name target" do
    # A bare stage name belongs to whichever travelog `travelog:` names,
    # reached here through the travelog body's own bounded
    # `traverse(through:)` rather than an explicit `checkpoint` call.
    it "a bare stage name with travelog: walks the named travelog, not :default" do
      travelogs.declare(:default) {|scout| scout.traverse(through: :embark_step) }
      travelogs.declare(:a_merge) {|scout| scout.traverse(through: :call_transcriber) }
      scout = a_scout

      described_class.new(scout:, travelogs:, target: :call_transcriber, travelog: :a_merge,
                          subject: subject_maker).call

      expect(scout.journey.log).to eq(%w[embark embark_step select_candidates])
      # The target check (§D.4) fires on `journey.cursor == target_stage`,
      # checked after each stage — the cursor stands ON :call_transcriber, about to
      # attempt it, the moment :select_candidates commits; :call_transcriber's own
      # body never runs to reach a bare stage-name target, unlike an
      # explicit checkpoint the body itself records.
      expect(scout.journey.cursor).to eq(:call_transcriber)
      expect(scout.journey.transcriber_called).to be_nil
    end

    it "a stage never reached on the named travelog still fails, not runs to its end" do
      travelogs.declare(:a_merge) {|scout| scout.traverse(through: :embark_step) }
      scout = a_scout

      expect {
        described_class.new(scout:, travelogs:, target: :call_transcriber, travelog: :a_merge,
                            subject: subject_maker).call
      }.to raise_error(Journeys::Journey::TestBench::RetraceFailed, /never reached :call_transcriber/)
    end

    it "travelog: with no target walks the named travelog to its own end" do
      travelogs.declare(:default) {|scout| scout.traverse(through: :embark_step) }
      travelogs.declare(:a_merge, &:traverse)
      scout = a_scout

      described_class.new(scout:, travelogs:, target: nil, travelog: :a_merge,
                          subject: subject_maker).call

      expect(scout.journey).to be_finished
    end

    it "a declared travelog name as target needs no travelog: and none conflicts" do
      travelogs.declare(:a_merge, &:traverse)
      scout = a_scout

      described_class.new(scout:, travelogs:, target: :a_merge, travelog: :a_merge,
                          subject: subject_maker).call

      expect(scout.journey).to be_finished
    end

    it "travelog: disagreeing with a declared-travelog target raises" do
      travelogs.declare(:a_merge, &:traverse)
      travelogs.declare(:nothing_contested, &:traverse)
      scout = a_scout

      expect {
        described_class.new(scout:, travelogs:, target: :a_merge, travelog: :nothing_contested,
                            subject: subject_maker).call
      }.to raise_error(ArgumentError, /named travelog :nothing_contested.*:a_merge.*belongs to :a_merge/)
    end

    it "a checkpoint the travelog in play lays down is reached by walking it" do
      travelogs.declare(:a_merge) {|scout| scout.checkpoint(:two_contested) }
      scout = a_scout

      described_class.new(scout:, travelogs:, target: :two_contested, travelog: :a_merge,
                          subject: subject_maker).call

      expect(scout.journal.crossings(kind: :checkpoint).map(&:key)).to eq(%i[two_contested])
    end

    # ADR-0030: a checkpoint target is only ever looked for on the walk of
    # the travelog in play, so a checkpoint another travelog lays down is
    # never reached, and the failure names how to reach it.
    it "a checkpoint another travelog lays down fails the walk, naming how to reach it" do
      travelogs.declare(:a_merge) {|scout| scout.checkpoint(:two_contested) }
      travelogs.declare(:nothing_contested, &:traverse)
      scout = a_scout

      expect {
        described_class.new(scout:, travelogs:, target: :two_contested, travelog: :nothing_contested,
                            subject: subject_maker).call
      }.to raise_error(retrace_failure_saying(
        "travelog :nothing_contested never reached :two_contested; finished. ",
        ":two_contested is not a stage of RetraceProbe (#{stage_list})",
        "travelog :nothing_contested did not checkpoint it on this walk; ",
        "retrace that travelog with travelog:, to: :two_contested"
      ))
    end
  end

  # §B: `:default` is always a valid target/travelog, declared or not — a
  # `Travelogs#fetch`/`#declared?` concern (`travelogs_spec.rb`), exercised
  # here through the two ways `Retrace` itself can be told to use it.
  describe ":default when nothing has declared it" do
    it "target: :default, a declared travelog's name, walks the implicit one to its end" do
      scout = a_scout

      described_class.new(scout:, travelogs:, target: :default, subject: subject_maker).call

      expect(scout.journey).to be_finished
    end

    it "travelog: :default with a bare stage-name target walks the implicit one to that stage" do
      scout = a_scout

      described_class.new(scout:, travelogs:, target: :embark_step, travelog: :default,
                          subject: subject_maker).call

      expect(scout.journey.cursor).to eq(:embark_step)
    end
  end

  describe "a travelog body runs only when retraced" do
    it "leaves a body that would fail alone while another travelog is walked" do
      travelogs.declare(:broken) {|scout| scout.checkpoint(scout.traverse.upcase) }
      scout = a_scout

      described_class.new(scout:, travelogs:, target: :embark_step, subject: subject_maker).call

      expect(scout.journey.cursor).to eq(:embark_step)
    end
  end

  describe "branching" do
    it "starts a branch at a stage of the class, the parent stopped before running it" do
      travelogs.declare(:root, &:traverse)
      travelogs.declare(:branch, from: :root, at: :call_transcriber, ends_at: :apply_results, &:continue)
      scout = a_scout

      described_class.new(scout:, travelogs:, target: :branch, subject: subject_maker).call

      expect(scout.journey.log).to eq(%w[embark embark_step select_candidates call_transcriber])
      expect(scout.journey.cursor).to eq(:apply_results)
      expect(scout.journey.transcriber_called).to be(true)
    end

    it "fails when the parent never reaches the stage the branch starts at" do
      travelogs.declare(:root) {|scout| scout.traverse(through: :embark_step) }
      travelogs.declare(:branch, from: :root, at: :call_transcriber, &:traverse)
      scout = a_scout

      expect {
        described_class.new(scout:, travelogs:, target: :branch, subject: subject_maker).call
      }.to raise_error(Journeys::Journey::TestBench::RetraceFailed,
                       /travelog :root never reached :call_transcriber; at :select_candidates/)
    end

    it "fails when the parent never lays down the checkpoint the branch starts at" do
      travelogs.declare(:root, &:traverse)
      travelogs.declare(:branch, from: :root, at: :nowhere, &:traverse)
      scout = a_scout

      expect {
        described_class.new(scout:, travelogs:, target: :branch, subject: subject_maker).call
      }.to raise_error(retrace_failure_saying(
        "travelog :root never reached :nowhere; finished. ",
        ":nowhere is not a stage of RetraceProbe (#{stage_list})",
        "travelog :root did not checkpoint it on this walk, so travelog :branch cannot branch from it"
      ))
    end

    it "never runs the branch body when the parent misses a stage branch point" do
      travelogs.declare(:root) {|scout| scout.traverse(through: :embark_step) }
      travelogs.declare(:branch, from: :root, at: :call_transcriber) { raise "child ran" }
      scout = a_scout

      expect {
        described_class.new(scout:, travelogs:, target: :branch, subject: subject_maker).call
      }.to raise_error(Journeys::Journey::TestBench::RetraceFailed, /never reached :call_transcriber/)
    end

    it "starts a branch from a snapshot parent at the stage it parks on" do
      travelogs.declare_snapshot(:parked, at: :call_transcriber)
      travelogs.declare(:at_the_park, from: :parked, at: :call_transcriber, ends_at: :apply_results, &:continue)
      scout = a_scout

      described_class.new(scout:, travelogs:, target: :at_the_park, subject: subject_maker).call

      expect(scout.journey.cursor).to eq(:apply_results)
      expect(scout.journey.transcriber_called).to be(true)
    end

    it "never runs the branch body when the parent stands snagged on the stage it starts at" do
      travelogs.declare_snapshot(:root, at: :call_transcriber, error: "rate limited")
      travelogs.declare(:branch, from: :root, at: :call_transcriber) { raise "child ran" }
      scout = a_scout

      expect {
        described_class.new(scout:, travelogs:, target: :branch, subject: subject_maker).call
      }.to raise_error(Journeys::Journey::TestBench::RetraceFailed,
                       /travelog :root reached :call_transcriber snagged/)
    end

    it "never runs the branch body when the parent misses a checkpoint branch point" do
      travelogs.declare(:root, &:traverse)
      travelogs.declare(:branch, from: :root, at: :nowhere) { raise "child ran" }
      scout = a_scout

      expect {
        described_class.new(scout:, travelogs:, target: :branch, subject: subject_maker).call
      }.to raise_error(Journeys::Journey::TestBench::RetraceFailed, /never reached :nowhere/)
    end

    # `from:` names the immediate parent: a checkpoint only the grandparent
    # lays down is not on the parent's walk.
    it "fails a branch at a checkpoint only its grandparent lays down" do
      travelogs.declare(:root) do |scout|
        scout.checkpoint(:root_checkpoint)
        scout.traverse
      end
      travelogs.declare(:middle, from: :root, at: :root_checkpoint, &:traverse)
      travelogs.declare(:leaf, from: :middle, at: :root_checkpoint, &:traverse)
      scout = a_scout

      expect {
        described_class.new(scout:, travelogs:, target: :leaf, subject: subject_maker).call
      }.to raise_error(Journeys::Journey::TestBench::RetraceFailed,
                       /:middle never reached :root_checkpoint.*so travelog :leaf cannot branch from it/)
    end

    it "lets two travelogs lay down the same checkpoint name, each reached through its own travelog" do
      travelogs.declare(:one) do |scout|
        scout.checkpoint(:shared)
        scout.traverse
      end
      travelogs.declare(:two) do |scout|
        scout.traverse(through: :embark_step)
        scout.checkpoint(:shared)
        scout.traverse
      end
      first = a_scout
      second = a_scout

      described_class.new(scout: first, travelogs:, target: :shared,
                          travelog: :two, subject: subject_maker).call
      described_class.new(scout: second, travelogs:, target: :shared,
                          travelog: :one, subject: subject_maker).call

      expect([first.journey.cursor, second.journey.cursor]).to eq(%i[select_candidates embark])
    end

    it "fails the retrace of a body that checkpoints a stage name" do
      travelogs.declare(:a_story) {|scout| scout.checkpoint(:call_transcriber) }
      scout = a_scout

      expect {
        described_class.new(scout:, travelogs:, target: :a_story, subject: subject_maker).call
      }.to raise_error(ArgumentError,
                       /checkpoint :call_transcriber is a stage of RetraceProbe; stage names are implicit/)
    end
  end

  describe "over a group's layer" do
    let(:outer) { travelogs.child(scope: scope_named("outer")) }
    let(:inner) { outer.child(scope: scope_named("inner")) }
    let(:sibling) { outer.child(scope: scope_named("sibling")) }

    def scope_named(label) = Journeys::Journey::TestBench::Travelogs::GroupLabel.new(label:)

    it "walks the parent a branch saw where it was declared, past a nearer shadow" do
      outer.declare(:walked_root_984) {|scout| scout.checkpoint(:outer_root_checkpoint) }
      outer.declare(:walked_branch_984, from: :walked_root_984, at: :outer_root_checkpoint) do |scout|
        scout.checkpoint(:branch_checkpoint)
        scout.traverse
      end
      inner.declare(:walked_root_984) {|scout| scout.checkpoint(:shadow_checkpoint) }
      scout = a_scout

      described_class.new(scout:, travelogs: inner, target: nil,
                          travelog: :walked_branch_984, subject: subject_maker).call

      expect(scout.journal.crossings(kind: :checkpoint).map(&:key)).to eq(%i[
        outer_root_checkpoint branch_checkpoint
      ])
    end

    it "refuses a sibling's travelog before the scout starts" do
      inner.declare(:inner_only_984, &:traverse)
      scout = a_scout

      expect {
        described_class.new(scout:, travelogs: sibling, target: nil, travelog: :inner_only_984,
                            subject: subject_maker).call
      }.to raise_error(ArgumentError,
                       /\Ano travelog :inner_only_984 visible from sibling; it is declared in inner\./)
      expect(scout.journey).to be_nil
    end
  end

  # A body that never starts its journey reaches a stage target only once
  # `Retrace` starts it for the contract, after the link's target is cleared.
  describe "a body that never starts its journey, retraced to the opening stage" do
    it "stands on the opening stage" do
      travelogs.declare(:quiet) {|scout| scout.provide(item_repository: :fake) }
      scout = a_scout

      described_class.new(scout:, travelogs:, target: :embark,
                          travelog: :quiet, subject: subject_maker).call

      expect(scout.journey.cursor).to eq(:embark)
    end
  end

  # Entry §19/§20: a fresh journey's cursor already stands on its opening
  # stage, so this target is never reached by `:stage_committed` —
  # `Scout#start` itself catches it, with nothing yet run, rather than
  # needing a dedicated `checkpoint`-before-`traverse` travelog to stand in
  # for the itinerary's own start.
  describe "a bare stage-name target naming the itinerary's own opening stage" do
    it "reaches it directly, having run nothing" do
      scout = a_scout

      described_class.new(scout:, travelogs:, target: :embark, subject: subject_maker).call

      expect(scout.journey.cursor).to eq(:embark)
      expect(scout.journal.crossings).to be_empty
    end
  end
end
