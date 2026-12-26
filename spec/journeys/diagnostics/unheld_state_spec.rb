# frozen_string_literal: true

require "spec_helper"

# A stored run crosses a reload as its fields and snapshot members only.
module UnheldStateSpec
  class Loose
    include Journeys::Journey::Durable

    stage def submit = @job_id = 7
    stage def ask = @job_id
  end

  class Held
    include Journeys::Journey::Durable

    field :order_id
    snapshot :job_id, quote: { persist: false }
    need(:@rate) { 3 }

    stage def submit
      @job_id = 7
      @quote = 12
      need(:@rate)
      @nothing = nil
    end
  end

  class Namesake
    include Journeys::Journey::Durable

    need(:job_id) { |key| key * 2 }

    stage def submit = @job_id = need(:job_id, 4)
  end

  class LooseChild
    include Journeys::Journey

    snapshot :polls

    stage def ask
      @polls = 1
      @seen = true
    end
  end

  class InMemory
    include Journeys::Journey

    stage def submit = @job_id = 7
  end
end

RSpec.describe Journeys::Journey::Diagnostics::UnheldStateListener do
  let(:findings) { [] }

  def drive(klass, **given)
    havens = Journeys::Journey::HavenRegistry.new(klass.name => Journeys::Journey::MemoryHaven.new)
    outfit = Journeys::Journey.default_outfit.with(listeners: [described_class.new])
    Journeys::Journey.with_havens(havens) do
      Journeys::Journey::Diagnostics.reporting_to(findings.method(:<<)) do
        Journeys::Journey.outfitted(outfit) { klass.new(**given).traverse(wait: false) }
      end
    end
  end

  it "reports, once for the run, a variable a durable run holds outside its members" do
    drive(UnheldStateSpec::Loose)

    expect(findings.map(&:to_s)).to contain_exactly(
      a_string_matching(/Loose left :submit holding @job_id.*Declare `snapshot :job_id`/)
    )
  end

  it "reports a variable that keeps a need's answer under the need's name" do
    drive(UnheldStateSpec::Namesake)

    expect(findings.map(&:to_s)).to contain_exactly(a_string_including("left :submit holding @job_id"))
  end

  it "accepts a field, a member, a memo declared persist: false, an @-form need, and nil" do
    drive(UnheldStateSpec::Held, order_id: 4)

    expect(findings).to be_empty
  end

  it "judges a journey that is not durable but declares a snapshot member" do
    drive(UnheldStateSpec::LooseChild)

    expect(findings.map(&:to_s)).to contain_exactly(a_string_including("holding @seen"))
  end

  it "leaves a journey that is never stored alone" do
    drive(UnheldStateSpec::InMemory)

    expect(findings).to be_empty
  end
end
