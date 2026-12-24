# frozen_string_literal: true

require "spec_helper"

# A durable run: what a transact recorded reaches the row at the stage
# boundary, so a reload replays it, and a refused answer stays refused.
RSpec.describe "Journey transact on a durable run" do # rubocop:disable RSpec/DescribeClass
  let(:haven) { Journeys::Journey::MemoryHaven.new }
  let(:haven_registry) { Journeys::Journey::HavenRegistry.new("TransactDurableProbe" => haven) }

  around {|example| Journeys::Journey.with_havens(haven_registry) { example.run } }

  before do
    stub_const("TransactDurableProbe", Class.new do
      include Journeys::Journey::Durable

      field :owner, required: true
      field :run_id
      field :fail_settle, default: true

      def self.launched = @launched ||= []

      stage def relaunch = self.run_id = relaunch_chunk(chunk: 3)

      stage def settle = (raise "outage" if fail_settle)

      docket unique_by: :chunk, as: Integer
      transact def relaunch_chunk!(chunk:) = (TransactDurableProbe.launched << chunk).size
    end)
  end

  it "replays a recorded answer after a reload instead of handing the effect over again" do
    run = TransactDurableProbe.new(owner: "someone")
    run.traverse
    expect([run.snagged?, run.run_id]).to eq([true, 1])

    resumed = TransactDurableProbe.find(run.id)
    resumed.fail_settle = false
    resumed.__send__(:relaunch_chunk, chunk: 3)
    resumed.traverse

    expect([resumed.succeeded?, resumed.run_id, TransactDurableProbe.launched]).to eq([true, 1, [3]])
  end

  it "reads the same recorded answers back after a reload" do
    run = TransactDurableProbe.new(owner: "someone")
    run.traverse
    expect(run.transact_answers(:relaunch_chunk)).to eq([1])

    expect(TransactDurableProbe.find(run.id).transact_answers(:relaunch_chunk)).to eq([1])
  end

  it "keeps a refused answer refused after a reload, never handing the effect over again" do
    TransactDurableProbe.transact(:relaunch_chunk) do |chunk:|
      TransactDurableProbe.launched << chunk
      "run-3"
    end
    run = TransactDurableProbe.new(owner: "someone")
    run.traverse
    expect(run.error).to be_a(Journeys::Journey::UnanswerableTransact)

    TransactDurableProbe.find(run.id).traverse

    expect(TransactDurableProbe.launched).to eq([3])
    expect(TransactDurableProbe.find(run.id).error.to_s).to match(/handed over with no answer recorded/)
  end
end
