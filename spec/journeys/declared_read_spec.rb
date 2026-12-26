# frozen_string_literal: true

require "spec_helper"

# A need is a **read**, not a collaborator: the stage that reads its accessor
# is the stage that resolves it, which is where its default is exercised and
# where the sweep looks for the passthrough group.
# rubocop:disable RSpec/DescribeClass
RSpec.describe "Journeys.need read" do
  # :reek:UtilityFunction — a spec-local fixture builder; no instance state.
  def reading_class(name = "ReadDeclarer", &body)
    klass = Class.new do
      include Journeys::Journey
      attr_reader :seen, :warmed

      stage def prepare = @warmed = instance_variable_defined?(:@completion)
      stage def call_transcriber = @seen = completion
      need(:completion) { :from_the_model }
    end
    klass.class_eval(&body) if body
    stub_const(name, klass)
    klass
  end

  describe "when it resolves" do
    it "is left alone by provisioning, which asks nothing" do
      journey = reading_class.new
      journey.traverse(through: :prepare)

      expect(journey.warmed).to be(false)
    end

    it "resolves when a stage reads its accessor" do
      journey = reading_class.new
      journey.traverse

      expect(journey.seen).to eq(:from_the_model)
    end

    it "is targeted by a provide like any other need" do
      journey = reading_class.new
      journey.provisioner = { completion: :canned }
      journey.traverse

      expect(journey.seen).to eq(:canned)
    end

    it "counts as declared, so a journey with reads can still charter its needs" do
      expect { reading_class("CharteredReader") { charter :needs } }.not_to raise_error
    end
  end
end
# rubocop:enable RSpec/DescribeClass
