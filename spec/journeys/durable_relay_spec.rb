# frozen_string_literal: true

require "spec_helper"
require_relative "../support/sqlite_runs"

# A relay between durable journeys (ADR-0016): the run that relays stores who
# it relayed to, so a crash after the relay stage loses no leg.
# rubocop:disable RSpec/DescribeClass
RSpec.describe "a relay between durable journeys" do
  describe "in the memory haven" do
    let(:haven_registry) do
      Journeys::Journey::HavenRegistry.new("FirstLeg" => Journeys::Journey::MemoryHaven.new,
                                           "SecondLeg" => Journeys::Journey::MemoryHaven.new)
    end

    around {|example| Journeys::Journey.with_havens(haven_registry) { example.run } }

    before do
      stub_const("SecondLeg", Class.new do
        include Journeys::Journey::Durable

        field :owner
        stage def work = nil
      end)
      stub_const("FirstLeg", Class.new do
        include Journeys::Journey::Durable

        singleton_class.attr_accessor :trouble

        stage def hand_over
          relay(SecondLeg, owner: "the first leg")
          FirstLeg.trouble&.call
        end

        stage def wrap_up = nil
      end)
    end

    def reloaded(run) = run.class.find(run.id)

    it "lodges the next leg when the relay stage commits" do
      first = FirstLeg.new.traverse(through: :hand_over)

      expect(SecondLeg.find(1)).to have_attributes(owner: "the first leg", journey_cursor: :embark)
      expect(first.snapshot.next_leg).to eq(["SecondLeg", 1])
    end

    it "finds the next leg again from a run loaded after the relay stage" do
      first = FirstLeg.new.traverse(through: :hand_over)

      expect(reloaded(first).journey_next_leg).to eq(SecondLeg.find(1))
      expect(reloaded(first).journey_last_leg).to eq(SecondLeg.find(1))
    end

    it "drives the next leg from a run loaded after the relay stage" do
      first = FirstLeg.new.traverse(through: :hand_over)

      reloaded(first).traverse

      expect(reloaded(first)).to be_finished
      expect(SecondLeg.find(1)).to be_finished
    end

    it "keeps the leg named first when the relay stage runs again after a crash" do
      first = FirstLeg.new
      allow(first.journey_position).to receive(:commit).and_wrap_original do |commit, stage|
        stage == :hand_over ? raise(Interrupt) : commit.call(stage)
      end
      expect { first.traverse }.to raise_error(Interrupt)

      expect(reloaded(first).journey_cursor).to eq(:hand_over)
      reloaded(first).traverse

      expect(SecondLeg.find(1)).to be_finished
      expect { SecondLeg.find(2) }.to raise_error(Journeys::Journey::FaultyRecordError)
    end

    it "lodges nothing for a relay stage that snags" do
      FirstLeg.trouble = -> { raise IOError, "the line is down" }
      first = FirstLeg.new.traverse

      expect(first).to be_journey_snagged
      expect(first.snapshot.next_leg).to be_nil
      expect { SecondLeg.find(1) }.to raise_error(Journeys::Journey::FaultyRecordError)
    end
  end

  describe "in rows" do
    include_context "with a table of runs"

    before { RunProbe.trouble = -> { relay(RunProbe, owner: "the next leg") if owner == "someone" } }

    it "names the next leg in a column of the row that relayed" do
      run = new_run.traverse(through: :gather)

      expect(row_of(run).next_leg).to eq(%(["RunProbe",#{run.id + 1}]))
      expect(RunProbe.find(run.id).journey_next_leg).to have_attributes(owner: "the next leg")
    end

    it "refuses a relay whose row has no column for the name, and lodges no leg" do
      RunProbe::Record.connection.remove_column(:run_probes, :next_leg)
      RunProbe::Record.reset_column_information

      expect { new_run.traverse(through: :gather) }
        .to raise_error(Journeys::Journey::ConfigurationError,
                        "RunProbe relays to RunProbe, and run_probes has no next_leg column to name it in; " \
                        "add a text column of that name")
      expect(RunProbe::Record.count).to eq(1)
    end
  end
end
# rubocop:enable RSpec/DescribeClass
