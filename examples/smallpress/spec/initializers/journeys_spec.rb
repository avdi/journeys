require "rails_helper"

RSpec.describe "The diagnostics the app wears" do
  let(:asks_twice) do
    Class.new do
      include Journeys::Journey

      def self.name = "AsksTwice"

      stage def ask = 2.times { need(:answer) { 42 } }
    end
  end

  it "is the development posture outside production" do
    expect(Journeys::Journey.default_outfit.posture).to eq(:development)
  end

  it "writes a finding to the log, and the run goes on" do
    allow(Rails.logger).to receive(:warn)

    run = asks_twice.new.traverse

    expect(run).to be_succeeded
    expect(Rails.logger).to have_received(:warn).with(/AsksTwice asked :answer twice in one attempt at :ask/)
  end
end
