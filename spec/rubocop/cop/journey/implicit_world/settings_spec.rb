# frozen_string_literal: true

require "rubocop"
require_relative "../../../../../lib/rubocop/cop/journey/implicit_world"

RSpec.describe RuboCop::Cop::Journey::ImplicitWorld::Settings do
  let(:path) { "app/models/podhost/held_run.rb" }

  def expect_refusal(cop_config, message)
    expect { described_class.new(cop_config) }
      .to raise_error(ArgumentError, message)
  end

  it "adds configured entries to the built-in ones" do
    settings = described_class.new("JourneyModules" => ["Journeying"])
    expect(settings.journey_modules).to eq(%w[Journey Durable Journeying])
  end

  it "reads a journey's lodging as a Time row stamp" do
    lodging = described_class.new({}).telltales.find { _1.label == ".lodged_at" }
    expect(lodging).to have_attributes(category: "Time", variant: :row_stamp)
  end

  it "adds configured row stamps to the built-in one, as Time" do
    stamps = described_class.new("RowStamps" => [".created_at"]).telltales.select { _1.variant == :row_stamp }
    expect(stamps.map {|stamp| [stamp.label, stamp.category] })
      .to eq([[".lodged_at", "Time"], [".created_at", "Time"]])
  end

  it "refuses a row stamp not written as a method on any receiver" do
    expect_refusal(
      {"RowStamps" => ["created_at"]},
      "Journey/ImplicitWorld: RowStamps entry `created_at` must be written " \
      "`.method`, a method called on any receiver."
    )
  end

  it "reads a held count, and 0 for a file it does not name" do
    settings = described_class.new("Held" => {"Time" => {path => 2}})
    expect([settings.allowances.held("Time", path), settings.allowances.held("Globals", path)])
      .to eq([2, 0])
  end

  it "refuses an unknown category in Telltales" do
    expect_refusal(
      {"Telltales" => {"Weather" => ["rand"]}},
      "Journey/ImplicitWorld: unknown category `Weather` in Telltales."
    )
  end

  it "refuses an unknown category in Held" do
    expect_refusal(
      {"Held" => {"Weather" => {path => 1}}},
      "Journey/ImplicitWorld: unknown category `Weather` in Held."
    )
  end

  it "refuses a telltale that fits no entry form" do
    expect_refusal(
      {"Telltales" => {"Time" => ["Time..now"]}},
      "Journey/ImplicitWorld: cannot read telltale `Time..now` in Time."
    )
  end

  it "refuses a Sql entry that is not an upper-case function name" do
    expect_refusal(
      {"Telltales" => {"Sql" => ["random"]}},
      "Journey/ImplicitWorld: cannot read telltale `random` in Sql."
    )
  end

  [0, -1, "1", 1.5].each do |count|
    it "refuses a Held count of #{count.inspect}" do
      expect_refusal(
        {"Held" => {"Time" => {path => count}}},
        "Journey/ImplicitWorld: Held Time count for " \
        "app/models/podhost/held_run.rb must be a positive integer."
      )
    end
  end

  it "refuses a journey module that is not a constant name" do
    expect_refusal(
      {"JourneyModules" => ["journeying"]},
      "Journey/ImplicitWorld: `journeying` in JourneyModules is not a " \
      "constant name."
    )
  end

  it "refuses a journey superclass that is not a constant name" do
    expect_refusal(
      {"JourneySuperclasses" => ["Podhost::AccountPurge"]},
      "Journey/ImplicitWorld: `Podhost::AccountPurge` in " \
      "JourneySuperclasses is not a constant name."
    )
  end
end
