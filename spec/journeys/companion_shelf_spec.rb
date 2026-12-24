# frozen_string_literal: true

require "spec_helper"

# The shelf resolves companions from what it is handed, with no journey
# behind it: the declarations, the outfit's answers, an evaluator for
# defaults, and a label.
RSpec.describe Journeys::Journey::CompanionShelf do
  def declaring(name, optional: false, block: nil)
    { name => Journeys::Journey::CompanionDeclaration.new(name:, optional:, block:, surface: nil) }
  end

  def shelf(declared, answers: {}, evaluate: ->(default) { default.call })
    described_class.new(declared:, answer: answers.method(:[]), evaluate:, label: "ShelfProbe")
  end

  it "takes the outfit's answer over the default" do
    declared = declaring(:courier, block: -> { :real_courier })

    expect(shelf(declared, answers: { courier: :fake_courier }).fetch(:courier)).to eq(:fake_courier)
  end

  it "runs the default through the evaluator it was handed, once" do
    calls = []
    declared = declaring(:courier, block: -> { :real_courier })
    evaluate = ->(default) { calls.push(:evaluated) && default.call }
    companions = shelf(declared, evaluate:)
    2.times { companions.fetch(:courier) }

    expect(companions.fetch(:courier)).to eq(:real_courier)
    expect(calls).to eq([:evaluated])
  end

  it "answers nil for an optional companion nothing answers" do
    expect(shelf(declaring(:camera, optional: true)).fetch(:camera)).to be_nil
  end

  it "refuses a companion it has no declaration for" do
    expect { shelf({}).fetch(:courier) }
      .to raise_error(Journeys::Journey::StageError, /ShelfProbe declares no companion :courier/)
  end

  it "refuses a need only while a default runs" do
    companions = nil
    declared = declaring(:courier, block: -> { companions.refuse_need(:route) })
    companions = shelf(declared)

    expect { companions.refuse_need(:route) }.not_to raise_error
    expect { companions.fetch(:courier) }
      .to raise_error(Journeys::Journey::StageError, /companion :courier's default asked need :route/)
  end

  it "inspects as the names it resolved, never the companions themselves" do
    declared = declaring(:courier, block: -> { "secret-courier-state" })
    companions = shelf(declared)
    companions.fetch(:courier)

    expect(companions.inspect)
      .to eq("#<Journeys::Journey::CompanionShelf ShelfProbe resolved=[:courier]>")
  end
end
