# frozen_string_literal: true
class InlineBenchCharge
  include Journeys::Journey
  attr_reader :answer
  stage def charge
    @answer = transact(:charge_card, as: Symbol, amount: 5) { |amount:| raise "real gateway" }
  end
end
RSpec.describe InlineBenchCharge, type: :journey do
  it "is answered by a provision" do
    provide charge_card: :charged
    run = walk(:charge, expect: :arrive)
    expect(run.answer).to eq(:charged)
    expect(run).to have_enacted(:charge_card).with(amount: 5)
  end
  it "is refused unprovided" do
    expect { walk(:charge) }.to raise_error(/unprovided transact/)
  end
end
