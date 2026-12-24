# frozen_string_literal: true

require "rubocop"
require_relative "../../../../../lib/rubocop/cop/journey/held/allowances"

RSpec.describe RuboCop::Cop::Journey::Held::Allowances do
  let(:path) { "app/models/podhost/held_run.rb" }

  def read(held) = described_class.new(held, cop_name: "Journey/Example", categories: %w[Loops Emits])

  def expect_refusal(held, message)
    expect { read(held) }.to raise_error(RuboCop::Cop::Journey::Held::Unreadable, message)
  end

  it "reads a held count, and 0 for a file or category it does not name" do
    allowances = read("Loops" => {path => 2})
    expect([allowances.held("Loops", path),
            allowances.held("Loops", "other.rb"), allowances.held("Emits", path)])
      .to eq([2, 0, 0])
  end

  it "holds nothing when Held is absent or a category names no files" do
    expect([read(nil).held("Loops", path), read("Loops" => nil).held("Loops", path)]).to eq([0, 0])
  end

  it "answers the categories it was given" do
    expect(read(nil).categories).to eq(%w[Loops Emits])
  end

  it "refuses an unknown category, naming the cop" do
    expect_refusal({"Loop" => {path => 1}}, "Journey/Example: unknown category `Loop` in Held.")
  end

  ["Loops", ["a.rb"], 3].each do |held|
    it "refuses a Held of #{held.inspect}" do
      expect_refusal(held, "Journey/Example: Held must map each category to its files.")
    end
  end

  [3, ["a.rb"], "a.rb"].each do |files|
    it "refuses a category of #{files.inspect}, naming the category" do
      expect_refusal({"Loops" => files}, "Journey/Example: Held Loops must map each file to a count.")
    end
  end

  [0, -1, "1", 1.5, nil].each do |count|
    it "refuses a count of #{count.inspect}" do
      expect_refusal({"Loops" => {path => count}},
                     "Journey/Example: Held Loops count for #{path} must be a positive integer.")
    end
  end
end
