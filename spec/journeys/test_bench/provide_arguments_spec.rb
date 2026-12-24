# frozen_string_literal: true

require "spec_helper"

# The grammar of `provide`, shared by the example's standing provisions and
# the scout: one address and a block, or `name: value` pairs.
RSpec.describe Journeys::Journey::TestBench::ProvideArguments do
  let(:need) { Journeys::Journey::Need }

  def entries(*address, **pairs, &block) = described_class.entries(*address, **pairs, &block)

  it "reads one address and a block" do
    block = ->(_journey) { :third }

    expect(entries(:answer, 3, &block))
      .to eq([described_class::Entry.new(need: need[:answer, 3], block:, value: nil)])
  end

  it "reads pairs as bare addresses" do
    expect(entries(answer: 1, other: 2).map(&:need)).to eq([need[:answer], need[:other]])
  end

  it "checks pair names against the grammar" do
    expect { entries("Odd Name": 1) }.to raise_error(ArgumentError, /Need: a name is lowercase snake_case/)
  end

  it "checks a block's address against the grammar" do
    expect { entries(:answer, nil) { :x } }.to raise_error(ArgumentError, /an instance may not be nil/)
  end

  it "refuses an address without a block" do
    expect { entries(:answer, 3) }
      .to raise_error(ArgumentError, /provide\(answer\[3\]\) takes a block: provide\(:answer, id\) \{ … \}/)
  end

  it "refuses an address together with pairs" do
    expect { entries(:answer, other: 2) }.to raise_error(ArgumentError, /defines one address/)
  end

  it "refuses a block naming a second positional parameter, required or optional" do
    expect { entries(:answer) {|_journey, _id| :two } }
      .to raise_error(ArgumentError, /a provide block receives the journey/)
    expect { entries(:answer) {|_journey, _id = nil| :two } }
      .to raise_error(ArgumentError, /receives the journey/)
  end

  it "accepts a block with a splat, alone or after the journey" do
    expect(entries(:answer) {|*_args| :any }.sole.need).to eq(need[:answer])
    expect(entries(:answer) {|_journey, *_rest| :any }.sole.need).to eq(need[:answer])
  end

  it "calls a block that names a parameter journey-taking, and nothing else" do
    expect(entries(:answer) {|_journey| :computed }.sole).to be_journey_taking
    expect(entries(:answer) { :fixed }.sole).not_to be_journey_taking
    expect(entries(answer: ->(_journey) { :callable }).sole).not_to be_journey_taking
    expect(entries(:answer) {|key: nil| key }.sole).not_to be_journey_taking
    expect(entries(:answer) {|key:| key }.sole).not_to be_journey_taking
    expect(entries(:answer) {|**options| options }.sole).not_to be_journey_taking
  end

  it "describes a refused String instance by its length only" do
    expect { entries(:answer, "a@b.c") }
      .to raise_error(ArgumentError, /provide\(answer\[<a String of 5 characters>\]\)/)
  end
end
