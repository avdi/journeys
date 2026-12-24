# frozen_string_literal: true

require "spec_helper"

# rubocop:disable RSpec/DescribeClass
RSpec.describe "Journey.default_diagnostics" do
  around do |example|
    seeded_outfit = Journeys::Journey.default_outfit
    seeded_posture = Journeys::Journey.default_diagnostics
    example.run
    Journeys::Journey.default_outfit = seeded_outfit
    Journeys::Journey.default_diagnostics = seeded_posture
  end

  it "dresses the default outfit in the posture a host seeds" do
    Journeys::Journey.default_diagnostics = :development

    expect(Journeys::Journey.default_outfit.posture).to eq(:development)
  end

  it "attaches that posture's listeners" do
    Journeys::Journey.default_diagnostics = :development
    attached = Journeys::Journey.default_outfit.listeners

    expect(attached).to include(a_kind_of(Journeys::Journey::Diagnostics::ShadowedNeedListener))
  end

  it "derives once, however often the outfit is read" do
    Journeys::Journey.default_diagnostics = :development

    first_read = Journeys::Journey.default_outfit

    expect(Journeys::Journey.default_outfit).to be(first_read)
  end

  it "leaves production undressed, which is the unseeded default" do
    Journeys::Journey.default_diagnostics = nil

    expect(Journeys::Journey.default_outfit.posture).to be_nil
  end
end
# rubocop:enable RSpec/DescribeClass
