# frozen_string_literal: true

require "spec_helper"

# rubocop:disable RSpec/DescribeClass, RSpec/MultipleDescribes
RSpec.describe "Journey#enact" do
  subject(:journey) { klass.new }

  let(:klass) do
    Class.new do
      include Journeys::Journey
      def self.name = "EnactProbe"

      attr_reader :greeted, :tally, :default_result

      def run_block_positional  = enact(:greet, "world") {|name| @greeted = "hello #{name}" }
      def run_block_keyword     = enact(:tally, count: 3) {|count:| @tally = count * 2 }
      def run_block_return      = enact(:noop) { :actual_action_result }
      def run_private_default   = @default_result = enact(:greet, "default")
      def run_no_action         = enact(:mystery)

      private

      def greet!(name) = @greeted = "hello #{name}"
    end
  end

  it "runs the block via the (default NullEnactor) with positional args passed through" do
    journey.run_block_positional
    expect(journey.greeted).to eq("hello world")
  end

  it "runs the block via the (default NullEnactor) with keyword args passed through" do
    journey.run_block_keyword
    expect(journey.tally).to eq(6)
  end

  it "falls to the raw bang method when no block is given" do
    journey.run_private_default
    expect(journey.greeted).to eq("hello default")
  end

  it "raises StageError naming the missing bang method when there is no action at all" do
    expect { journey.run_no_action }.to raise_error(Journeys::Journey::StageError, /mystery!/)
  end

  it "returns nil even when the action itself returns a value" do
    expect(journey.run_block_return).to be_nil
  end

  it "returns nil for the private-method default form too" do
    expect(journey.run_private_default).to be_nil
  end
end

RSpec.describe "Journey#journey_enactor" do
  subject(:journey) { klass.new }

  let(:klass) do
    Class.new do
      include Journeys::Journey
      def self.name = "EnactorReaderProbe"
    end
  end

  it "defaults to the ambient outfit's enactor" do
    expect(journey.journey_enactor).to be(ambient_outfit.enactor)
  end

  it "prefers a per-journey override" do
    override = ->(_name, _args, _kwargs, _action) { :overridden }
    journey.journey_enactor = override
    expect(journey.journey_enactor).to be(override)
  end

  it "is reachable via the enactor alias" do
    expect(journey.enactor).to be(journey.journey_enactor)
  end
end

RSpec.describe "Journey#continue and #traverse with a per-drive enactor" do
  let(:klass) do
    Class.new do
      include Journeys::Journey
      def self.name = "EnactDriveProbe"

      stage def only_stage = enact(:mark, :here) {|where| @marked = where }
      attr_reader :marked
    end
  end

  let(:manifest) { [] }
  let(:recording_enactor) do
    ->(name, args, kwargs, _action) { manifest << [name, args, kwargs] }
  end

  it "routes enactments through an enactor: passed to continue" do
    journey = klass.new
    journey.continue                                     # :embark
    journey.continue(enactor: recording_enactor)     # :only_stage
    expect(manifest).to eq([[:mark, [:here], {}]])
    expect(journey.marked).to be_nil
  end

  it "routes enactments through an enactor: passed to traverse" do
    journey = klass.new
    journey.traverse(to: :only_stage, enactor: recording_enactor)
    journey.continue
    expect(manifest).to eq([[:mark, [:here], {}]])
    expect(journey.marked).to be_nil
  end
end
# rubocop:enable RSpec/DescribeClass, RSpec/MultipleDescribes
