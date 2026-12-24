# frozen_string_literal: true

require "spec_helper"

# rubocop:disable RSpec/DescribeClass
RSpec.describe "Journey lazy need resolution" do
  it "asks no need before the stage that reads it" do
    asked = []
    klass = Class.new do
      include Journeys::Journey
      def self.name = "UnaskedProbe"
      need(:repo) { :real_repo }
      need(:@secret) { :hidden }
      stage def use = @used = repo
      attr_reader :used
    end
    outfit_with(provisioner: ->(key) { asked << key; nil })
    journey = klass.new
    journey.traverse(to: :use)

    expect(asked).to be_empty
    expect(journey.instance_variable_defined?(:@repo)).to be(false)
    expect(journey.instance_variable_defined?(:@secret)).to be(false)
  end

  it "resolves a macro need through a provide at the stage that reads it" do
    klass = Class.new do
      include Journeys::Journey
      def self.name = "WarmProvideProbe"
      need(:repo) { :real_repo }
      stage def use = @used = repo
      attr_reader :used
    end
    journey = klass.new
    journey.traverse(provisioner: { repo: :fake_repo })
    expect(journey.used).to eq(:fake_repo)
  end
end
# rubocop:enable RSpec/DescribeClass
