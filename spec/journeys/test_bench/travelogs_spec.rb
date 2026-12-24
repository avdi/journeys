# frozen_string_literal: true

require "spec_helper"

# §D.4: a named story of one walk of a journey class, and the collection
# that keeps a class's travelogs.
RSpec.describe Journeys::Journey::TestBench::Travelogs do
  subject(:travelogs) { described_class.for(journey_class) }

  let(:journey_class) do
    Class.new do
      include Journeys::Journey
      def self.name = "TravelogProbe"

      snapshot :driven

      stage def embark_step = nil
      stage def call_transcriber = @driven = true
    end
  end

  describe "#for" do
    it "creates on first ask, and returns the same instance thereafter" do
      expect(described_class.for(journey_class)).to be(travelogs)
    end

    it "is a different instance for a different class" do
      other = Class.new { include Journeys::Journey }

      expect(described_class.for(other)).not_to be(travelogs)
    end
  end

  it "leaves each layer's own answers to ClassLayer and GroupLayer" do
    expect { described_class.new(journey_class:).class_layer }.to raise_error(NotImplementedError)
  end

  describe "#declare / #fetch / #declared?" do
    it "declares a bodied travelog, fetchable by name" do
      travelogs.declare(:a_story, &:traverse)

      expect(travelogs.declared?(:a_story)).to be(true)
      expect(travelogs.fetch(:a_story).journey_class).to eq(journey_class)
    end

    it "refuses a name already declared" do
      travelogs.declare(:a_story, &:traverse)

      expect { travelogs.declare(:a_story, &:traverse) }
        .to raise_error(ArgumentError, /a_story.*already declared/)
    end

    it "raises fetching a name nothing declared" do
      expect { travelogs.fetch(:nothing) }.to raise_error(ArgumentError, /nothing/)
    end

    it "refuses a travelog with no body" do
      expect { travelogs.declare(:a_story) }
        .to raise_error(ArgumentError, /travelog :a_story has no body; add a do … end block/)

      expect(travelogs.declared?(:a_story)).to be(false)
    end
  end

  describe "#declare with from: and at:" do
    it "records the parent and the branch point" do
      travelogs.declare(:root, &:traverse)
      travelogs.declare(:branch, from: :root, at: :midpoint, &:continue)

      branch = travelogs.fetch(:branch)
      expect([branch.from, branch.at]).to eq(%i[root midpoint])
    end

    it "runs no body at declare time" do
      travelogs.declare(:root) { raise "ran at declare time" }

      expect { travelogs.declare(:branch, from: :root, at: :midpoint, &:continue) }.not_to raise_error
    end

    it "refuses a parent nothing declared, naming from: as a travelog" do
      expect { travelogs.declare(:branch, from: :nowhere, at: :midpoint, &:continue) }
        .to raise_error(ArgumentError, /branches from :nowhere, which is not declared for TravelogProbe/)
      expect { travelogs.declare(:branch, from: :nowhere, at: :midpoint, &:continue) }
        .to raise_error(ArgumentError, /from: names a travelog, not a checkpoint/)

      expect(travelogs.declared?(:branch)).to be(false)
    end

    it "refuses an undeclared parent before a missing at:" do
      expect { travelogs.declare(:branch, from: :two_contested, &:continue) }
        .to raise_error(ArgumentError, /branches from :two_contested, which is not declared/)
    end

    it "refuses from: without at:" do
      travelogs.declare(:root, &:traverse)

      expect { travelogs.declare(:branch, from: :root, &:continue) }
        .to raise_error(ArgumentError, /travelog :branch branches from :root without at:/)
    end

    it "refuses at: without from:" do
      expect { travelogs.declare(:branch, at: :midpoint, &:continue) }
        .to raise_error(ArgumentError, /travelog :branch names at: :midpoint without from:/)
      expect { travelogs.declare(:branch, at: :midpoint, &:continue) }
        .to raise_error(ArgumentError, /a literal starting state takes snapshot: beside at:/)
    end

    it "refuses a branch from a snapshot travelog anywhere but where it parks" do
      travelogs.declare_snapshot(:parked, at: :call_transcriber)

      expect { travelogs.declare(:branch, from: :parked, at: :embark_step, &:continue) }
        .to raise_error(ArgumentError, /:parked is a snapshot parked at :call_transcriber; a branch from it/)
      expect { travelogs.declare(:at_the_park, from: :parked, at: :call_transcriber, &:continue) }.not_to raise_error
    end

    it "refuses a branch at :finished" do
      travelogs.declare(:root, &:traverse)

      expect { travelogs.declare(:branch, from: :root, at: :finished, &:continue) }
        .to raise_error(ArgumentError, /at :finished; :finished is where a scout ends/)
    end

    it "accepts from: :default with nothing declaring :default" do
      travelogs.declare(:branch, from: :default, at: :call_transcriber, &:continue)

      expect(travelogs.fetch(:branch).from).to eq(:default)
    end
  end

  describe "#lineage_of" do
    it "answers the travelog and its ancestors, root first" do
      travelogs.declare(:root, &:traverse)
      travelogs.declare(:middle, from: :root, at: :embark_step, &:traverse)
      travelogs.declare(:leaf, from: :middle, at: :call_transcriber, &:traverse)

      expect(travelogs.lineage_of(travelogs.fetch(:leaf)).map(&:name)).to eq(%i[root middle leaf])
    end
  end

  describe "#declare_snapshot" do
    it "declares a snapshot-form travelog with no body" do
      travelogs.declare_snapshot(:parked, at: :call_transcriber, members: { driven: true })

      travelog = travelogs.fetch(:parked)
      expect(travelog.body).to be_nil
      expect(travelog.snapshot).to be_a(Journeys::Journey::Waypoint)
      expect(travelog.at).to eq(:call_transcriber)
    end

    # The class is known at declare time, so this is caught here rather than
    # waiting for an example to retrace the travelog and hit Waypoint#park's
    # own, later check.
    it "refuses a member the journey class never declared" do
      expect {
        travelogs.declare_snapshot(:parked, at: :call_transcriber, members: { bogus: 1 })
      }.to raise_error(ArgumentError, /declares no snapshot member :bogus/)

      expect(travelogs.declared?(:parked)).to be(false)
    end
  end

  # §B: "the implicit travelog every journey class has" — `fetch` and
  # `declared?` both special-case `:default` as always present, declared or
  # not, matching what `#default` (below) already gets right on its own.
  describe "#fetch(:default) / #declared?(:default) before anything vivifies it" do
    it "fetch(:default) returns the auto-vivified default, and does not raise" do
      expect(travelogs.fetch(:default)).to eq(travelogs.default)
    end

    it "declared?(:default) is true" do
      expect(travelogs.declared?(:default)).to be(true)
    end

    it "declare(:default) called first replaces the implicit one" do
      travelogs.declare(:default) {|scout| scout.checkpoint(:custom_default) }

      expect(travelogs.fetch(:default).body.call(double_scout)).to eq(:custom_default)
    end

    it "declare(:default) called after fetch(:default) has already vivified it raises" do
      travelogs.fetch(:default)

      expect { travelogs.declare(:default, &:traverse) }
        .to raise_error(ArgumentError, /default.*already declared/)
    end

    # `declared?` is a pure predicate — `name.to_sym == :default ||
    # @travelogs.key?(...)` — with no side effect on the raw hash
    # `assert_not_declared!` reads; only `fetch`'s `default` fallback
    # actually vivifies the implicit travelog into it. So asking
    # `declared?(:default)` first does not, on its own, block a later
    # explicit `declare(:default)` the way asking `fetch(:default)` first
    # does, above — confirmed here rather than assumed.
    it "declare(:default) still succeeds after only declared?(:default) was asked" do
      travelogs.declared?(:default)

      expect { travelogs.declare(:default, &:traverse) }.not_to raise_error
    end

    def double_scout
      Class.new {
        def checkpoint(name) = name
      }.new
    end
  end

  describe "a child layer" do
    let(:outer) { child_of(travelogs, "outer group") }
    let(:left) { child_of(outer, "left group") }
    let(:right) { child_of(outer, "right group") }

    def child_of(layer, label) = layer.child(scope: described_class::GroupLabel.new(label:))

    def stale_scope(label)
      Data.define(:label) {
        def live? = false
        def to_s = label
      }.new(label:)
    end

    def refusal_of
      yield
      nil
    rescue ArgumentError => refusal
      refusal.message
    end

    it "finds its own declarations and every enclosing layer's; an enclosing layer never finds a child's" do
      travelogs.declare(:on_the_class_984, &:traverse)
      outer.declare(:in_outer_984, &:traverse)
      left.declare(:in_left_984, &:traverse)

      expect(left.fetch(:on_the_class_984)).to be(travelogs.fetch(:on_the_class_984))
      expect(left.fetch(:in_outer_984)).to be(outer.fetch(:in_outer_984))
      expect([left.declared?(:in_left_984), left.declared?(:in_outer_984)]).to eq([true, true])
      expect(outer.declared?(:in_left_984)).to be(false)
      expect(travelogs.declared?(:in_outer_984)).to be(false)
    end

    it "lets sibling layers each declare the same name, each finding its own" do
      left.declare(:same_984, ends_at: :embark_step, &:traverse)
      right.declare(:same_984, ends_at: :call_transcriber, &:traverse)

      expect(left.fetch(:same_984).ends_at).to eq(:embark_step)
      expect(right.fetch(:same_984).ends_at).to eq(:call_transcriber)
    end

    it "shadows an enclosing layer's name for itself, leaving the enclosing layer its own" do
      outer.declare(:shadowed_984, ends_at: :embark_step, &:traverse)
      left.declare(:shadowed_984, ends_at: :call_transcriber, &:traverse)

      expect(left.fetch(:shadowed_984).ends_at).to eq(:call_transcriber)
      expect(outer.fetch(:shadowed_984).ends_at).to eq(:embark_step)
    end

    it "resolves a sibling's name and an enclosing layer's name to the enclosing layer's" do
      outer.declare(:twice_984, &:traverse)
      left.declare(:twice_984, &:traverse)

      expect(right.fetch(:twice_984)).to be(outer.fetch(:twice_984))
    end

    it "names a sibling layer made later out of sight, still finding the class's travelog" do
      travelogs.declare(:late_984, ends_at: :embark_step, &:traverse)
      resolved = left.fetch(:late_984)
      late = child_of(outer, "late group")
      late.declare(:late_984, ends_at: :call_transcriber, &:traverse)

      expect(left.fetch(:late_984)).to be(resolved)
      expect(late.fetch(:late_984).ends_at).to eq(:call_transcriber)
      expect(left.declared_out_of_sight(:late_984)).to eq(["late group"])
    end

    it "refuses a name it already declares, naming its group" do
      left.declare(:once_984, &:traverse)

      expect(refusal_of { left.declare(:once_984, &:traverse) })
        .to include("travelog :once_984 is already declared in this group (left group)")
    end

    describe "fetching a travelog it cannot see" do
      before { left.declare(:hidden_984, &:traverse) }

      it "names the group that declares it" do
        message = refusal_of { right.fetch(:hidden_984) }

        expect(message).to include(
          "no travelog :hidden_984 visible from right group", "declared in left group"
        )
        expect(right.declared?(:hidden_984)).to be(false)
      end

      it "keeps the class's wording for a name declared nowhere" do
        expect(refusal_of { right.fetch(:nothing_984) })
          .to include("no travelog :nothing_984 for TravelogProbe")
        expect(refusal_of { right.fetch("nothing_984") })
          .to include('no travelog "nothing_984" for TravelogProbe')
      end

      it "keeps the class's wording on the class's own layer" do
        message = refusal_of { travelogs.fetch(:hidden_984) }

        expect(message).to include("no travelog :hidden_984 for TravelogProbe")
        expect(message).not_to include("visible")
      end

      it "never names a group no longer live" do
        stale = travelogs.child(scope: stale_scope("stale group"))
        stale.declare(:stale_only_984, &:traverse)

        expect(refusal_of { right.fetch(:stale_only_984) })
          .to include("no travelog :stale_only_984 for TravelogProbe")
        expect(right.declared_out_of_sight(:stale_only_984)).to eq([])
      end
    end

    describe "branching with from:" do
      it "refuses a parent it cannot see, naming the group that declares it" do
        left.declare(:left_root_984, &:traverse)

        message = refusal_of {
          right.declare(:right_branch_984, from: :left_root_984, at: :call_transcriber, &:continue)
        }

        expect(message).to include(
          "travelog :right_branch_984 branches from :left_root_984, which is not visible from this group",
          ":left_root_984 is declared in left group"
        )
      end

      it "keeps the class's wording for a parent declared nowhere" do
        expect(refusal_of { right.declare(:orphan_984, from: :nowhere_984, at: :call_transcriber, &:continue) })
          .to include("branches from :nowhere_984, which is not declared for TravelogProbe")
      end

      it "binds the parent it sees where the branch is declared, whatever shadows it later" do
        outer.declare(:bound_root_984, &:traverse)
        outer.declare(:bound_branch_984, from: :bound_root_984, at: :embark_step, &:continue)
        left.declare(:bound_root_984, &:traverse)

        expect(left.lineage_of(left.fetch(:bound_branch_984)))
          .to match([be(outer.fetch(:bound_root_984)), be(outer.fetch(:bound_branch_984))])
      end

      it "lets a shadow continue the enclosing travelog of its own name" do
        outer.declare(:continued_984, &:traverse)
        left.declare(:continued_984, from: :continued_984, at: :embark_step, &:continue)

        expect(left.lineage_of(left.fetch(:continued_984)))
          .to match([be(outer.fetch(:continued_984)), be(left.fetch(:continued_984))])
      end

      it "refuses a branch from an enclosing layer's snapshot anywhere but where it parks" do
        outer.declare_snapshot(:parked_984, at: :call_transcriber)

        expect(refusal_of { left.declare(:early_984, from: :parked_984, at: :embark_step, &:continue) })
          .to include(":parked_984 is a snapshot parked at :call_transcriber; a branch from it")
        expect { left.declare(:at_park_984, from: :parked_984, at: :call_transcriber, &:continue) }.not_to raise_error
      end
    end

    describe ":default" do
      it "is refused on a child layer, bodied or snapshot" do
        expect(refusal_of { left.declare(:default, &:traverse) })
          .to include("travelog :default belongs to TravelogProbe's own layer, not a group's")
        expect(refusal_of { left.declare_snapshot(:default, at: :call_transcriber) })
          .to include("travelog :default belongs to TravelogProbe's own layer, not a group's")
        expect(left.declared_here?(:default)).to be(false)
      end

      it "is the class layer's, fetched from a child" do
        expect(left.fetch(:default)).to be(travelogs.fetch(:default))
      end

      it "may be a child's from:, binding nothing and walking the class's implicit :default" do
        left.declare(:off_default_984, from: :default, at: :call_transcriber, &:continue)
        branch = left.fetch(:off_default_984)

        expect(branch.parent).to be_nil
        expect(left.lineage_of(branch)).to match([be(travelogs.default), be(branch)])
      end

      it "walks a :default the class layer declares after the branch" do
        left.declare(:off_default_984, from: :default, at: :call_transcriber, &:continue)
        travelogs.declare(:default, ends_at: :call_transcriber, &:traverse)
        branch = left.fetch(:off_default_984)

        expect(left.lineage_of(branch)).to match([be(travelogs.fetch(:default)), be(branch)])
        expect(left.lineage_of(branch).first.ends_at).to eq(:call_transcriber)
      end
    end

    describe "#sees? and #declared_out_of_sight" do
      before do
        outer.declare(:everywhere_984, &:traverse)
        left.declare(:everywhere_984, &:traverse)
        right.declare(:everywhere_984, &:traverse)
      end

      it "sees itself and the layers enclosing it, never a nested or sibling layer" do
        expect([left.sees?(left), left.sees?(outer), left.sees?(travelogs)]).to eq([true, true, true])
        expect([outer.sees?(left), left.sees?(right)]).to eq([false, false])
      end

      it "names the declaring layers out of its sight, in creation order" do
        expect(left.declared_out_of_sight(:everywhere_984)).to eq(["right group"])
        expect(outer.declared_out_of_sight(:everywhere_984)).to eq(["left group", "right group"])
      end

      it "names none on the class layer" do
        expect(travelogs.declared_out_of_sight(:everywhere_984)).to eq([])
      end
    end
  end

  describe "#default" do
    it "provides the implicit travelog every journey class has" do
      default = travelogs.default

      expect(default.name).to eq(:default)
      expect(default.from).to be_nil
      expect(default.ends_at).to be_nil
      expect(default.body).not_to be_nil
    end

    it "is replaced by a file's own :default declaration" do
      travelogs.declare(:default) {|scout| scout.checkpoint(:custom_default) }

      expect(travelogs.default.body.call(double_scout)).to eq(:custom_default)
    end

    def double_scout
      Class.new {
        def checkpoint(name) = name
      }.new
    end
  end
end
