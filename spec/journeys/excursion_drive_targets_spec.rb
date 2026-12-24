# frozen_string_literal: true

require "spec_helper"

# An excursion may name where the child stops and whether it may wait, and
# hands both to the child's own traverse unchanged. It is what lets test code
# drive a subject through exactly one stage.
# rubocop:disable RSpec/DescribeClass
RSpec.describe "excurse drive targets" do
  let(:child_class) do
    klass = Class.new do
      include Journeys::Journey
      attr_reader :ran

      stage def one = walked(:one)
      stage def two = walked(:two)
      stage def three = walked(:three)

      private

      def walked(name) = (@ran ||= []) << name
    end
    stub_const("TargetedChild", klass)
    klass
  end

  # :reek:UtilityFunction — a spec-local fixture builder; no instance state.
  def driver(&body)
    klass = Class.new { include Journeys::Journey }
    klass.class_eval { define_method(:run, &body) }
    stub_const("TargetingDriver", klass)
    klass.new
  end

  it "stops the child after the stage named by through:" do
    child = child_class.new
    driver { excurse(child, through: :two) }.run

    expect(child.ran).to eq(%i[one two])
    expect(child).to be_at_three
  end

  it "stops the child before the stage named by to:" do
    child = child_class.new
    driver { excurse(child, to: :two) }.run

    expect(child.ran).to eq(%i[one])
    expect(child).to be_at_two
  end

  it "leaves the parent's own cursor untouched by the child's target" do
    child = child_class.new
    parent = driver { excurse(child, to: :two) }
    parent.run

    expect(parent.stage).to eq(:embark)
  end

  it "walks the whole child when neither target is named" do
    child = child_class.new
    driver { excurse(child) }.run

    expect(child.ran).to eq(%i[one two three])
    expect(child).to be_finished
  end

  it "hands the child a wait: false the call site named, rather than the owner's answer" do
    waiting_class = Class.new do
      include Journeys::Journey
      stage def hold = wait(for: 300)
    end
    stub_const("WaitingChild", waiting_class)
    child = waiting_class.new

    catch(:journey_outcome) { driver { excurse(child, wait: false, on_error: :return) }.run }

    expect(child).to be_waiting
  end
end
# rubocop:enable RSpec/DescribeClass
