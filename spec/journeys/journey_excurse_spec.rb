# frozen_string_literal: true

require "spec_helper"

# Named (non-anonymous) fixture journeys for the synthesized-name specs below:
# the demodulized/underscored key needs a real class name to be predictable,
# which the spec's usual anonymous `journey_class` helper can't provide.
module JourneyExcurseSpecFixtures
  class Recorded
    include Journeys::Journey
    attr_reader :product

    stage def compute = @product = :computed
  end

  class NeverRun
    include Journeys::Journey

    stage def would_raise = raise("probe: child must never run")
  end

  class CountingConstruction
    include Journeys::Journey
    attr_reader :args_seen

    class << self
      attr_accessor :construction_count
    end
    self.construction_count = 0

    def initialize(*args, **kwargs)
      self.class.construction_count += 1
      @args_seen = [args, kwargs]
    end

    stage def compute; end
  end
end

# rubocop:disable RSpec/DescribeClass
RSpec.describe "Journey#excurse" do
  def journey_class(&body)
    Class.new do
      include Journeys::Journey
      class_eval(&body) if body
    end
  end

  describe "bare form" do
    it "drives the child to completion and returns it, so the caller chains off its product" do
      child_class = journey_class {
        attr_reader :product

        stage def compute = @product = :computed
      }
      parent_class = journey_class {
        attr_accessor :child_maker
        attr_reader :result

        stage def run_child = @result = excurse(child_maker.call).product
      }
      parent = parent_class.new
      parent.child_maker = -> { child_class.new }

      parent.traverse!

      expect(parent).to be_succeeded
      expect(parent.result).to eq(:computed)
    end

    it "propagates a child snag as this stage's own snag, retryable" do
      attempts = 0
      child_class = journey_class {
        stage def flaky = raise("child snagged")
      }
      parent_class = journey_class {
        attr_accessor :child_maker

        stage def run_child = excurse(child_maker.call)
      }
      parent = parent_class.new
      parent.child_maker = -> { attempts += 1; child_class.new }

      parent.traverse
      expect(parent).to be_snagged
      expect(parent.stage).to eq(:run_child)
      expect(parent.error).to be_a(RuntimeError)
      expect(parent.error.message).to eq("child snagged")
      expect(attempts).to eq(1)

      parent.continue
      expect(attempts).to eq(2)
      expect(parent).to be_snagged
      expect(parent).not_to be_over
    end

    # No verb records a reasonless failure any more, so the failure a child
    # reports is raised directly, as `PropagateStrategy` raises it.
    it "fails the owner as a bare fail! would when a failed child reports no reason" do
      child = journey_class.new
      parent_class = journey_class {
        attr_accessor :child

        stage def run_child = raise(Journeys::Journey::ChildFailed.new(child:, reason: nil))
        stage def after = nil
      }
      parent = parent_class.new
      parent.child = child

      Timeout.timeout(2) { parent.traverse }

      expect(parent).to be_failed
      expect(parent.error).to be(true)
      expect(parent.stage).to eq(:run_child)
      expect(parent.log).to eq(%w[embark])
    end
  end

  describe "named form" do
    it "resolves the need through provide, never running the child", type: :journey do
      probe_class = journey_class {
        stage def would_raise = raise("probe: child must never run")
      }
      parent_class = journey_class {
        attr_accessor :child_maker
        attr_reader :product

        stage def run_child = @product = excurse(:product, child_maker.call)
      }
      parent = parent_class.new
      parent.child_maker = -> { probe_class.new }
      provide product: :provided_value

      parent.traverse!

      expect(parent.product).to eq(:provided_value)
    end

    it "runs the child and resolves through it when nothing is provided" do
      child_class = journey_class {
        attr_reader :product

        stage def compute = @product = :computed
      }
      parent_class = journey_class {
        attr_accessor :child_maker
        attr_reader :product

        stage def run_child = @product = excurse(:product, child_maker.call).product
      }
      parent = parent_class.new
      parent.child_maker = -> { child_class.new }

      parent.traverse!

      expect(parent.product).to eq(:computed)
    end
  end

  describe "named deferred-block form" do
    it "never constructs the child when the need is provided", type: :journey do
      constructed = 0
      probe_class = journey_class {
        stage def would_raise = raise("probe: child must never run")
      }
      parent_class = journey_class {
        attr_accessor :child_maker
        attr_reader :product

        stage def run_child = @product = excurse(:product) { child_maker.call }
      }
      parent = parent_class.new
      parent.child_maker = -> { constructed += 1; probe_class.new }
      provide product: :provided_value

      parent.traverse!

      expect(parent.product).to eq(:provided_value)
      expect(constructed).to eq(0)
    end

    it "constructs and drives the child through the block when nothing is provided" do
      constructed = 0
      child_class = journey_class {
        attr_reader :product

        stage def compute = @product = :computed
      }
      parent_class = journey_class {
        attr_accessor :child_maker
        attr_reader :product

        stage def run_child = @product = excurse(:product) { child_maker.call }.product
      }
      parent = parent_class.new
      parent.child_maker = -> { constructed += 1; child_class.new }

      parent.traverse!

      expect(parent.product).to eq(:computed)
      expect(constructed).to eq(1)
    end
  end

  describe "option validation" do
    it "raises ArgumentError on an option that names neither a seam nor a guide" do
      parent = journey_class {
        stage def run_child = excurse(:whatever, hurriedly: true)
      }.new
      expect { parent.traverse! }.to raise_error(ArgumentError, /hurriedly/)
    end

    it "raises ArgumentError when both a journey and a block are given to the named form" do
      extra_journey = journey_class.new
      parent_class = journey_class {
        attr_accessor :extra_journey

        stage def run_child = excurse(:whatever, extra_journey) { extra_journey }
      }
      parent = parent_class.new
      parent.extra_journey = extra_journey

      expect { parent.traverse! }.to raise_error(ArgumentError)
    end
  end

  describe "provisioner threading" do
    it "does not clobber a fiber-local default when the parent has no explicit provisioner" do
      child_class = journey_class {
        attr_reader :value

        stage def resolve = @value = need(:token) { :from_default_block }
      }
      parent_class = journey_class {
        attr_accessor :child_maker
        attr_reader :result

        stage def run_child = @result = excurse(child_maker.call).value
      }
      parent = parent_class.new
      parent.child_maker = -> { child_class.new }

      parent.traverse!

      expect(parent.result).to eq(:from_default_block)
    end

    it "threads the parent's explicit provisioner into the child's needs" do
      child_class = journey_class {
        attr_reader :value

        stage def resolve = @value = need(:token) { :from_default_block }
      }
      parent_class = journey_class {
        attr_accessor :child_maker
        attr_reader :result

        stage def run_child = @result = excurse(child_maker.call).value
      }
      parent = parent_class.new
      parent.child_maker = -> { child_class.new }
      parent.provisioner = { token: :from_parent }

      parent.traverse!

      expect(parent.result).to eq(:from_parent)
    end

    it "does not clobber the child's own explicit provisioner" do
      child_class = journey_class {
        attr_reader :value

        stage def resolve = @value = need(:token) { :from_default_block }
      }
      parent_class = journey_class {
        attr_accessor :child_maker
        attr_reader :result

        stage def run_child = @result = excurse(child_maker.call).value
      }
      parent = parent_class.new
      parent.child_maker = lambda {
        child = child_class.new
        child.provisioner = { token: :childs_own }
        child
      }
      parent.provisioner = { token: :from_parent }

      parent.traverse!

      expect(parent.result).to eq(:childs_own)
    end
  end

  describe "conveyance threading" do
    it "drives the child through the same conveyance instance as the parent" do
      seen = []
      spy = ->(journey, &block) {
        Journeys::Journey.inline_conveyance(journey) {|name| seen << name; block&.call(name) }
      }
      child_class = journey_class {
        stage def compute = nil
      }
      parent_class = journey_class {
        attr_accessor :child_maker

        stage def run_child = excurse(child_maker.call)
      }
      parent = parent_class.new
      parent.child_maker = -> { child_class.new }
      parent.conveyance = spy

      parent.traverse!

      expect(seen).to eq(%i[embark embark compute arrive run_child arrive])
    end
  end

  describe "bare form synthesized names" do
    it "returns a value provided under the child's demodulized, underscored class name", type: :journey do
      parent_class = journey_class {
        attr_reader :result

        stage def run_child = @result = excurse(JourneyExcurseSpecFixtures::NeverRun.new)
      }
      parent = parent_class.new
      provide never_run: :provided_value

      parent.traverse!

      expect(parent.result).to eq(:provided_value)
    end

    it "falls through to driving the child when unprovided, even under raise-on-unprovided provisioning",
       type: :journey do
      parent_class = journey_class {
        attr_reader :result

        stage def run_child = @result = excurse(JourneyExcurseSpecFixtures::Recorded.new).product
      }
      parent = parent_class.new

      parent.traverse!

      expect(parent.result).to eq(:computed)
    end

    it "shares one synthesized name across multiple same-class bare excursions in one journey",
       type: :journey do
      parent_class = journey_class {
        attr_reader :first, :second

        stage def run_first = @first = excurse(JourneyExcurseSpecFixtures::Recorded.new)
        stage def run_second = @second = excurse(JourneyExcurseSpecFixtures::Recorded.new)
      }
      parent = parent_class.new
      provide recorded: :shared_value

      parent.traverse!

      expect(parent.first).to eq(:shared_value)
      expect(parent.second).to eq(:shared_value)
    end
  end

  describe "class form" do
    it "constructs target.new(*args, **kwargs) and excurses it when nothing is provided" do
      parent_class = journey_class {
        attr_reader :result

        stage def run_child
          @result = excurse(JourneyExcurseSpecFixtures::CountingConstruction, :hello, flag: true).args_seen
        end
      }
      parent = parent_class.new

      parent.traverse!

      expect(parent.result).to eq([[:hello], { flag: true }])
    end

    it "defers construction past the provisioner consult: a provided synthesized name never builds the child",
       type: :journey do
      before_count = JourneyExcurseSpecFixtures::CountingConstruction.construction_count
      parent_class = journey_class {
        attr_reader :result

        stage def run_child = @result = excurse(JourneyExcurseSpecFixtures::CountingConstruction, :whatever)
      }
      parent = parent_class.new
      provide counting_construction: :provided_value

      parent.traverse!

      expect(parent.result).to eq(:provided_value)
      expect(JourneyExcurseSpecFixtures::CountingConstruction.construction_count).to eq(before_count)
    end

    it "passes constructor kwargs through instead of raising ArgumentError" do
      parent_class = journey_class {
        stage def run_child = excurse(JourneyExcurseSpecFixtures::CountingConstruction, retries: 3)
      }
      parent = parent_class.new

      expect { parent.traverse! }.not_to raise_error
    end
  end
end
# rubocop:enable RSpec/DescribeClass
