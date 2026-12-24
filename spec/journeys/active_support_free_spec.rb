# frozen_string_literal: true

require "English"
require "spec_helper"

# ADR-0023: `lib/journey` is pure Ruby — no Rails, no database, no facade. The
# only way to catch a reach back across that boundary is to actually load the
# tree with neither reachable, and then call into each seam that once reached
# for ActiveSupport, in a subprocess: every other spec in this suite runs
# *through* `rails_helper`, so `ActiveSupport` is already loaded process-wide
# by the time any of them could notice its absence. `--disable-gems` is what
# makes ActiveSupport genuinely unloadable rather than merely unloaded by
# default — clearing `RUBYOPT`/`BUNDLE_GEMFILE` alone only stops the ambient
# `bundler/setup` auto-require; RubyGems itself, left enabled, could still
# activate `activesupport` the moment anything explicitly required it.
#
# The probe drives real call sites — a traversed journey, an excursion, a
# promoted excursion, an enactment — rather than only the extracted helper
# methods (`Journey.demodulize`/`Journey.underscore`, `Concierge#now`), so a
# correctly-written helper wired to the wrong call site still fails here.
# `Sweep::Report#subject_name` composes the same `demodulize`/`underscore`
# pair `Excursion#synthesized_name` does below; it is not separately driven.
# rubocop:disable RSpec/DescribeClass
RSpec.describe "lib/journey without ActiveSupport" do
  def journey_lib = File.expand_path("../../lib", __dir__)

  def standalone_probe_script
    <<~'RUBY'
      $LOAD_PATH.unshift(ARGV.fetch(0))
      require "journeys/journey"
      raise "ActiveSupport loaded" if defined?(ActiveSupport)

      # A real journey drives the itinerary, the fabricator, and declaration
      # inheritance end to end.
      class StandaloneProbeParent
        include Journeys::Journey
        snapshot :seen
        snapshot_version 3
      end

      class StandaloneProbeJourney < StandaloneProbeParent
        stage def step = (@seen = probe_companion)

        companion(:probe_companion) { :ok }
      end

      journey = StandaloneProbeJourney.new
      Journeys::Journey.inline_conveyance(journey) {}
      raise "journey did not complete: #{journey.journey_error.inspect}" unless journey.journey_succeeded?
      raise "companion did not resolve" unless journey.instance_variable_get(:@seen) == :ok
      raise "declarations did not inherit" unless StandaloneProbeJourney.journey_declarations.snapshot_members.include?(:seen)

      # journey_superclass_value (try -> respond_to?): a subclass declaring no
      # snapshot_version of its own reads its superclass's through it.
      raise "snapshot_version did not inherit" unless StandaloneProbeJourney.snapshot_version == 3

      # Journey.clock: the seam itself, and every concierge that reads time
      # through it.
      raise "clock wrong type" unless Journeys::Journey.clock.call.is_a?(Time)
      raise "Concierge#now wrong type" unless Journeys::Journey::Concierge.new.now.is_a?(Time)

      # Journey.clocked: a bound clock answers Journey.now inside the block,
      # and the process clock answers again once it ends.
      Journeys::Journey.clocked(-> { Time.at(0) }) do
        raise "unbound" unless Journeys::Journey.now == Time.at(0)
      end
      raise "binding outlived its block" if Journeys::Journey.now == Time.at(0)

      # TestConcierge/TestFiberConcierge#now and #advance (delegate -> explicit
      # forwarding methods).
      tc = Journeys::Journey::TestConcierge.new(clock: Journeys::Journey::VirtualClock.new(now: Time.now))
      before = tc.now
      tc.advance(5)
      raise "TestConcierge#advance broken" unless tc.now == before + 5

      tfc = Journeys::Journey::TestFiberConcierge.new(clock: Journeys::Journey::VirtualClock.new(now: Time.now))
      before = tfc.now
      tfc.advance(3)
      raise "TestFiberConcierge#advance broken" unless tfc.now == before + 3

      # Concierge#select_on's non_empty helper (replacing .presence), inherited
      # by FiberConcierge#linger too.
      concierge = Journeys::Journey::Concierge.new
      raise "non_empty(empty) should answer nil" unless concierge.send(:non_empty, []).nil?
      raise "non_empty(non-empty) should pass through" unless concierge.send(:non_empty, [1]) == [1]

      # Excursion#synthesized_name (demodulize/underscore), via a real,
      # unaddressed excursion's provisioner consult.
      class StandaloneProbeChild
        include Journeys::Journey
        stage def only = nil
      end

      class StandaloneProbeExcursionOwner
        include Journeys::Journey
        stage def drive = excurse(StandaloneProbeChild)
      end

      owner = StandaloneProbeExcursionOwner.new
      Journeys::Journey.inline_conveyance(owner) {}
      raise "excursion did not complete: #{owner.journey_error.inspect}" unless owner.journey_succeeded?

      # ExcursionDeclaration::Promotion#keywords_of (index_with -> to_h), via a
      # real promoted excursion driven with keyword arguments.
      class StandaloneProbePromotedOwner
        include Journeys::Journey
        attr_reader :seen

        excursion def greet!(name:) = (@seen = name)
      end

      promoted_owner = StandaloneProbePromotedOwner.new
      promoted_owner.send(:greet, name: "ok")
      raise "promoted excursion keyword forwarding broken" unless promoted_owner.seen == "ok"

      # Handover#now (Time.current -> Journey.clock.call), via a real enact.
      class StandaloneProbeEnactor
        include Journeys::Journey
        def run = enact(:ping) { nil }
      end

      enactor = StandaloneProbeEnactor.new
      enactor.run
      raise "enact did not record" unless enactor.journey_enacted.include?(:ping)

      # Wait.from_data: the round trip through plain ISO-8601 strings.
      wake_at = Time.now.round
      wait = Journeys::Journey::Wait.restore(wake_key: "k", wake_at:, description: "d")
      restored = Journeys::Journey::Wait.from_data(wait.to_data)
      raise "Wait round trip lost its wake_at" unless restored.wake_at == wake_at
      raise "Wait.from_data(nil) should answer nil" unless Journeys::Journey::Wait.from_data(nil).nil?
      raise "Wait.from_data({}) should answer nil" unless Journeys::Journey::Wait.from_data({}).nil?

      # EnactedLedger: blank-data handling and cross-type equality.
      ledger = Journeys::Journey::EnactedLedger.from_data(nil)
      raise "EnactedLedger.from_data(nil) should be empty" unless ledger.empty?
      raise "EnactedLedger#== should tolerate a non-ledger" if ledger == "nope"
      raise "EnactedLedger#== should still compare ledgers" unless ledger == Journeys::Journey::EnactedLedger.from_data({})

      # Journey.demodulize / Journey.underscore: the acronym/digit edge
      # neither call site above happens to produce a name shaped like.
      raise "demodulize broken" unless Journeys::Journey.demodulize("Foo::BarBaz") == "BarBaz"
      raise "underscore broken" unless Journeys::Journey.underscore("BarBaz") == "bar_baz"
      raise "underscore digit-acronym broken" unless Journeys::Journey.underscore("OAuth2Client") == "o_auth2_client"

      # Address.coerce: parsing a written address, and refusing a bad one.
      raise "Address" unless Journeys::Journey::Need.coerce("now[3]") == Journeys::Journey::Need[:now, 3]
      begin
        Journeys::Journey::Need.coerce("now[007]")
        raise "Address accepted a non-canonical integer"
      rescue ArgumentError
        nil
      end

      # TestBench::Ticks: a provide_fresh series stepping a Time by Numeric
      # seconds.
      require "journeys/test_bench"
      ticks = Journeys::Journey::TestBench::Ticks.new(from: Time.at(0), every: 300)
      raise "Ticks broken" unless ticks.to_proc.call(3) == Time.at(600)

      # TestBench::StoreFaults: a durable run's boundary write, refused
      # through a registry wrapping an in-memory haven.
      require "journeys/test_bench/store_faults"
      class StandaloneDurableProbe
        include Journeys::Journey::Durable
        field :owner
        stage def only = nil
      end

      faults = Journeys::Journey::TestBench::StoreFaults.new
      memory = Journeys::Journey::HavenRegistry.new("StandaloneDurableProbe" => Journeys::Journey::MemoryHaven.new)
      Journeys::Journey.with_havens(faults.registry_over(memory)) do
        run = StandaloneDurableProbe.new(owner: "o").tap { _1.traverse(to: :only) }
        faults.refuse_write(StandaloneDurableProbe, at: :only, with: RuntimeError)
        begin
          run.continue
          raise "the boundary write was not refused"
        rescue Journeys::Journey::StoreError
          nil
        end
      end
      raise "ActiveSupport loaded by the store faults" if defined?(ActiveSupport)

      puts "OK"
    RUBY
  end

  it "loads and runs, calling into every seam ActiveSupport once leaked through" do
    output = IO.popen(
      { "RUBYOPT" => nil, "BUNDLE_GEMFILE" => nil },
      [RbConfig.ruby, "--disable-gems", "-e", standalone_probe_script, journey_lib],
      err: %i[child out], &:read
    )

    expect($CHILD_STATUS).to be_success, output
    expect(output).to include("OK")
  end
end
# rubocop:enable RSpec/DescribeClass
