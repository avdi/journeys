# frozen_string_literal: true

require "spec_helper"

RSpec.describe Journeys::Journey::SnapshotMember do
  it "persists unless it says otherwise" do
    expect(described_class.new(name: :items)).to be_persist
    expect(described_class.new(name: :items, persist: false)).not_to be_persist
  end

  it "layers later options over earlier ones, leaving the earlier value alone" do
    first = described_class.new(name: :items).declare(class: String)
    second = first.declare(persist: false)

    expect([second.class_spec, second.persist?]).to eq([String, false])
    expect(first).to be_persist
  end

  it "names the archetype before the class as the codec" do
    member = described_class.new(name: :items).declare(class: String, archetype: Integer)

    expect(member.codec_spec).to eq(Integer)
  end

  it "refuses an option nothing reads where it was written" do
    expect { described_class.new(name: :items).declare(persit: false) }
      .to raise_error(ArgumentError, /snapshot :items: unknown option\(s\) \[:persit\]/)
  end

  it "reads a bare non-Hash option as an archetype" do
    expect(described_class.options_from(Integer)).to eq(archetype: Integer)
    expect(described_class.options_from(persist: false)).to eq(persist: false)
  end

  it "refuses an option written beside a member as though it were one" do
    journey = Class.new { include Journeys::Journey }

    expect { journey.snapshot :label, class: String }
      .to raise_error(ArgumentError, /\[:class\] are options of a member.*`snapshot label: \{ class: String \}`/)
    expect { journey.snapshot :audio, persist: false }.to raise_error(ArgumentError, /audio: \{ persist: false \}/)
    expect(journey.journey_snapshot_members).to be_empty
  end
end
