# frozen_string_literal: true

require "spec_helper"

# An example's provision over a travelog's of the same address: the example's
# answers, and neither is reported as a provision nothing read.
module ShadowingProvisionSpec
  Outage = Class.new(StandardError)

  class Quote
    include Journeys::Journey

    attr_reader :price

    stage def ask = @price = need(:price) { 1 }
  end

  class Payment
    include Journeys::Journey

    attr_reader :charge_id

    stage def charge = @charge_id = pay(amount: 1)

    docket to: Integer
    transact def pay!(amount:) = amount
  end
end

RSpec.describe ShadowingProvisionSpec::Quote, type: :journey do
  travelog :default do
    provide price: 1
    traverse
  end

  it "snags on an example's provision that raises" do
    provide(:price) { raise ShadowingProvisionSpec::Outage }

    expect(walk(:ask, expect: be_snagged).error).to be_a(ShadowingProvisionSpec::Outage)
  end
end

RSpec.describe ShadowingProvisionSpec::Payment, type: :journey do
  travelog :default do
    provide pay: 1
    traverse
  end

  it "answers a transact from the example's provision" do
    provide pay: 2

    expect(walk(:charge).charge_id).to eq(2)
  end

  it "snags on an example's transact provision that raises" do
    provide(:pay) { raise ShadowingProvisionSpec::Outage }

    expect(walk(:charge, expect: be_snagged).error).to be_a(ShadowingProvisionSpec::Outage)
  end
end
