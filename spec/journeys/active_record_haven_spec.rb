# frozen_string_literal: true

require "spec_helper"
require_relative "../support/sqlite_runs"

RSpec.describe Journeys::ActiveRecordHaven do
  include_context "with a table of runs"


  describe "writing" do
    it "writes a row at launch, so a strategy has an id to enqueue" do
      run = new_run
      Journeys::Journey.outfitted(Journeys::Journey.ambient_outfit.with(launch_strategy: ->(_run) {})) { run.launch }

      expect(row_of(run)).to have_attributes(owner: "someone", count: 0, failed: false, ended_at: nil)
      expect(RunProbe::Record.journey_in_flight).to contain_exactly(row_of(run))
    end

    it "writes in a savepoint of its own, and answers when the run was first lodged" do
      run = new_run
      RunProbe::Record.transaction { run.journey_lodging.write_isolated }

      expect(run.journey_lodging.lodged_at).to be_within(60).of(Time.now)
      expect(row_of(run).stage).to eq("embark")
    end

    it "writes registers, fields and members to columns of their own at each boundary" do
      run = new_run
      run.traverse(through: :gather)

      expect(row_of(run)).to have_attributes(stage: "hand_over", log: %w[embark gather], count: 2, scratch: "in flight",
                                             tally: '{"seen":2}', snapshot_schema_version: 1)
    end

    it "clears the member and in-flight columns at arrival, and stamps the ending once" do
      run = new_run
      run.traverse(wait: false)
      clock.advance(301)
      ended_at = clock.now
      RunProbe.find(run.id).traverse

      expect(row_of(run)).to have_attributes(stage: "finished", count: 3, tally: nil, scratch: nil,
                                             ended_at:, wake_at: nil, wake_key: nil)
      expect(RunProbe::Record.journey_ended).to contain_exactly(row_of(run))
      expect(RunProbe::Record.journey_in_flight).to be_empty
    end

    it "records a declared failure's reason, and restores it as the Symbol it was" do
      RunProbe.trouble = -> { fail!(:out_of_stock) }
      run = new_run
      run.traverse

      expect(row_of(run)).to have_attributes(failed: true, abandonment_reason: "out_of_stock",
                                             error_message: "out_of_stock", ended_at: clock.now)
      expect(RunProbe.find(run.id)).to have_attributes(failed?: true, error: :out_of_stock)
    end

    it "names a snag's exception by class, never by what it said" do
      RunProbe.trouble = -> { raise ArgumentError, "card 4242 declined" }
      run = new_run
      run.traverse

      expect(row_of(run)).to have_attributes(failed: false, error_message: "ArgumentError", ended_at: nil)
      expect(RunProbe.find(run.id)).to be_snagged
    end
  end

  describe "restoring in a fresh process" do
    it "restores registers, fields and members" do
      run = new_run
      run.traverse(through: :gather)

      found = RunProbe.find(run.id)

      expect(found).to have_attributes(cursor: :hand_over, owner: "someone", count: 2, scratch: "in flight")
      expect(found.log).to include("gather")
      expect(found.instance_variable_get(:@tally)).to eq({ "seen" => 2 })
      expect(found).to be_journey_restored
    end

    it "restores the enacted ledger, so an effect is not handed over twice" do
      run = new_run
      run.traverse(through: :hand_over)

      2.times { RunProbe.find(run.id).__send__(:hand_over, kind: "charge") }

      expect(RunProbe.handed).to eq([["charge", run.id]])
    end

    it "restores a wait with the moment it wakes, and goes on once that has come" do
      run = new_run
      run.traverse(wait: false)
      wake_at = clock.now + 300

      expect(row_of(run)).to have_attributes(stage: "rest", wake_at:)
      expect(RunProbe::Record.journey_due_to_wake).to be_empty
      expect(RunProbe.find(run.id)).to be_waiting.and have_attributes(waiting_on: have_attributes(wake_at:))

      clock.advance(301)

      expect(RunProbe::Record.journey_due_to_wake).to contain_exactly(row_of(run))
      expect(RunProbe.find(run.id).traverse(wait: false)).to be_finished
    end

    it "answers a run that is not there as that run's own fault" do
      expect { RunProbe.find(404) }
        .to raise_error(Journeys::Journey::FaultyRecordError, /RunProbe 404 could not be restored: ActiveRecord::RecordNotFound/)
    end

    it "answers a column that does not parse as that run's own fault" do
      run = new_run
      run.traverse(through: :gather)
      row_of(run).update_columns(tally: "{not json")

      expect { RunProbe.find(run.id) }.to raise_error(Journeys::Journey::FaultyRecordError, /JSON::ParserError/)
    end
  end

  describe "refusals" do
    it "loses a race to a newer write" do
      run = new_run
      run.traverse(to: :gather)
      RunProbe.find(run.id).traverse(through: :gather)

      expect { run.continue }.to raise_error(Journeys::Journey::StaleStoreError, /ActiveRecord::StaleObjectError/)
    end

    it "loses a claim to a newer write, and takes the claim's writes back" do
      run = new_run
      run.traverse(to: :gather)
      RunProbe.find(run.id).traverse(through: :gather)

      expect { run.journey_lodging.claim_current { row_of(run).update_columns(owner: "claimed") } }
        .to raise_error(Journeys::Journey::StaleStoreError)
      expect(row_of(run).owner).to eq("someone")
    end

    it "holds a claim that nothing moved, and keeps writing after it" do
      run = new_run
      run.traverse(to: :gather)

      expect(run.journey_lodging.claim_current { :claimed }).to eq(:claimed)
      expect { run.continue }.not_to raise_error
    end

    it "answers the store's own refusal as a store error" do
      run = new_run
      ActiveRecord::Base.connection.drop_table(:run_probes)

      expect { run.launch }.to raise_error(Journeys::Journey::StoreError) {|error|
        expect(error).not_to be_a(Journeys::Journey::FaultyRecordError)
        expect(error.refused_by).to eq(ActiveRecord::StatementInvalid)
      }
    end
  end

  describe "the column audit, when a class is admitted" do
    it "names the haven's columns the table lacks" do
      ActiveRecord::Base.connection.remove_column(:run_probes, :enacted)
      ActiveRecord::Base.connection.remove_column(:run_probes, :wake_at)

      expect { new_run }.to raise_error(Journeys::Journey::ConfigurationError,
                                        /RunProbe in RunProbe::Record: missing columns the haven needs: enacted, wake_at/)
    end

    it "names each field and persisted member with no column" do
      RunProbe.field :note
      RunProbe.snapshot :extra

      expect { new_run }.to raise_error(Journeys::Journey::ConfigurationError, /declared with no column: note, extra/)
    end

    it "asks no column of a member that never persists" do
      RunProbe.snapshot handle: { persist: false }

      expect { new_run }.not_to raise_error
    end

    it "refuses a field named for a column the haven writes" do
      RunProbe.field :wake_at

      expect { new_run }
        .to raise_error(Journeys::Journey::ConfigurationError, /fields named for columns the haven writes: wake_at/)
    end

    it "refuses a record that persists another journey" do
      RunProbe::Record.persists "Other"

      expect { new_run }.to raise_error(Journeys::Journey::ConfigurationError, /the record persists "Other", not "RunProbe"/)
    end

    it "refuses a record class that does not exist" do
      registry = Journeys::Journey::HavenRegistry.new("RunProbe" => described_class.new(record: "RunProbe::Nope"))

      Journeys::Journey.with_havens(registry) do
        expect { new_run }.to raise_error(Journeys::Journey::ConfigurationError, /RunProbe::Nope.*does not exist/)
      end
    end
  end
end
