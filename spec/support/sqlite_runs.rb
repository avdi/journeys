# frozen_string_literal: true

require "active_record"
require "journeys/active_record_haven"

# A durable journey over a real table, in an in-memory SQLite database: what
# the ActiveRecord haven and the job that drives its runs are specced against.
RSpec.shared_context "with a table of runs" do
  let(:haven) { Journeys::ActiveRecordHaven.new(record: "RunProbe::Record") }
  let(:haven_registry) { Journeys::Journey::HavenRegistry.new("RunProbe" => haven) }

  # Time is the virtual clock's, moved by `clock.advance`, so a parked run never sleeps.
  let(:clock) { Journeys::Journey::VirtualClock.new }

  around do |example|
    clocked = Journeys::Journey.ambient_outfit.with(concierge: Journeys::Journey::TestConcierge.new(clock:))
    Journeys::Journey.with_havens(haven_registry) { Journeys::Journey.outfitted(clocked) { example.run } }
  end

  before do
    ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
    ActiveRecord::Schema.verbose = false
    define_runs_table
    stub_const("RunProbe", run_probe_class)
    stub_const("RunProbe::Record", Class.new(ActiveRecord::Base) do
      include Journeys::ActiveRecordHaven::Record

      self.table_name = "run_probes"
      persists "RunProbe"
    end)
  end

  after { ActiveRecord::Base.remove_connection }

  def define_runs_table
    ActiveRecord::Schema.define do
      create_table :run_probes do |t|
        t.string :owner
        t.integer :count
        t.string :scratch
        t.text :tally
        Journeys::ActiveRecordHaven.columns(t)
        t.timestamps
      end
    end
  end

  def run_probe_class
    Class.new do
      include Journeys::Journey::Durable

      field :owner, required: true
      field :count, default: 0
      field :scratch, ending: :clear

      snapshot :tally

      def self.handed = @handed ||= []

      # What an example has the first stage meet, run as the stage itself.
      singleton_class.attr_accessor :trouble

      stage def gather
        instance_exec(&RunProbe.trouble) if RunProbe.trouble
        @tally = { "seen" => 2 }
        self.count += 2
        self.scratch = "in flight"
      end

      docket payload: -> { { kind: "charge" } }, unique_by: :kind
      stage enact def hand_over!(kind:) = RunProbe.handed << [kind, id]

      stage def rest = wait(for: 300)

      stage def settle = self.count += 1
    end
  end

  def new_run(**) = RunProbe.new(owner: "someone", **)

  def row_of(run) = RunProbe::Record.find(run.id)
end
