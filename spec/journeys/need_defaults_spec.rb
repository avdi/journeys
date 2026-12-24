# frozen_string_literal: true

require "spec_helper"

# The source a need's `default_of:` chain ends at. Whether that source has a
# block to share is its caller's question: `block_for` refuses a blockless
# one, and the sweep credits nothing for it.
RSpec.describe Journeys::Journey::NeedDefaults do
  def defaults_of(&body)
    klass = Class.new do
      include Journeys::Journey

      def self.name = "SourceProbe"
    end
    klass.class_eval(&body)
    klass.journey_declarations.need_defaults
  end

  def source_of(name, &) = defaults_of(&).source_of(name)

  it "is the need a sharer names" do
    expect(source_of(:time_x) {
      need(:now, fresh: true) { :source }
      need(:time_x, default_of: :now)
    }).to eq(:now)
  end

  it "is the last link of a chain" do
    expect(source_of(:time_y) {
      need(:now, fresh: true) { :source }
      need(:time_x, default_of: :now)
      need(:time_y, default_of: :time_x)
    }).to eq(:now)
  end

  it "is a declared root even when it has no block of its own" do
    expect(source_of(:time_x) {
      need(:now, fresh: true)
      need(:time_x, default_of: :now)
    }).to eq(:now)
  end

  it "is nil for a need that shares nothing" do
    expect(source_of(:now) { need(:now, fresh: true) { :source } }).to be_nil
  end

  it "is nil for a name the class never declared" do
    expect(source_of(:time_x) { need(:now, fresh: true) { :source } }).to be_nil
  end

  it "is nil for a chain ending at a need the class does not declare" do
    expect(source_of(:time_y) {
      need(:time_x, default_of: :never_declared)
      need(:time_y, default_of: :time_x)
    }).to be_nil
  end

  it "is nil for a chain that cycles" do
    expect(source_of(:time_r) {
      need(:time_p, default_of: :time_q)
      need(:time_q, default_of: :time_p)
      need(:time_r, default_of: :time_p)
    }).to be_nil
  end

  describe "a source with a block of its own" do
    it "is the source when it declares a block" do
      defaults = defaults_of {
        need(:now, fresh: true) { :source }
        need(:time_x, default_of: :now)
      }

      expect(defaults.block_source_of(:time_x)).to eq(:now)
    end

    it "is nil when the source has no block of its own" do
      defaults = defaults_of {
        need(:now, fresh: true)
        need(:time_x, default_of: :now)

        def now! = 1
      }

      expect(defaults.block_source_of(:time_x)).to be_nil
    end

    it "is nil for a need that shares nothing" do
      expect(defaults_of { need(:now, fresh: true) { :source } }.block_source_of(:now)).to be_nil
    end
  end
end
