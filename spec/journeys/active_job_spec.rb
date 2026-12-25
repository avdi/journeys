# frozen_string_literal: true

require "spec_helper"
require "journeys/active_job"
require_relative "../support/sqlite_runs"

RSpec.describe Journeys::JourneyJob do
  include_context "with a table of runs"

  let(:queue) { ActiveJob::Base.queue_adapter }
  let(:strategy) { Journeys::ActiveJobLaunchStrategy.new }

  around do |example|
    ActiveJob::Base.logger = Logger.new(nil)
    ActiveJob::Base.queue_adapter = :test
    Journeys::Journey.outfitted(Journeys::Journey.ambient_outfit.with(launch_strategy: strategy)) { example.run }
  end


  def launched_run = new_run.tap(&:launch)

  def perform_next = ActiveJob::Base.execute(queue.enqueued_jobs.shift)

  describe Journeys::ActiveJobLaunchStrategy do
    it "enqueues the lodged run by class name and id, and leaves it where it was launched" do
      run = launched_run

      expect(queue.enqueued_jobs).to contain_exactly(
        include("job_class" => "Journeys::JourneyJob", "arguments" => ["RunProbe", run.id])
      )
      expect(row_of(run).stage).to eq("embark")
      expect(strategy).to be_queues
    end

    it "refuses the launch, naming the failure by class, when the queue cannot be reached" do
      allow(queue).to receive(:enqueue).and_raise(IOError, "redis://user:secret@queue")

      expect { launched_run }.to raise_error(Journeys::Journey::LaunchRefused, /\ARunProbe#1 was saved, but IOError\z/)
    end

    it "refuses the launch when a before_enqueue callback aborts it" do
      vetoing = Class.new(Journeys::JourneyJob) { before_enqueue { throw :abort } }
      stub_const("VetoingJob", vetoing)

      expect { new_run.tap { _1.launch_strategy = described_class.new(job: vetoing) }.launch }
        .to raise_error(Journeys::Journey::LaunchRefused, /a before_enqueue callback aborted it/)
    end
  end

  it "drives a launched run as far as its wait, and books itself for the moment it wakes" do
    run = launched_run
    perform_next

    expect(row_of(run)).to have_attributes(stage: "rest", count: 2)
    expect(queue.enqueued_jobs).to contain_exactly(
      include("arguments" => ["RunProbe", run.id], :at => (clock.now + 300).to_f)
    )
  end

  it "drives the run to its end once the wake has come" do
    run = launched_run
    perform_next
    clock.advance(301)
    perform_next

    expect(RunProbe.find(run.id)).to be_finished.and have_attributes(count: 3)
    expect(RunProbe.handed).to eq([["charge", run.id]])
    expect(queue.enqueued_jobs).to be_empty
  end

  it "does nothing for a run that is over" do
    run = launched_run
    perform_next
    clock.advance(301)
    perform_next

    expect { described_class.perform_now("RunProbe", run.id) }.not_to(change { row_of(run).lock_version })
    expect(queue.enqueued_jobs).to be_empty
  end

  it "raises a snag, so the queue's retry drives the run again" do
    RunProbe.trouble = -> { raise IOError, "the warehouse is down" }
    run = launched_run

    expect { perform_next }.to raise_error(IOError)

    RunProbe.trouble = nil
    described_class.perform_now("RunProbe", run.id)
    expect(row_of(run).stage).to eq("rest")
  end

  describe "a run that relays to a durable successor" do
    let(:haven_registry) do
      Journeys::Journey::HavenRegistry.new("RunProbe" => haven, "RelayProbe" => Journeys::Journey::MemoryHaven.new)
    end

    before do
      stub_const("RelayProbe", Class.new do
        include Journeys::Journey::Durable

        stage def hand_on = relay(RunProbe, owner: "the predecessor")
      end)
    end

    def successor_row = RunProbe::Record.sole

    it "books the successor's wake for the successor" do
      relay = RelayProbe.new.tap(&:launch)
      perform_next

      expect(RelayProbe.find(relay.id)).to be_finished
      expect(successor_row.stage).to eq("rest")
      expect(queue.enqueued_jobs).to contain_exactly(
        include("arguments" => ["RunProbe", successor_row.id], :at => (clock.now + 300).to_f)
      )
    end

    it "drives the successor to its end once the wake has come" do
      RelayProbe.new.launch
      perform_next
      clock.advance(301)
      perform_next

      expect(RunProbe.find(successor_row.id)).to be_finished
      expect(queue.enqueued_jobs).to be_empty
    end

    it "gives a snagged successor a job of its own, whose retry is the queue's" do
      RunProbe.trouble = -> { raise IOError, "the warehouse is down" }
      RelayProbe.new.launch

      perform_next

      expect(successor_row.stage).to eq("gather")
      expect(queue.enqueued_jobs).to contain_exactly(include("arguments" => ["RunProbe", successor_row.id]))
      expect { perform_next }.to raise_error(IOError)
    end
  end

  it "completes for a declared failure, which is at rest" do
    RunProbe.trouble = -> { fail!(:out_of_stock) }
    run = launched_run

    expect { perform_next }.not_to raise_error
    expect(row_of(run)).to have_attributes(failed: true, abandonment_reason: "out_of_stock")
  end

  it "retries after losing a race to another writer" do
    run = launched_run
    queue.enqueued_jobs.clear
    allow(RunProbe).to receive(:find).and_raise(Journeys::Journey::StaleStoreError)

    described_class.perform_now("RunProbe", run.id)

    expect(queue.enqueued_jobs).to contain_exactly(include("arguments" => ["RunProbe", run.id], "executions" => 1))
  end
end
