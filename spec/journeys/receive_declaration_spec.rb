# frozen_string_literal: true

require "spec_helper"

RSpec.describe Journeys::Journey::ReceiveDeclaration do
  it "matches any mail when no pattern was named" do
    expect(described_class.new(name: :apply).matching).to be(Journeys::Journey::ANY_MAIL)
  end

  it "has a handler only when a block was given" do
    expect(described_class.new(name: :apply)).not_to be_handler
    expect(described_class.new(name: :apply, handler: proc { })).to be_handler
  end
end
