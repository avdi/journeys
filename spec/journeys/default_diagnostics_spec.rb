# frozen_string_literal: true

require "spec_helper"

# rubocop:disable RSpec/DescribeClass
RSpec.describe "Journeys.default_diagnostics" do
  around do |example|
    seeded_outfit = Journeys.default_outfit
    seeded_posture = Journeys.default_diagnostics
    example.run
    Journeys.default_outfit = seeded_outfit
    Journeys.default_diagnostics = seeded_posture
  end

  it "dresses the default outfit in the posture a host seeds" do
    Journeys.default_diagnostics = :development

    expect(Journeys.default_outfit.posture).to eq(:development)
  end

  it "attaches that posture's listeners" do
    Journeys.default_diagnostics = :development
    attached = Journeys.default_outfit.listeners

    expect(attached).to include(a_kind_of(Journeys::Diagnostics::ShadowedNeedListener))
  end

  it "derives once, however often the outfit is read" do
    Journeys.default_diagnostics = :development

    first_read = Journeys.default_outfit

    expect(Journeys.default_outfit).to be(first_read)
  end

  it "leaves production undressed, which is the unseeded default" do
    Journeys.default_diagnostics = nil

    expect(Journeys.default_outfit.posture).to be_nil
  end
end
# rubocop:enable RSpec/DescribeClass
