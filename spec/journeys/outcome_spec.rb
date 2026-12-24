# frozen_string_literal: true

require "spec_helper"

RSpec.describe Journeys::Journey::Outcome do
  it "halts a failure, whose reason is in the error register" do
    expect(described_class.failed(:no_recovery)).to be_halted.and be_error
    expect(described_class.failed(false)).to be_halted.and be_error
  end

  it "halts a failure whose reason is nil, though its error register is empty" do
    expect(described_class.failed(nil)).to be_halted
  end

  it "completes a completion and does not halt it" do
    expect(described_class.completed).to be_completed
    expect(described_class.completed).not_to be_halted
  end
end
