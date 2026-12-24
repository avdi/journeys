# frozen_string_literal: true

require "spec_helper"

module HaveEnactedTransactFixtures
  # Two asks of one transact, answered by whatever the example provides.
  class Relaunch
    include Journeys::Journey
    def self.name = "HaveEnactedTransactFixtures::Relaunch"

    stage def relaunch = [3, 4].each {|chunk| relaunch_chunk(chunk:) }

    docket unique_by: :chunk, as: Integer
    transact def relaunch_chunk!(chunk:) = chunk * 10
  end
end

# `have_enacted` reads a transact's handover as it reads an enactment's, a
# provided answer's crossing included.
# rubocop:disable RSpec/SpecFilePathFormat -- the bench needs the fixture as described_class
RSpec.describe HaveEnactedTransactFixtures::Relaunch, type: :journey do
  subject(:relaunch) { described_class.new }

  it "matches a provided transact's handover by its payload" do
    provide(relaunch_chunk: 70)

    run = retrace

    expect(run).to have_enacted(:relaunch_chunk).with(chunk: 3)
    expect(run).to have_enacted(:relaunch_chunk, 4).once
  end

  it "fails on a payload no provided handover carried" do
    provide(relaunch_chunk: 70)

    run = retrace

    expect { expect(run).to have_enacted(:relaunch_chunk).with(chunk: 99) }
      .to raise_error(RSpec::Expectations::ExpectationNotMetError, /chunk: 3/)
  end

  passthrough enact: :relaunch_chunk do
    it "matches a transact's handover that ran for real" do
      expect(retrace).to have_enacted(:relaunch_chunk).with(chunk: 4)
    end
  end
end
# rubocop:enable RSpec/SpecFilePathFormat
