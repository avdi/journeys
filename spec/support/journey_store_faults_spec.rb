# frozen_string_literal: true

require "spec_helper"

RSpec.describe JourneyStoreFaults do
  around {|example| Journeys::Journey.with_havens(Journeys::Journey.havens.with("RefusedProbe" => Journeys::Journey::MemoryHaven.new)) { example.run } }

  before do
    stub_const("RefusedProbe", Class.new do
      include Journeys::Journey::Durable

      stage def only = nil
    end)
  end

  it "refuses the first write of a run of the class, in any kind of example" do
    script = refuse_lodging(RefusedProbe, with: IOError)

    expect { RefusedProbe.new.launch }.to raise_error(Journeys::Journey::StoreError)
    expect(script).to be_fired
  end

  it "refuses the write that ends a run" do
    refuse_ending(RefusedProbe, with: IOError, once: true)

    expect { RefusedProbe.new.launch }.to raise_error(Journeys::Journey::StoreError)
  end

  describe "a script that has not fired" do
    let(:passed) { instance_double(RSpec::Core::Example, exception: nil, pending?: false, skipped?: false, metadata: {}) }
    let(:failed) { instance_double(RSpec::Core::Example, exception: IOError.new, pending?: false, skipped?: false, metadata: {}) }

    before { refuse_lodging(RefusedProbe, with: IOError) }

    after { expect { RefusedProbe.new.launch }.to raise_error(Journeys::Journey::StoreError) }

    it "fails the example that armed it" do
      expect { described_class.settle(passed, journey_store_faults) }
        .to raise_error(Journeys::Journey::Diagnostics::Complaint, /refusal_unfired/)
    end

    it "says nothing over an example that has failed already" do
      expect { described_class.settle(failed, journey_store_faults) }.not_to raise_error
    end
  end
end
