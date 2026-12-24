# frozen_string_literal: true

require "spec_helper"

# §D.4: `.for`'s resolution of `Scout#continue(expect:)`'s shape into the right
# family member. The members' own behavior — `met?`, `assert_askable!`
# raising, message wording — is exercised end-to-end through `Scout#continue`
# in `scout_spec.rb`; this covers only which member `.for` picks.
RSpec.describe Journeys::Journey::TestBench::Expectation do
  describe ".for" do
    it "resolves nil to Anything" do
      expect(described_class.for(nil)).to be_a(described_class::Anything)
    end

    it "resolves a predicate Symbol (trailing ?) to Predicate" do
      expect(described_class.for(:snagged?)).to be_a(described_class::Predicate)
    end

    it "resolves a bare Symbol to Stage" do
      expect(described_class.for(:some_stage)).to be_a(described_class::Stage)
    end

    it "resolves anything else to Matcher" do
      expect(described_class.for(->(journey) { journey.nil? })).to be_a(described_class::Matcher)
    end
  end
end
