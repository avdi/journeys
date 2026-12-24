# frozen_string_literal: true

require "spec_helper"

# A need's own default, run by itself with nothing provided: the answer a
# spec proving that default reads.
RSpec.describe Journeys::Journey, "#journey_default_for" do
  def journey_with(&body)
    klass = Class.new do
      include Journeys::Journey

      stage def look = nil
    end
    klass.class_eval(&body)
    stub_const("DefaultProbe", klass)
    klass.new
  end

  it "runs the need's own declared block" do
    journey = journey_with { need(:greeting) { :hello } }

    expect(journey.journey_default_for(:greeting)).to eq(:hello)
  end

  it "runs the block at the root of the chain a sharer names" do
    journey = journey_with {
      need(:now, fresh: true) { :source }
      need(:time_x, default_of: :now)
      need(:time_y, default_of: :time_x)
    }

    expect(journey.journey_default_for(:time_y)).to eq(:source)
  end

  it "hands an instanced block the instance" do
    journey = journey_with { need(:label) {|id| "label #{id}" } }

    expect(journey.journey_default_for(:label, 7)).to eq("label 7")
  end

  it "runs the raw name! method when no block is declared" do
    journey = journey_with {
      need(:plain)

      def plain! = :raw
    }

    expect(journey.journey_default_for(:plain)).to eq(:raw)
  end

  it "runs the declared block ahead of a raw name! method" do
    journey = journey_with {
      need(:both) { :block }

      def both! = :raw
    }

    expect(journey.journey_default_for(:both)).to eq(:block)
  end

  it "names the need whose default is running while it runs" do
    journey = journey_with { need(:who) { journey_answering_need } }

    expect(journey.journey_default_for(:who)).to eq(:who)
  end

  it "refuses a need with no default, naming the class and the need" do
    journey = journey_with { need(:bare) }

    expect { journey.journey_default_for(:bare) }
      .to raise_error(Journeys::Journey::UnmetNeed, "DefaultProbe declares no default for need :bare")
  end
end
