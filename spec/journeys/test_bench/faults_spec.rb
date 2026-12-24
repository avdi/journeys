# frozen_string_literal: true

require "spec_helper"

# A scout's scripted faults: what `script` refuses and journals, and when a
# `strike` at a crossing point raises.
RSpec.describe Journeys::Journey::TestBench::Faults do
  let(:journey_class) do
    Class.new do
      include Journeys::Journey
      def self.name = "FaultsProbe"

      need(:item_repository) { :production_item_repository }

      stage def confirm = confirm_items(items: [1])
      stage enact def settle!(count:) = count

      docket payload: -> { { count: 1 } }
      enact def confirm_items!(items:) = items

      docket unique_by: :item_id
      enact def shelve!(item_id:) = item_id
    end
  end

  let(:journal) { Journeys::Journey::TestBench::Journal.new }
  let(:faults) { described_class.new(journal:, journey_class:) }

  def fault_crossings = journal.crossings(kind: :fault)

  def need(name, instance) = Journeys::Journey::Need[name, instance]

  def effect(name, instance = nil) = Journeys::Journey::Effect[name, instance]

  def struck(key, at: :need)
    faults.strike(key, at:)
  rescue StandardError => error
    error
  end

  def struck_handover(item_id = nil) = struck(effect(:shelve, item_id), at: :before_effect)

  describe "#script" do
    it "journals the scripted fault by its error's class name" do
      faults.script(:completion, with: Timeout::Error, once: true)

      expect(journal.crossings(kind: :fault_scripted).sole).to have_attributes(
        key: :completion, payload: { error: "Timeout::Error", once: true, after_effect: false }
      )
    end

    it "journals an instance by its class name, never its message" do
      faults.script(:completion, with: Timeout::Error.new("from someone@example.com"))

      expect(journal.crossings(kind: :fault_scripted).sole.payload[:error]).to eq("Timeout::Error")
    end

    it "scripts an instanced fault on a unique_by: enactment" do
      faults.script(:shelve, 4711, with: Timeout::Error)

      expect(journal.crossings(kind: :fault_scripted).sole).to have_attributes(key: :shelve, instance: 4711)
    end

    it "refuses an instance on an enactment declared without unique_by:" do
      expect { faults.script(:confirm_items, 3, with: Timeout::Error) }.to raise_error(ArgumentError) {|error|
        expect(error.message).to start_with("fail_at(:confirm_items, 3): ")
          .and include(":confirm_items declares no unique_by:")
          .and end_with("script fail_at(:confirm_items)")
      }
    end

    it "for a name both a name-only enactment and a need, an instanced script reports the enactment" do
      both_class = Class.new do
        include Journeys::Journey
        def self.name = "FaultsBothProbe"

        need(:@both) { :production_both }

        stage def settle = both(count: 1)

        enact def both!(count:) = count
      end
      both = described_class.new(journal:, journey_class: both_class)

      expect { both.script(:both, 3, with: Timeout::Error) }
        .to raise_error(ArgumentError, /:both declares no unique_by:/)
    end

    it "never prints a String instance in a refusal, only its class and length" do
      faults.script(:completion, "someone@example.com", with: Timeout::Error)

      expect { faults.script(:completion, "someone@example.com", with: Timeout::Error) }
        .to raise_error(ArgumentError) {|error|
          expect(error.message)
            .to start_with("fail_at(:completion, <a String of 19 characters>) is already armed")
          expect(error.message).not_to include("someone")
        }
    end

    it "journals a scripted Need as the base address" do
      faults.script(need(:completion, 3), with: Timeout::Error)

      expect(journal.crossings(kind: :fault_scripted).sole.address)
        .to eql(Journeys::Journey::Address[:completion, 3])
    end

    it "refuses re-arming the exact address, and allows another instance" do
      faults.script(:completion, with: Timeout::Error)
      faults.script(:completion, 3, with: Timeout::Error)

      expect { faults.script(:completion, with: RuntimeError) }
        .to raise_error(ArgumentError, /already armed on this scout; only one armed fault per address/)
      expect { faults.script(:completion, 3, with: RuntimeError) }
        .to raise_error(ArgumentError, /fail_at\(:completion, 3\) is already armed/)
      expect { faults.script(:completion, 4, with: RuntimeError) }.not_to raise_error
    end

    it "scripts an instanced need fault" do
      faults.script(:completion, 3, with: Timeout::Error)

      expect(journal.crossings(kind: :fault_scripted).sole).to have_attributes(key: :completion, instance: 3)
    end

    # The name may be a child's enactment, handed over through the same
    # enactor; armed after the effect alone, no ask can meet it.
    it "arms an instance with after_effect: on a name the class does not declare, after the effect only" do
      faults.script(:completion, 3, with: Timeout::Error, after_effect: true)

      expect { faults.strike(Journeys::Journey::Address[:completion, 3], at: :need) }.not_to raise_error
      expect { faults.strike(Journeys::Journey::Effect[:completion, 3], at: :after_effect) }
        .to raise_error(Timeout::Error)
    end

    it "accepts an instance with after_effect: on a unique_by: enactment" do
      faults.script(:shelve, 4711, with: Timeout::Error, after_effect: true)

      expect(journal.crossings(kind: :fault_scripted).sole)
        .to have_attributes(key: :shelve, instance: 4711, payload: include(after_effect: true))
    end

    it "refuses an instanced after_effect: on a need" do
      staged_class = Class.new do
        include Journeys::Journey
        def self.name = "FaultsStagedNeedProbe"

        stage def ask = answer
        need(:answer) { :production_answer }
      end
      staged = described_class.new(journal:, journey_class: staged_class)

      expect { staged.script(:answer, 3, with: Timeout::Error, after_effect: true) }.to raise_error(
        ArgumentError, /\Afail_at\(:answer, 3\) names a need, and after_effect: is for enactments/
      )
    end

    it "applies refusals in order: an instanced after_effect: on a name-only enactment reports it" do
      expect { faults.script(:confirm_items, 3, with: Timeout::Error, after_effect: true) }
        .to raise_error(ArgumentError, /:confirm_items declares no unique_by:/)
    end

    it "refuses a nil instance through Address.coerce" do
      expect { faults.script(:completion, nil, with: Timeout::Error) }
        .to raise_error(ArgumentError, /Address.coerce: an instance may not be nil/)
    end

    it "accepts the written form fail_at(\"x[3]\")" do
      faults.script("completion[3]", with: Timeout::Error)

      expect { faults.strike(Journeys::Journey::Need[:completion, 3], at: :need) }
        .to raise_error(Timeout::Error)
    end

    it "accepts re-scripting a name once its once: fault fired" do
      faults.script(:completion, with: Timeout::Error, once: true)
      expect { faults.strike(:completion, at: :need) }.to raise_error(Timeout::Error)

      expect { faults.script(:completion, with: RuntimeError) }.not_to raise_error
    end

    it "reports only the later script unfired when a once: fault fired and the name was scripted again" do
      faults.script(:completion, with: Timeout::Error, once: true)
      struck(:completion)
      faults.script(:completion, with: RuntimeError)

      unfired = journal.findings.select {|finding| finding.kind == :fault_unfired }

      expect(unfired.size).to eq(1)
      expect(unfired.sole.key).to eq(:completion)
    end

    it "labels an anonymous error class without its message" do
      anonymous = Class.new(StandardError)

      faults.script(:completion, with: anonymous.new("from someone@example.com"))

      expect(journal.crossings(kind: :fault_scripted).sole.payload[:error]).to eq(anonymous.inspect)
    end

    it "refuses a stage name without after:, naming the exit it could fault" do
      expect { faults.script(:confirm, with: Timeout::Error) }
        .to raise_error(ArgumentError, "fail_at(:confirm) names a stage; " \
                                       "add after: :body to fault its exit, " \
                                       "or script the need or enactment the stage crosses")
    end

    describe "after: :body" do
      it "scripts a stage's exit, journaling after:" do
        faults.script(:confirm, with: Timeout::Error, once: true, after: :body)

        expect(journal.crossings(kind: :fault_scripted).sole).to have_attributes(
          key: :confirm, payload: { error: "Timeout::Error", once: true, after_effect: false, after: :body }
        )
      end

      it "scripts the exit of a stage that is also an enactment" do
        expect { faults.script(:settle, with: Timeout::Error, after: :body) }.not_to raise_error
      end

      it "refuses a name that is no stage" do
        expect { faults.script(:confirm_items, with: Timeout::Error, after: :body) }
          .to raise_error(ArgumentError, start_with(
            "fail_at(:confirm_items, after: :body): " \
            ":confirm_items is not a stage of FaultsProbe, which declares ["
          ).and(include(":confirm,")))
      end

      it "refuses an instance" do
        expect { faults.script(:confirm, 3, with: Timeout::Error, after: :body) }
          .to raise_error(ArgumentError, "fail_at(:confirm, 3, after: :body): " \
                                         "a stage's exit has no instance; " \
                                         "script fail_at(:confirm, after: :body)")
      end

      it "refuses after_effect:" do
        expect { faults.script(:confirm, with: Timeout::Error, after: :body, after_effect: true) }
          .to raise_error(ArgumentError, "fail_at(:confirm, after: :body) faults a stage's exit, " \
                                         "and after_effect: is for enactments; drop after_effect:")
      end

      it "refuses an after: other than :body" do
        expect { faults.script(:confirm, with: Timeout::Error, after: :confirm_items) }
          .to raise_error(ArgumentError, /\Afail_at\(:confirm, after: :confirm_items\): after: takes :body/)
      end

      it "refuses an exit already armed" do
        faults.script(:confirm, with: Timeout::Error, after: :body)

        expect { faults.script(:confirm, with: RuntimeError, after: :body) }
          .to raise_error(ArgumentError, /is already armed on this scout/)
      end
    end

    it "accepts a name that is both a stage and an enactment, addressing the enactment" do
      expect { faults.script(:settle, with: Timeout::Error) }.not_to raise_error
    end

    it "refuses after_effect: on a macro need" do
      expect { faults.script(:item_repository, with: Timeout::Error, after_effect: true) }
        .to raise_error(ArgumentError, /after_effect: is for enactments/)
    end

    it "refuses a ScriptError class, which a stage would never rescue" do
      expect { faults.script(:completion, with: NotImplementedError) }
        .to raise_error(ArgumentError, /takes a StandardError class or instance/)
    end

    it "refuses a value that is no exception at all" do
      expect { faults.script(:completion, with: "boom") }
        .to raise_error(ArgumentError, /takes a StandardError class or instance/)
    end

    it "refuses, at the call, a class that cannot be built from a message alone" do
      needs_ids = Class.new(StandardError) { def initialize(ids:) = super("refused #{ids.size}") }

      expect { faults.script(:completion, with: needs_ids) }.to raise_error(ArgumentError)
      expect(journal.crossings(kind: :fault_scripted)).to be_empty
    end
  end

  describe "#strike" do
    it "raises the scripted class with the fault's own message, journaling where it struck" do
      faults.script(:x, with: Timeout::Error)

      expect { faults.strike(:x, at: :need) }.to raise_error(Timeout::Error, "fail_at(:x) scripted fault")
      expect(fault_crossings.sole)
        .to have_attributes(key: :x, payload: { at: :need, scripted: Journeys::Journey::Address[:x] })
    end

    it "does nothing for a name nothing scripted" do
      expect(faults.strike(:x, at: :need)).to be_nil
      expect(fault_crossings).to be_empty
    end

    it "fires a once: fault at the first crossing only" do
      faults.script(:x, with: Timeout::Error, once: true)
      expect { faults.strike(:x, at: :need) }.to raise_error(Timeout::Error)

      expect(faults.strike(:x, at: :need)).to be_nil
      expect(fault_crossings.size).to eq(1)
    end

    it "fires a fault without once: at every crossing" do
      faults.script(:x, with: Timeout::Error)

      2.times { expect { faults.strike(:x, at: :need) }.to raise_error(Timeout::Error) }
      expect(fault_crossings.size).to eq(2)
    end

    it "fires an after_effect: fault only after the effect" do
      faults.script(:confirm_items, with: Timeout::Error, after_effect: true)

      expect(faults.strike(:confirm_items, at: :need)).to be_nil
      expect(faults.strike(:confirm_items, at: :before_effect)).to be_nil
      expect { faults.strike(:confirm_items, at: :after_effect) }.to raise_error(Timeout::Error)
    end

    it "fires an after: :body fault only at the stage's exit, with its own message" do
      faults.script(:confirm, with: Timeout::Error, after: :body)

      expect(faults.strike(:confirm, at: :need)).to be_nil
      expect(faults.strike(:confirm, at: :before_effect)).to be_nil
      expect { faults.strike(:confirm, at: :body) }
        .to raise_error(Timeout::Error, "fail_at(:confirm, after: :body) scripted fault")
      expect(fault_crossings.sole)
        .to have_attributes(key: :confirm,
                            payload: { at: :body, scripted: Journeys::Journey::Address[:confirm] })
    end

    it "never fires an enactment's fault at the exit of the stage it shares a name with" do
      faults.script(:settle, with: Timeout::Error)

      expect(faults.strike(:settle, at: :body)).to be_nil
    end

    it "never fires a fault without after_effect: after the effect" do
      faults.script(:confirm_items, with: Timeout::Error)

      expect(faults.strike(:confirm_items, at: :after_effect)).to be_nil
      expect { faults.strike(:confirm_items, at: :before_effect) }.to raise_error(Timeout::Error)
    end

    it "strikes x[3] and not x[4]" do
      faults.script(:x, 3, with: Timeout::Error)

      expect(struck(need(:x, 4))).to be_nil
      expect(struck(need(:x, 3))).to be_a(Timeout::Error)
    end

    it "a bare fault strikes every instance" do
      faults.script(:x, with: Timeout::Error)

      expect([struck(need(:x, 3)), struck(need(:x, 4)), struck(:x)]).to all(be_a(Timeout::Error))
    end

    it "an instanced fault strikes before a bare one for its address; the bare one strikes other instances" do
      faults.script(:x, with: Timeout::Error)
      faults.script(:x, 3, with: ArgumentError)

      expect(struck(need(:x, 3))).to be_a(ArgumentError)
      expect(struck(need(:x, 4))).to be_a(Timeout::Error)
    end

    it "after an instanced once: fault disarms, the bare fault strikes that instance" do
      faults.script(:x, with: Timeout::Error)
      faults.script(:x, 3, with: ArgumentError, once: true)

      expect(Array.new(2) { struck(need(:x, 3)) }.map(&:class)).to eq([ArgumentError, Timeout::Error])
    end

    it "journals the scripted and struck addresses with their instances" do
      faults.script(:x, 3, with: Timeout::Error)
      struck(need(:x, 3))

      expect(journal.crossings(kind: :fault_scripted).sole).to have_attributes(
        key: :x, instance: 3, written: "x[3]"
      )
      expect(fault_crossings.sole).to have_attributes(
        key: :x, instance: 3, payload: { at: :need, scripted: Journeys::Journey::Address[:x, 3] }
      )
    end

    it "raises a class with the message fail_at(:x, 3) scripted fault" do
      faults.script(:x, 3, with: Timeout::Error)

      expect {
        faults.strike(need(:x, 3), at: :need)
      }.to raise_error(Timeout::Error, "fail_at(:x, 3) scripted fault")
    end

    it "strike with a bare name matches only bare faults" do
      faults.script(:confirm_items, with: Timeout::Error, once: true)
      faults.script(:x, 3, with: Timeout::Error)

      expect(struck(:x)).to be_nil
      expect { faults.strike(:confirm_items, at: :before_effect) }.to raise_error(Timeout::Error)
    end

    it "strikes an enactment's instanced fault before its bare one" do
      faults.script(:shelve, with: Timeout::Error)
      faults.script(:shelve, 4712, with: ArgumentError)

      expect(struck_handover(4712)).to be_a(ArgumentError)
      expect(struck_handover(4711)).to be_a(Timeout::Error)
    end

    # [pin]
    it "a bare enactment fault strikes every instance" do
      faults.script(:shelve, with: Timeout::Error)

      expect([struck_handover(4711), struck_handover(4712)]).to all(be_a(Timeout::Error))
    end

    it "an instanced enactment fault strikes only its own handover" do
      faults.script(:shelve, 4712, with: Timeout::Error)

      expect([struck_handover(4711), struck_handover]).to all(be_nil)
      expect(struck_handover(4712)).to be_a(Timeout::Error)
    end

    it "strikes an enactment's String instance by its discriminator, whichever kind wrote it" do
      faults.script(:shelve, "vision", with: Timeout::Error)

      expect { faults.strike(effect(:shelve, :vision), at: :before_effect) }.to raise_error(Timeout::Error)
    end

    it "after an instanced once: enactment fault fires, the bare one strikes that instance" do
      faults.script(:shelve, with: Timeout::Error)
      faults.script(:shelve, 4712, with: ArgumentError, once: true)

      expect(Array.new(2) { struck_handover(4712) }.map(&:class)).to eq([ArgumentError, Timeout::Error])
    end

    it "journals the struck crossing under the Effect, beside the script's address" do
      faults.script(:shelve, 4712, with: Timeout::Error)

      expect { faults.strike(effect(:shelve, 4712), at: :before_effect) }
        .to raise_error(Timeout::Error, "fail_at(:shelve, 4712) scripted fault")
      expect(fault_crossings.sole).to have_attributes(
        written: "shelve[4712]", instance: 4712, address: an_instance_of(Journeys::Journey::Effect)
      )
      expect(fault_crossings.sole.payload)
        .to eq(at: :before_effect, scripted: Journeys::Journey::Address[:shelve, 4712])
    end

    it "raises an instance as that very object" do
      error = Timeout::Error.new("scripted")
      faults.script(:x, with: error)

      expect { faults.strike(:x, at: :need) }.to raise_error {|raised| expect(raised).to equal(error) }
    end

    it "raises a frozen instance every time it fires" do
      error = Timeout::Error.new("shared").freeze
      faults.script(:x, with: error)

      raised = Array.new(2) { struck(:x) }

      expect(raised).to all(equal(error))
    end

    it "raises a class afresh each firing, each with its own backtrace" do
      faults.script(:x, with: Timeout::Error)
      raised = Array.new(2) { struck(:x) }

      expect(raised.first).not_to equal(raised.last)
      expect(raised.map(&:backtrace)).to all(be_present)
    end
  end
end
