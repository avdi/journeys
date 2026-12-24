# frozen_string_literal: true

require "spec_helper"

# The sweep writes its record to a file, so what its listener takes from a
# need event is the name alone, whatever address the ask carried.
RSpec.describe JourneySweep do
  subject(:listener) { described_class::Listener.new }

  let(:probe) do
    Class.new {
      def self.name = "Example::Probe"
      def cursor = :ask

      private

      def journey_known_stage?(_stage) = true
    }.new
  end

  before do
    listener.call(:need_resolved, probe, need: :x, address: Journeys::Journey::Need[:x, "a@b.c"],
                                         provided: false, via: :inline, inline: true)
  end

  it "records an inline instanced read under its name only" do
    expect(listener.record.inline_reads.map(&:to_h))
      .to eq([{ journey_class: "Example::Probe", stage: :ask, name: :x }])
  end

  it "writes no instance into the record, which stays JSON-safe" do
    written = JSON.generate(listener.record.inline_reads.map(&:to_h))

    expect(JSON.parse(written, symbolize_names: true))
      .to eq([{ journey_class: "Example::Probe", stage: "ask", name: "x" }])
    expect(written).not_to include("a@b.c")
  end

  describe "a declared need's default" do
    subject(:fresh_listener) { described_class::Listener.new }

    let(:declaring_probe) do
      needs = { roll: Journeys::Journey::NeedDeclaration.new(name: :roll, fresh: true),
                count: Journeys::Journey::NeedDeclaration.new(name: :count) }
      declarations = Struct.new(:needs).new(needs)
      Class.new {
        def self.name = "Example::Probe"
        def cursor = :ask
        define_method(:journey_declarations) { declarations }

        private

        def journey_known_stage?(_stage) = true
      }.new
    end

    def resolve(name, instance, via:)
      fresh_listener.call(:need_resolved, declaring_probe,
                          need: name, address: Journeys::Journey::Need[name, instance],
                          provided: via == :provisioner, via:, inline: false)
    end

    it "records a fresh need's default as a read at the stage it resolved in" do
      resolve(:roll, "minted-token", via: :declared)
      reads = fresh_listener.record.inline_reads.map(&:to_h)

      expect(reads).to eq([{ journey_class: "Example::Probe", stage: :ask, name: :roll }])
      expect(JSON.generate(reads)).not_to include("minted-token")
    end

    it "records a fresh need answered by its raw bang method as a read" do
      resolve(:roll, "minted-token", via: :raw)

      expect(fresh_listener.record.inline_reads.map(&:to_h))
        .to eq([{ journey_class: "Example::Probe", stage: :ask, name: :roll }])
    end

    it "neither raises nor records a raw resolution of an undeclared name" do
      expect { resolve(:undeclared, nil, via: :raw) }.not_to raise_error
      expect(fresh_listener.record.inline_reads).to be_empty
    end

    it "does not record a fresh need's resolution by the provisioner" do
      resolve(:roll, "minted-token", via: :provisioner)

      expect(fresh_listener.record.inline_reads).to be_empty
    end

    it "records a declared, non-fresh need's default as a read at the stage it resolved in" do
      resolve(:count, nil, via: :declared)

      expect(fresh_listener.record.inline_reads.map(&:to_h))
        .to eq([{ journey_class: "Example::Probe", stage: :ask, name: :count }])
    end
  end
end
