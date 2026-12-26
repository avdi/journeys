# frozen_string_literal: true

require "spec_helper"

# §D.7: one ordered record of everything that crossed a walk's seams.
RSpec.describe Journeys::Journey::TestBench::Journal do
  subject(:journal) { described_class.new }

  def need(name, instance = nil) = Journeys::Journey::Need[name, instance]

  def child_class
    Class.new do
      include Journeys::Journey
      def self.name = "JournalChildProbe"

      stage def only = nil
    end
  end

  def parent_class(child_klass)
    Class.new do
      include Journeys::Journey
      def self.name = "JournalParentProbe"

      define_method(:child_klass) { child_klass }

      stage def embark_step = nil
      stage :run_child
      define_method(:run_child) { excurse(child_klass.new) }
    end
  end

  describe "#record / #crossings" do
    it "keeps crossings in the order they were recorded" do
      journal.record(kind: :need, key: :a)
      journal.record(kind: :need, key: :b)

      expect(journal.crossings.map(&:key)).to eq(%i[a b])
    end

    it "filters by kind and by key" do
      journal.record(kind: :need, key: :a)
      journal.record(kind: :enactment, key: :a)
      journal.record(kind: :need, key: :b)

      expect(journal.crossings(kind: :need).map(&:key)).to eq(%i[a b])
      expect(journal.crossings(key: :a).map(&:kind)).to eq(%i[need enactment])
    end

    it "assigns each crossing a rising sequence number" do
      first = journal.record(kind: :need, key: :a)
      second = journal.record(kind: :need, key: :b)

      expect(second.seq).to be > first.seq
    end
  end

  describe "#needed / #enacted / #excursed" do
    it "#needed answers the last need crossing for a key" do
      journal.record(kind: :need, key: :completion, rung: :registry)
      journal.record(kind: :need, key: :completion, rung: :provided)

      expect(journal.needed(:completion).rung).to eq(:provided)
    end

    it "#needed answers nil for a key never resolved" do
      expect(journal.needed(:nothing)).to be_nil
    end

    it "#enacted answers every enactment crossing for a key" do
      journal.record(kind: :enactment, key: :confirm_items, payload: { args: [], kwargs: { items: [1] } })
      journal.record(kind: :enactment, key: :confirm_items, payload: { args: [], kwargs: { items: [2] } })

      expect(journal.enacted(:confirm_items).map {|c|
        c.payload[:kwargs]
      }).to eq([{ items: [1] }, { items: [2] }])
    end

    it "#excursed answers the last excursion crossing for a key" do
      journal.record(kind: :excursion, key: :selection, payload: { child: :first })
      journal.record(kind: :excursion, key: :selection, payload: { child: :second })

      expect(journal.excursed(:selection).payload[:child]).to eq(:second)
    end
  end

  describe "addresses" do
    let(:need) { Journeys::Journey::Need }

    it "#record splits a Need key into name and instance" do
      crossing = journal.record(kind: :need, key: need[:answer, 3])

      expect(crossing).to have_attributes(key: :answer, name: :answer, instance: 3)
    end

    it "Crossing#written prints name[instance], and the name alone for a bare crossing" do
      expect(journal.record(kind: :need, key: need[:answer, 3]).written).to eq("answer[3]")
      expect(journal.record(kind: :need, key: :answer).written).to eq("answer")
    end

    it "Crossing#written describes a String instance by its length, and matching still reads the instance" do
      crossing = journal.record(kind: :need, key: need[:answer, "a@b.c"])

      expect(crossing.written).to eq("answer[<a String of 5 characters>]")
      expect(journal.needs("answer[a@b.c]")).to eq([crossing])
    end

    it "#crossings(key: :x) matches every instance" do
      journal.record(kind: :need, key: need[:answer, 3])
      journal.record(kind: :need, key: :answer)

      expect(journal.crossings(key: :answer).map(&:instance)).to eq([3, nil])
    end

    it "#crossings matches one instance for an instanced Need" do
      journal.record(kind: :need, key: need[:answer, 3])
      journal.record(kind: :need, key: need[:answer, 4])

      expect(journal.crossings(kind: :need, key: need[:answer, 3]).map(&:instance)).to eq([3])
    end

    it "#needs reads a String key as a written address" do
      journal.record(kind: :need, key: need[:answer, 3])
      journal.record(kind: :need, key: need[:answer, 4])

      expect(journal.needs("answer[3]").map(&:instance)).to eq([3])
      expect(journal.needs("answer").map(&:instance)).to eq([3, 4])
    end

    it "prints an enactment crossing as name[instance]" do
      effect = Journeys::Journey::Effect
      journal.record(kind: :enactment, key: effect[:store_canonical_item, 4711])
      journal.record(kind: :enactment, key: effect[:confirm_items])

      expect(journal.crossings(kind: :enactment).map(&:written)).to eq(%w[
        store_canonical_item[4711] confirm_items
      ])
      expect(journal.enacted("store_canonical_item[4711]").map(&:instance)).to eq([4711])
    end

    it "#needs refuses a String key outside the address grammar" do
      expect { journal.needs("Not A Need") }.to raise_error(ArgumentError, /lowercase snake_case/)
    end

    it "#crossings(key: :x, exact: true) matches only bare crossings" do
      journal.record(kind: :need, key: need[:answer, 3])
      journal.record(kind: :need, key: :answer)

      expect(journal.crossings(key: :answer, exact: true).map(&:instance)).to eq([nil])
    end

    it "#needed answers the last crossing across instances for a bare key" do
      journal.record(kind: :need, key: need[:answer, 3], rung: :provided)
      journal.record(kind: :need, key: need[:answer, 4], rung: :stand_in)

      expect(journal.needed(:answer)).to have_attributes(instance: 4, rung: :stand_in)
    end

    it "#needs answers every matching need crossing, in order" do
      journal.record(kind: :need, key: need[:answer, 3])
      journal.record(kind: :need, key: :other)
      journal.record(kind: :need, key: need[:answer, 4])

      expect(journal.needs(:answer).map(&:instance)).to eq([3, 4])
    end

    it "#last_needed_per_address answers each address's last crossing, in first-seen order" do
      journal.record(kind: :need, key: need[:answer, 3], rung: :stand_in)
      journal.record(kind: :need, key: need[:answer, 4], rung: :stand_in)
      journal.record(kind: :need, key: need[:answer, 3], rung: :provided)

      expect(journal.last_needed_per_address(:answer).map {|crossing| [crossing.instance, crossing.rung] })
        .to eq([[3, :provided], [4, :stand_in]])
    end

    it "#stand_ins_asked prints the written form" do
      journal.stand_in_asked(need[:answer, 2], :upcase)

      expect(journal.stand_ins_asked).to eq([["answer[2]", :upcase]])
    end

    # Pin: the sweep is told names only, so two hand-waved instances of one
    # need collapse to its name.
    it "#hand_waved_in answers names only" do
      journal.record(kind: :need, key: need[:answer, 2], rung: :stand_in)
      journal.record(kind: :need, key: need[:answer, 3], rung: :stand_in)
      trial = journal.record(kind: :trial, key: :ask_all)

      expect(journal.hand_waved_in(trial)).to eq([:answer])
    end

    it "#findings marks a stand-in its ask reached past a declined Time archetype as a time to state" do
      journal.record(kind: :need, key: need[:time_checked], rung: :stand_in, payload: { declined: Time })
      journal.stand_in_asked(need[:time_checked], :iso8601)

      expect(journal.findings.sole.payload).to eq(message: :iso8601, hint: :state_time)
    end

    it "#findings gives a stand-in no hint when its ask declined nothing" do
      journal.record(kind: :need, key: need[:time_checked], rung: :stand_in, payload: {})
      journal.stand_in_asked(need[:time_checked], :iso8601)

      expect(journal.findings.sole.payload).to eq(message: :iso8601)
    end
  end

  describe "the listener half" do
    it "tracks the current stage off stage_started/stage_committed" do
      journal.call(:stage_started, nil, stage: :embark)
      expect(journal.stage).to eq(:embark)

      journal.call(:stage_committed, nil, stage: :call_transcriber)
      expect(journal.stage).to eq(:call_transcriber)
    end

    it "stamps every direct crossing with the stage the journey stood on" do
      journal.call(:stage_started, nil, stage: :call_transcriber)
      journal.record(kind: :need, key: :completion)

      expect(journal.needed(:completion).stage).to eq(:call_transcriber)
    end

    it "translates excursion_started into an :excursion crossing" do
      journal.call(:excursion_started, nil, child: :the_child,
address: :selection, args: [1], kwargs: { a: 2 })

      crossing = journal.excursed(:selection)
      expect(crossing.rung).to eq(:drove)
      expect(crossing.payload).to eq(child: :the_child, args: [1], kwargs: { a: 2 })
    end

    it "tags a child's crossings under the parent's stage, because the journal " \
       "is one listener on an outfit the child derives from" do
      child_klass = child_class
      parent_klass = parent_class(child_klass)
      outfit = Journeys::Journey.ambient_outfit.with(listeners: [journal])
      parent = parent_klass.new

      Journeys::Journey.outfitted(outfit) { parent.traverse }

      # The parent's own :need_resolved-adjacent bookkeeping is not the
      # bench's; what a plain excursion gives the journal for free is the
      # excursion_started crossing itself, stamped with the parent's stage.
      crossing = journal.excursed(:journal_child_probe)
      expect(crossing.stage).to eq(:run_child)
    end
  end

  describe "§E.2: the excursion_started payload's args:/kwargs:" do
    def child_with_args_class
      Class.new do
        include Journeys::Journey
        def self.name = "JournalChildWithArgsProbe"

        def initialize(purpose:) = @purpose = purpose

        stage def only = nil
      end
    end

    it "carries the construction arguments for the class form" do
      child_klass = child_with_args_class
      parent_klass = Class.new do
        include Journeys::Journey
        def self.name = "JournalClassFormParentProbe"

        define_method(:child_klass) { child_klass }
        stage :run_child
        define_method(:run_child) { excurse(child_klass, purpose: :dedup) }
      end
      outfit = Journeys::Journey.ambient_outfit.with(listeners: [journal])

      Journeys::Journey.outfitted(outfit) { parent_klass.new.traverse }

      crossing = journal.excursed(:journal_child_with_args_probe)
      expect(crossing.payload[:args]).to eq([])
      expect(crossing.payload[:kwargs]).to eq(purpose: :dedup)
    end

    it "carries the construction arguments for a declared excursion" do
      child_klass = child_with_args_class
      parent_klass = Class.new do
        include Journeys::Journey
        def self.name = "JournalDeclaredFormParentProbe"

        excursion :fetch_child, child_klass
        stage :run_child
        define_method(:run_child) { fetch_child(purpose: :declared) }
      end
      outfit = Journeys::Journey.ambient_outfit.with(listeners: [journal])

      Journeys::Journey.outfitted(outfit) { parent_klass.new.traverse }

      crossing = journal.excursed(:fetch_child)
      expect(crossing.payload[:kwargs]).to eq(purpose: :declared)
    end

    it "is nil for both in the named block form, where the block built the child itself" do
      child_klass = child_with_args_class
      parent_klass = Class.new do
        include Journeys::Journey
        def self.name = "JournalBlockFormParentProbe"

        define_method(:child_klass) { child_klass }
        stage :run_child
        define_method(:run_child) { excurse(:selection) { child_klass.new(purpose: :inline) } }
      end
      outfit = Journeys::Journey.ambient_outfit.with(listeners: [journal])

      Journeys::Journey.outfitted(outfit) { parent_klass.new.traverse }

      crossing = journal.excursed(:selection)
      expect(crossing.payload[:args]).to be_nil
      expect(crossing.payload[:kwargs]).to be_nil
    end
  end

  describe "#stand_in_asked / #stand_ins_asked" do
    it "records a message asked of a stand-in, in order" do
      journal.stand_in_asked(:completion, :succeeded?)
      journal.stand_in_asked(:completion, :usage)

      expect(journal.stand_ins_asked).to eq([["completion", :succeeded?], ["completion", :usage]])
    end
  end

  describe "#received / #posted" do
    it "#posted answers the walk's own mail-out crossings, filterable by matcher" do
      mail_class = Class.new
      journal.record(kind: :mail_out, payload: { mail: mail_class.new })

      expect(journal.posted.length).to eq(1)
      expect(journal.posted(mail_class).length).to eq(1)
      expect(journal.posted(String)).to be_empty
    end

    it "#received filters the class-only shape a mail_received event carries" do
      mail_class = Class.new
      journal.call(:mail_received, nil, mail_class:, matching: mail_class)

      expect(journal.received(mail_class).length).to eq(1)
      expect(journal.received(String)).to be_empty
    end

    # A journey's own post (Postbox#post's notify) carries no more than the
    # recipient and the class — unlike :mail_out, there is no mail object to
    # hand a listener.
    it "#posted also answers a journey's own mail_posted event, class-only" do
      mail_class = Class.new
      journal.call(:mail_posted, nil, to: :recipient_handle, mail_class:)

      expect(journal.posted(mail_class).length).to eq(1)
      expect(journal.posted(String)).to be_empty
      expect(journal.crossings(kind: :mail_posted).first.payload).to eq(to: :recipient_handle, mail_class:)
    end

    it "keeps a journey's own post and the example's own as distinct crossing kinds" do
      mail_class = Class.new
      journal.record(kind: :mail_out, payload: { mail: mail_class.new })
      journal.call(:mail_posted, nil, to: :recipient_handle, mail_class:)

      expect(journal.posted.length).to eq(2)
      expect(journal.crossings(kind: :mail_out).length).to eq(1)
      expect(journal.crossings(kind: :mail_posted).length).to eq(1)
    end
  end

  describe "#trials" do
    it "returns only :trial-kind crossings, in order" do
      journal.record(kind: :need, key: :a)
      journal.record(kind: :trial, key: :embark, rung: :committed)
      journal.record(kind: :need, key: :b)
      journal.record(kind: :trial, key: :middle, rung: :committed)

      expect(journal.trials.map(&:key)).to eq(%i[embark middle])
    end
  end

  # §G: the needs a trial met with a stand-in or an archetype rather than a real
  # answer, windowed by sequence since the previous trial concluded.
  describe "#hand_waved_in" do
    it "collects stand_in/archetype need keys since the previous trial, deduplicated" do
      journal.record(kind: :need, key: :a, rung: :stand_in)
      first_trial = journal.record(kind: :trial, key: :embark, rung: :committed)
      journal.record(kind: :need, key: :b, rung: :archetype)
      journal.record(kind: :need, key: :b, rung: :archetype)
      journal.record(kind: :need, key: :c, rung: :provided)
      second_trial = journal.record(kind: :trial, key: :middle, rung: :committed)

      expect(journal.hand_waved_in(second_trial)).to eq([:b])
      expect(journal.hand_waved_in(first_trial)).to eq([:a])
    end

    it "excludes a need answered by a rung other than stand_in/archetype" do
      journal.record(kind: :need, key: :provided_key, rung: :provided)
      journal.record(kind: :need, key: :registry_key, rung: :registry)
      trial = journal.record(kind: :trial, key: :embark, rung: :committed)

      expect(journal.hand_waved_in(trial)).to be_empty
    end

    it "starts the very first trial's window from sequence 1" do
      journal.record(kind: :need, key: :a, rung: :stand_in)
      first_trial = journal.record(kind: :trial, key: :embark, rung: :committed)

      expect(journal.hand_waved_in(first_trial)).to eq([:a])
    end

    it "excludes a need crossing from before the previous trial, even if its rung matches" do
      journal.record(kind: :need, key: :old, rung: :stand_in)
      journal.record(kind: :trial, key: :embark, rung: :committed)
      journal.record(kind: :need, key: :new, rung: :stand_in)
      second_trial = journal.record(kind: :trial, key: :middle, rung: :committed)

      expect(journal.hand_waved_in(second_trial)).to eq([:new])
    end
  end

  describe "#findings" do
    def address(name, instance = nil) = Journeys::Journey::Address.new(name:, instance:)

    def scripted(address)
      journal.record(kind: :fault_scripted, key: address, payload: { after_effect: false })
    end

    def unfired = journal.findings.select {|finding| finding.kind == :fault_unfired }

    def provision_unread = journal.findings.select {|finding| finding.kind == :provision_unread }

    it "reports an archetype-answered need" do
      journal.record(kind: :need, key: :candidates, rung: :archetype)

      finding = journal.findings.find {|f| f.kind == :archetype_answered }
      expect(finding.key).to eq(:candidates)
    end

    it "reports a provision nobody read" do
      journal.record(kind: :provision, key: :transcriber, payload: { source: :example })

      finding = journal.findings.find {|f| f.kind == :provision_unread }
      expect(finding.key).to eq(:transcriber)
    end

    it "does not report a provision that was read" do
      journal.record(kind: :provision, key: need(:transcriber), payload: { source: :example })
      journal.record(kind: :need, key: :transcriber, rung: :provided,
                     payload: { provision: need(:transcriber) })

      expect(journal.findings.map(&:kind)).not_to include(:provision_unread)
    end

    it "provision_unread reports a name-level provision when only an instanced one was read" do
      journal.record(kind: :provision, key: need(:x), payload: { source: :example })
      journal.record(kind: :provision, key: need(:x, 3), payload: { source: :example })
      journal.record(kind: :need, key: need(:x, 3), rung: :provided, payload: { provision: need(:x, 3) })

      unread = journal.findings.select {|finding| finding.kind == :provision_unread }
      expect(unread.map {|finding| [finding.key, finding.instance] }).to eq([[:x, nil]])
    end

    it "provision_unread: a travelog provision is read when the example's own answered an ask it covers" do
      journal.record(kind: :provision, key: need(:x, 3), payload: { source: :travelog })
      journal.record(kind: :provision, key: need(:x, 5), payload: { source: :travelog })
      journal.record(kind: :provision, key: need(:x), payload: { source: :example })
      journal.record(kind: :provision, key: need(:x, 4), payload: { source: :example })
      journal.record(kind: :need, key: need(:x, 3), rung: :provided, payload: { provision: need(:x) })

      unread = journal.findings.select {|finding| finding.kind == :provision_unread }
      expect(unread.map(&:instance)).to eq([5, 4])
    end

    it "provision_unread: a provision for x[3] counts as asked when a fault struck x[3]" do
      journal.record(kind: :provision, key: need(:x, 3), payload: { source: :example })
      journal.record(kind: :provision, key: need(:x, 4), payload: { source: :example })
      journal.record(kind: :fault, key: need(:x, 3), payload: { at: :need })

      unread = journal.findings.select {|finding| finding.kind == :provision_unread }
      expect(unread.map(&:instance)).to eq([4])
    end

    it "a finding carries the instance, and its key stays the name" do
      journal.record(kind: :need, key: need(:x, 3), rung: :archetype)

      expect(journal.findings.sole).to have_attributes(kind: :archetype_answered, key: :x, instance: 3,
                                                       reported: "x[3]")
    end

    it "fault_unfired: a script is fired only by a crossing it struck itself" do
      scripted(address(:x, 3))
      scripted(address(:y, 3))
      journal.record(kind: :fault, key: need(:x, 3), payload: { at: :need, scripted: address(:x, 3) })
      journal.record(kind: :fault, key: need(:y, 4), payload: { at: :need, scripted: address(:y) })

      expect(unfired.map {|finding| [finding.key, finding.instance] }).to eq([[:y, 3]])
    end

    it "fault_unfired: a bare script is not fired by its name's instanced one striking" do
      scripted(address(:x))
      scripted(address(:x, 3))
      journal.record(kind: :fault, key: need(:x, 3), payload: { at: :need, scripted: address(:x, 3) })

      expect(unfired.map {|finding| [finding.key, finding.instance] }).to eq([[:x, nil]])
    end

    it "fault_unfired: a bare script is fired by striking an instance of its name" do
      scripted(address(:x))
      journal.record(kind: :fault, key: need(:x, 4), payload: { at: :need, scripted: address(:x) })

      expect(unfired).to be_empty
    end

    it "provision_unread: a bare provision is reported when a fault struck only x[3]" do
      journal.record(kind: :provision, key: need(:x), payload: { source: :example })
      journal.record(kind: :provision, key: need(:x, 3), payload: { source: :example })
      journal.record(kind: :fault, key: need(:x, 3), payload: { at: :need, scripted: address(:x, 3) })

      expect(provision_unread.map {|finding| [finding.key, finding.instance] }).to eq([[:x, nil]])
    end

    it "provision_unread: a bare travelog provision is not shadowed by the example's answer to x[3]" do
      journal.record(kind: :provision, key: need(:x), payload: { source: :travelog })
      journal.record(kind: :provision, key: need(:x, 3), payload: { source: :example })
      journal.record(kind: :need, key: need(:x, 3), rung: :provided, payload: { provision: need(:x, 3) })

      expect(provision_unread.map {|finding| [finding.key, finding.instance] }).to eq([[:x, nil]])
    end

    it "reports an untagged passthrough crossing" do
      journal.record(kind: :passthrough, key: :completion, payload: { untagged: true })

      finding = journal.findings.find {|f| f.kind == :untagged_passthrough }
      expect(finding.key).to eq(:completion)
    end

    it "does not report a tagged passthrough crossing" do
      journal.record(kind: :passthrough, key: :completion)

      expect(journal.findings.map(&:kind)).not_to include(:untagged_passthrough)
    end
  end

  describe "#findings for accompany" do
    def accompany_unread = journal.findings.select {|finding| finding.kind == :accompany_unread }

    it "reports an example's accompany nobody read" do
      journal.record(kind: :accompany, key: :courier, payload: { source: :example })

      expect(accompany_unread.map(&:key)).to eq([:courier])
    end

    it "reports a travelog's accompany nobody read" do
      journal.record(kind: :accompany, key: :courier, payload: { source: :travelog })

      expect(accompany_unread.map(&:key)).to eq([:courier])
    end

    it "does not report an accompany read at :accompanied" do
      journal.record(kind: :accompany, key: :courier, payload: { source: :example })
      journal.record(kind: :companion, key: :courier, rung: :accompanied)

      expect(accompany_unread).to be_empty
    end

    it "does not report an accompany read at :travelog" do
      journal.record(kind: :accompany, key: :courier, payload: { source: :travelog })
      journal.record(kind: :companion, key: :courier, rung: :travelog)

      expect(accompany_unread).to be_empty
    end

    it "still reports an accompany when only the registry answered the name" do
      journal.record(kind: :accompany, key: :courier, payload: { source: :example })
      journal.record(kind: :companion, key: :courier, rung: :registry)

      expect(accompany_unread.map(&:key)).to eq([:courier])
    end

    it "does not report a travelog's accompany the example's own shadowed, once the name was read" do
      journal.record(kind: :accompany, key: :courier, payload: { source: :travelog })
      journal.record(kind: :accompany, key: :courier, payload: { source: :example })
      journal.record(kind: :companion, key: :courier, rung: :accompanied)

      expect(accompany_unread).to be_empty
    end

    it "reports nothing for companion crossings alone" do
      journal.record(kind: :companion, key: :courier, rung: :registry)
      journal.record(kind: :companion, key: :courier, rung: :default)

      expect(journal.findings).to be_empty
    end
  end
end
