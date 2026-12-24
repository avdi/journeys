# frozen_string_literal: true

require "spec_helper"

# §D.5: integrated, every enactment runs; isolated, only passthrough names
# run, and every handover is journaled either way (ADR-0030).
RSpec.describe Journeys::Journey::TestBench::Enactor do
  let(:journey_class) do
    Class.new do
      include Journeys::Journey
      def self.name = "EnactorProbe"

      # The world the action delivers to, outside the journey (ADR-0041).
      def self.deliveries = @deliveries ||= {}.compare_by_identity

      def delivered = self.class.deliveries[self]

      stage def confirm = confirm_items(items: [1, 2])

      enact def confirm_items!(items:) = self.class.deliveries[self] = items
    end
  end

  # :reek:ControlParameter — `integrated:` names which of the bench's own two
  # states the fixture scout starts in.
  def a_scout(integrated:)
    registry = Journeys::Journey::TestBench::Registry.new
    bench = Journeys::Journey::TestBench.new(registry:)
    scout = Journeys::Journey::TestBench::Scout.new(bench:, journey_class:)
    scout.integrate! if integrated
    scout.start(journey_class.new)
    scout
  end

  describe "integrated" do
    it "runs the action for real" do
      scout = a_scout(integrated: true)

      scout.journey.traverse(through: :confirm)

      expect(scout.journey.delivered).to eq([1, 2])
    end

    it "journals the handover at rung :ran" do
      scout = a_scout(integrated: true)

      scout.journey.traverse(through: :confirm)

      crossing = scout.journal.enacted(:confirm_items).sole
      expect(crossing.rung).to eq(:ran)
      expect(crossing.payload).to eq(args: [], kwargs: { items: [1, 2] })
    end
  end

  describe "isolated" do
    it "intercepts: the action never runs" do
      scout = a_scout(integrated: false)

      scout.journey.traverse(through: :confirm)

      expect(scout.journey.delivered).to be_nil
    end

    it "journals the handover at rung :intercepted, with the filed (manifest) payload" do
      scout = a_scout(integrated: false)

      scout.journey.traverse(through: :confirm)

      crossing = scout.journal.enacted(:confirm_items).sole
      expect(crossing.rung).to eq(:intercepted)
      expect(crossing.payload).to eq(args: [], kwargs: { items: [1, 2] })
    end

    it "runs the action for a name the scout passed through" do
      scout = a_scout(integrated: false)
      scout.passthrough(:confirm_items)

      scout.journey.traverse(through: :confirm)

      expect(scout.journey.delivered).to eq([1, 2])
      expect(scout.journal.enacted(:confirm_items).sole.rung).to eq(:ran)
    end
  end

  describe "a passed-through action that raises" do
    let(:journey_class) do
      Class.new do
        include Journeys::Journey
        def self.name = "RefusingEnactorProbe"

        const_set(:Refusal, Class.new(StandardError))

        # How many more handovers the world refuses, outside the journey.
        class << self
          attr_writer :refusals
        end

        def self.take_refusal = @refusals.positive?.tap {|refused| @refusals -= 1 if refused }

        stage def confirm = confirm_items(items: [1, 2])

        enact def confirm_items!(items:)
          world = self.class
          raise world::Refusal, "refused items #{items}" if world.take_refusal

          items
        end
      end
    end

    let(:refusal) { journey_class::Refusal }

    let(:scout) { a_scout(integrated: false).tap {|scout| scout.passthrough(:confirm_items) } }

    before { journey_class.refusals = 1 }

    it "journals the handover at rung :ran, naming the class that escaped and never its message" do
      scout.journey.traverse(through: :confirm)

      crossing = scout.journal.enacted(:confirm_items).sole
      expect(crossing.rung).to eq(:ran)
      expect(crossing.payload).to eq(args: [], kwargs: { items: [1, 2] }, escaped: refusal)
    end

    it "still snags the stage, with the same error, and leaves the ledger without the entry" do
      scout.journey.traverse(through: :confirm)

      expect(scout.journey).to be_snagged
      expect(scout.journey.error).to be_a(refusal)
      expect(scout.journey.enacted?(:confirm_items)).to be(false)
    end

    it "journals an integrated scout's escape the same way" do
      integrated = a_scout(integrated: true)

      integrated.journey.traverse(through: :confirm)

      expect(integrated.journey).to be_snagged
      expect(integrated.journal.enacted(:confirm_items).sole.payload).to include(escaped: refusal)
    end

    it "leaves an after_effect: fault unstruck and unspent, since the raise was the snag" do
      scout.fail_at(:confirm_items, with: Timeout::Error, once: true, after_effect: true)

      scout.journey.traverse(through: :confirm)

      expect(scout.journal.crossings(kind: :fault)).to be_empty

      scout.journey.traverse(through: :confirm)

      expect(scout.journal.crossings(kind: :fault).sole.payload).to include(at: :after_effect)
      expect(scout.journal.enacted(:confirm_items).map(&:rung)).to eq(%i[ran ran])
    end

    context "when the handover is a transact" do
      let(:journey_class) do
        Class.new do
          include Journeys::Journey
          def self.name = "RefusingTransactProbe"

          const_set(:Refusal, Class.new(StandardError))

          class << self
            attr_writer :refusals
          end

          stage def launch = launch_chunk(chunk: 3)

          docket unique_by: :chunk, as: Integer
          transact def launch_chunk!(chunk:) = raise(self.class::Refusal, "refused chunk #{chunk}")
        end
      end

      it "journals it at rung :ran with the escaped class, and still snags the stage" do
        scout.passthrough(:launch_chunk)

        scout.journey.traverse(through: :launch)

        expect(scout.journey).to be_snagged
        expect(scout.journal.enacted(:launch_chunk).sole)
          .to have_attributes(rung: :ran, payload: { args: [], kwargs: { chunk: 3 }, escaped: refusal })
      end
    end

    it "journals nothing when a before_effect fault strikes first" do
      scout.fail_at(:confirm_items, with: Timeout::Error)

      scout.journey.traverse(through: :confirm)

      expect(scout.journal.enacted(:confirm_items)).to be_empty
      expect(journey_class.take_refusal).to be(true)
    end
  end

  describe "a handover under unique_by:" do
    let(:journey_class) do
      Class.new do
        include Journeys::Journey
        def self.name = "EntryEnactorProbe"

        stage def record_both = [1, 2].each {|entry| record_entry(entry:) }

        docket unique_by: :entry
        enact def record_entry!(entry:) = entry
      end
    end

    let(:effect) { Journeys::Journey::Effect }

    it "journals each handover under its Effect" do
      scout = a_scout(integrated: false)

      scout.journey.traverse(through: :record_both)

      crossings = scout.journal.enacted(:record_entry)
      expect(crossings.map(&:written)).to eq(["record_entry[1]", "record_entry[2]"])
      expect(crossings.map(&:key)).to eq(%i[record_entry record_entry])
      expect(crossings.map(&:address)).to all(be_a(effect))
      expect(crossings.map {|crossing| [crossing.address.name, crossing.address.instance] })
        .to eq([[:record_entry, 1], [:record_entry, 2]])
    end

    it "reads enactments back by Symbol, Effect or written String" do
      scout = a_scout(integrated: false)

      scout.journey.traverse(through: :record_both)

      journal = scout.journal
      expect(journal.enacted(:record_entry).size).to eq(2)
      expect(journal.enacted(effect[:record_entry, 1]).map(&:written)).to eq(["record_entry[1]"])
      expect(journal.enacted("record_entry[2]").map(&:written)).to eq(["record_entry[2]"])
      expect(journal.enacted("record_entry").size).to eq(2)
    end

    it "refuses a String that is no written effect" do
      scout = a_scout(integrated: false)

      expect { scout.journal.enacted("Bad Name") }.to raise_error(ArgumentError, /Effect: /)
    end

    it "an instanced fault strikes only its own handover, before the effect" do
      scout = a_scout(integrated: false)
      scout.fail_at(:record_entry, 2, with: Timeout::Error)

      scout.journey.traverse(through: :record_both)

      expect(scout.journey).to be_snagged
      expect(scout.enactor.manifest.map(&:instance)).to eq([1])
      expect(scout.journal.crossings(kind: :fault).sole)
        .to have_attributes(written: "record_entry[2]", payload: include(at: :before_effect))
    end

    it "an instanced after_effect: fault files the handover, then raises before the ledger records it" do
      scout = a_scout(integrated: false)
      scout.fail_at(:record_entry, 2, with: Timeout::Error, after_effect: true)

      scout.journey.traverse(through: :record_both)

      expect(scout.journey).to be_snagged
      expect(scout.enactor.manifest.map(&:instance)).to eq([1, 2])
      expect(scout.journey.enacted?(:record_entry, entry: 1)).to be(true)
      expect(scout.journey.enacted?(:record_entry, entry: 2)).to be(false)
    end

    it "strikes an instanced handover with its name's bare fault" do
      scout = a_scout(integrated: false)
      scout.fail_at(:record_entry, with: Timeout::Error)

      scout.journey.traverse(through: :record_both)

      expect(scout.journey).to be_snagged
      expect(scout.enactor.manifest).to be_empty
      expect(scout.journal.crossings(kind: :fault).sole)
        .to have_attributes(written: "record_entry[1]", payload: include(at: :before_effect))
    end
  end

  describe "a scripted fault" do
    def fault_at = scout.journal.crossings(kind: :fault).sole.payload[:at]

    context "before the effect" do
      let(:scout) { a_scout(integrated: false) }

      before { scout.fail_at(:confirm_items, with: Timeout::Error) }

      it "rejects the handover before filing it" do
        scout.journey.traverse(through: :confirm)

        expect(scout.journey).to be_snagged
        expect(scout.enactor.manifest).to be_empty
        expect(scout.journal.enacted(:confirm_items)).to be_empty
        expect(fault_at).to eq(:before_effect)
      end

      it "never runs the action on an integrated scout" do
        scout.integrate!

        scout.journey.traverse(through: :confirm)

        expect(scout.journey.delivered).to be_nil
      end
    end

    context "after the effect" do
      let(:scout) { a_scout(integrated: false) }

      before { scout.fail_at(:confirm_items, with: Timeout::Error, after_effect: true) }

      it "files and journals the handover, then raises before the ledger records it" do
        scout.journey.traverse(through: :confirm)

        expect(scout.journey).to be_snagged
        expect(scout.enactor.manifest.size).to eq(1)
        expect(scout.journal.enacted(:confirm_items).sole.rung).to eq(:intercepted)
        expect(scout.journey.enacted.names).not_to include("confirm_items")
        expect(fault_at).to eq(:after_effect)
      end

      it "runs the action on an integrated scout, and still leaves the ledger without it" do
        scout.integrate!

        scout.journey.traverse(through: :confirm)

        expect(scout.journey.delivered).to eq([1, 2])
        expect(scout.journal.enacted(:confirm_items).sole.rung).to eq(:ran)
        expect(scout.journey.enacted.names).not_to include("confirm_items")
      end
    end

    it "leaves a same-named provision unread when the fault struck a handover, not an ask" do
      scout = a_scout(integrated: false)
      scout.provide(confirm_items: :never_asked)
      scout.fail_at(:confirm_items, with: Timeout::Error)

      scout.journey.traverse(through: :confirm)

      expect(scout.journal.findings.map(&:kind)).to include(:provision_unread)
    end

    it "hands over again on the retry once a once: fault after the effect fired" do
      scout = a_scout(integrated: false)
      scout.fail_at(:confirm_items, with: Timeout::Error, once: true, after_effect: true)

      scout.journey.traverse(through: :confirm)
      scout.journey.traverse(through: :confirm)

      expect(scout.journey).to be_past(:confirm)
      expect(scout.journal.enacted(:confirm_items).size).to eq(2)
      expect(scout.journey.enacted.names).to eq(["confirm_items"])
    end

    context "on a handover the ledger elides" do
      let(:journey_class) do
        Class.new do
          include Journeys::Journey
          def self.name = "ElidingEnactorProbe"

          stage def first_entry = record_entry(entry: 1)
          stage def same_entry_again = record_entry(entry: 1)

          docket unique_by: :entry
          enact def record_entry!(entry:) = entry
        end
      end

      it "never fires, and is reported unfired" do
        scout = a_scout(integrated: false)
        scout.journey.traverse(through: :first_entry)
        scout.fail_at(:record_entry, with: Timeout::Error)

        scout.journey.traverse(through: :same_entry_again)

        expect(scout.journey).not_to be_snagged
        expect(scout.journal.findings.map(&:kind)).to eq([:fault_unfired])
      end

      it "never fires an instanced fault, and is reported unfired" do
        scout = a_scout(integrated: false)
        scout.journey.traverse(through: :first_entry)
        scout.fail_at(:record_entry, 1, with: Timeout::Error)

        scout.journey.traverse(through: :same_entry_again)

        expect(scout.journey).not_to be_snagged
        expect(scout.journal.findings.map {|finding| [finding.kind, finding.instance] })
          .to eq([[:fault_unfired, 1]])
      end
    end
  end
end
