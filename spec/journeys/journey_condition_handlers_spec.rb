# frozen_string_literal: true

require "spec_helper"

# ADR-0014: a child's trouble is the owner's to interpret.
# ADR-0014.
RSpec.describe Journeys::Journey do
  before { stub_const("ConditionProbeError", Class.new(StandardError)) }

  let(:trouble_class) { Journeys::Journey::Trouble }

  # :reek:UtilityFunction — spec-local fixture builders hold no state.
  def child_class(&body)
    Class.new do
      include Journeys::Journey
      def self.name = "ConditionChildProbe"

      stage(:only)
      define_method(:only, &body)
    end
  end

  def failing_child = child_class { fail!(:empty_fridge) }
  def snagging_child = child_class { raise ConditionProbeError, "no bread" }
  def arriving_child = child_class { @product = :sandwich }

  # :reek:UtilityFunction
  def parent_class(&run_child)
    Class.new do
      include Journeys::Journey
      def self.name = "ConditionParentProbe"

      attr_reader :outcome

      stage :run_child
      define_method(:run_child, &run_child)
    end
  end

  # A parent whose stage body handles the raised failure in Ruby's own idiom.
  def rescuing_parent(child)
    parent_class do
      excurse(child.new)
    rescue Journeys::Journey::ChildFailed => trouble
      @outcome = trouble
    end
  end

  describe "a failed child raises rather than throws" do
    it "leaves the unhandled path exactly what it was" do
      child = failing_child
      parent = parent_class { excurse(child.new) }.new.traverse

      expect(parent).to be_failed
      expect(parent.error).to eq(:empty_fridge)
    end

    it "reaches an ordinary rescue in the owner's stage body" do
      parent = rescuing_parent(failing_child).new.traverse

      expect(parent).to be_succeeded
      expect(parent.outcome).to be_a(Journeys::Journey::ChildFailed)
    end

    it "carries the child and its reason" do
      parent = rescuing_parent(failing_child).new.traverse

      expect(parent.outcome.child).to be_failed
      expect(parent.outcome.reason).to eq(:empty_fridge)
    end
  end

  describe "a handler block on the invoking call" do
    it "influences the excursion's return value" do
      child = failing_child
      parent = parent_class { @outcome = excurse(child.new, &:reason) }.new.traverse

      expect(parent).to be_succeeded
      expect(parent.outcome).to eq(:empty_fridge)
    end

    it "runs in the owner's context" do
      child = failing_child
      parent = parent_class { excurse(child.new) {|_trouble| @outcome = self } }.new.traverse

      expect(parent.outcome).to be(parent)
    end

    it "takes the class form's block, which is not a constructor argument" do
      child = arriving_child
      parent = parent_class { @outcome = excurse(child) {|_trouble| :unused } }.new.traverse

      expect(parent.outcome).to be_a(child)
    end

    it "takes the bare form's block too" do
      child = snagging_child
      parent = parent_class { @outcome = excurse(child.new) {|trouble| trouble.reason.message } }.new.traverse

      expect(parent.outcome).to eq("no bread")
    end
  end

  describe "on_error: :return" do
    it "hands a failed child's trouble back as the call's value" do
      child = failing_child
      parent = parent_class { @outcome = excurse(child.new, on_error: :return) }.new.traverse

      expect(parent).to be_succeeded
      expect(parent.outcome).to be_a(trouble_class)
      expect(parent.outcome).to be_failed
    end

    it "hands a snagging child's trouble back without ending the run" do
      child = snagging_child
      parent = parent_class { @outcome = excurse(child.new, on_error: :return) }.new.traverse

      expect(parent).to be_succeeded
      expect(parent.outcome).to be_snagged
      expect(parent.outcome.reason).to be_a(ConditionProbeError)
    end

    it "returns what it always returned when there was no trouble" do
      child = arriving_child
      parent = parent_class { @outcome = excurse(child.new, on_error: :return) }.new.traverse

      expect(parent.outcome).to be_a(child)
    end

    it "deconstructs by keys, snagged mirroring the outcome model's own pair" do
      trouble = trouble_class.new(child: :a_child, reason: :a_reason, failed: false)

      expect(trouble.deconstruct_keys(nil))
        .to eq(child: :a_child, reason: :a_reason, failed: false, snagged: true)
    end

    it "reads both paths in one case … in" do
      child = failing_child
      parent = parent_class { @outcome = fallback_for(excurse(child.new, on_error: :return)) }.new
      def parent.fallback_for(result)
        case result
        in Journeys::Journey::Trouble(failed: true, reason:) then [:fell_back, reason]
        in Object => arrived then arrived
        end
      end

      expect(parent.traverse.outcome).to eq(%i[fell_back empty_fridge])
    end
  end

  describe "the two spellings are one slot" do
    it "refuses on_error: and a block together" do
      child = failing_child
      parent = parent_class { excurse(child.new, on_error: :return) {|_trouble| :unused } }.new

      expect { parent.traverse! }.to raise_error(ArgumentError, /not both/)
    end

    it "refuses a strategy nobody registered" do
      child = failing_child
      parent = parent_class { excurse(child.new, on_error: :improvise) }.new

      expect { parent.traverse }
        .to raise_error(Journeys::Journey::UnknownConditionStrategy)
    end
  end

  describe "the default is selectable at every level" do
    it "takes the drive's setting when the call site named none" do
      child = failing_child
      parent = parent_class { @outcome = excurse(child.new) }.new.traverse(on_error: :return)

      expect(parent.outcome).to be_a(trouble_class)
    end

    it "takes the class's declaration, inherited as the default conveyance is" do
      child = failing_child
      klass = parent_class { @outcome = excurse(child.new) }
      klass.journey_default_on_error = :return

      expect(Class.new(klass).new.traverse.outcome).to be_a(trouble_class)
    end

    it "takes the ambient outfit last" do
      child = failing_child
      outfit_with(on_error: :return)

      expect(parent_class { @outcome = excurse(child.new) }.new.traverse.outcome).to be_a(trouble_class)
    end

    it "lets the call site win over every rung above it" do
      child = failing_child
      klass = parent_class { @outcome = excurse(child.new, on_error: :propagate) }
      klass.journey_default_on_error = :return

      expect(klass.new.traverse(on_error: :return)).to be_failed
    end
  end

  describe "the named form spends its block on construction (ADR-0012)" do
    it "still takes a strategy through on_error:" do
      child = failing_child
      parent = parent_class { @outcome = excurse(:sandwich, on_error: :return) { child.new } }.new.traverse

      expect(parent.outcome).to be_a(trouble_class)
    end
  end
end
