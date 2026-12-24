# frozen_string_literal: true

require "spec_helper"

RSpec.describe Journeys::Journey::Bound do
  # A bound only ever asks a journey two things, so a double stands in for
  # one — no real journey needed, which is itself the point of the value
  # being small.
  # :reek:BooleanParameter — the double stands in for `journey_error?`.
  def journey_double(cursor:, error: false)
    instance_double(Journeys::Journey, journey_cursor: cursor, journey_error?: error)
  end

  describe ".to" do
    it "coerces a string stage name to a Symbol" do
      expect(described_class.to("two").stage).to eq(:two)
    end

    it "stops when the cursor stands on the named stage" do
      bound = described_class.to(:two)
      expect(bound.stops?(journey_double(cursor: :two), nil)).to be(true)
    end

    it "does not stop when the cursor stands elsewhere" do
      bound = described_class.to(:two)
      expect(bound.stops?(journey_double(cursor: :one), nil)).to be(false)
    end

    it "ignores the attempted stage entirely" do
      bound = described_class.to(:two)
      expect(bound.stops?(journey_double(cursor: :two), :one)).to be(true)
      expect(bound.stops?(journey_double(cursor: :one), :two)).to be(false)
    end

    it "describes itself" do
      expect(described_class.to(:two).description).to eq("to: :two")
    end
  end

  describe ".through" do
    it "stops when the named stage was just attempted and did not snag" do
      bound = described_class.through(:one)
      expect(bound.stops?(journey_double(cursor: :two, error: false), :one)).to be(true)
    end

    it "does not stop when the named stage was attempted but snagged" do
      bound = described_class.through(:one)
      expect(bound.stops?(journey_double(cursor: :one, error: true), :one)).to be(false)
    end

    it "does not stop before any step has run" do
      bound = described_class.through(:one)
      expect(bound.stops?(journey_double(cursor: :embark, error: false), nil)).to be(false)
    end

    it "describes itself" do
      expect(described_class.through(:one).description).to eq("through: :one")
    end
  end

  describe "the base class" do
    it "raises NotImplementedError from #stops?" do
      expect { described_class.new(:two).stops?(journey_double(cursor: :two), nil) }
        .to raise_error(NotImplementedError)
    end

    it "raises NotImplementedError from #description" do
      expect { described_class.new(:two).description }.to raise_error(NotImplementedError)
    end
  end
end
