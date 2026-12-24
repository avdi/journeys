# frozen_string_literal: true

require "rubocop"
require "rubocop/rspec/support"
require_relative "../../../../lib/rubocop/cop/journey/process_clock_assignment_in_spec"

# The fixtures below are strings the cop reads, not examples that run.
RSpec.describe RuboCop::Cop::Journey::ProcessClockAssignmentInSpec, :config do
  let(:ruby_version) { 3.3 }

  describe "an unrestored assignment" do
    {
      "an example" => 'it "stamps" do',
      "a before hook" => "before do",
      "a journey example" => 'it "stamps", type: :journey do',
      "a helper method" => "def reseed"
    }.each do |location, opening|
      it "is flagged in #{location}" do
        expect_offense(<<~RUBY)
          RSpec.describe Poll do
            #{opening}
              Journey.clock = c
              ^^^^^^^^^^^^^^^^^ `Journey.clock=` sets the process-wide clock, [...]
            end
          end
        RUBY
      end
    end

    it "is flagged in an example group's body" do
      expect_offense(<<~RUBY)
        RSpec.describe Poll do
          Journeys::Journey.clock = c
          ^^^^^^^^^^^^^^^^^^^^^^^^^^^ `Journeys::Journey.clock=` sets the process-wide clock, [...]
        end
      RUBY
    end

    it "is flagged at the top of a file, named from the root" do
      expect_offense(<<~RUBY)
        ::Journeys::Journey.clock = c
        ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `::Journeys::Journey.clock=` sets the process-wide clock, [...]
      RUBY
    end

    it "is flagged in an around hook that does not restore it" do
      expect_offense(<<~RUBY)
        RSpec.describe Poll do
          around do |example|
            Journey.clock = c
            ^^^^^^^^^^^^^^^^^ `Journey.clock=` sets the process-wide clock, [...]
            example.run
          end
        end
      RUBY
    end

    it "says why, and what to do instead" do
      expect_offense(<<~RUBY)
        it { Journey.clock = c }
             ^^^^^^^^^^^^^^^^^ `Journey.clock=` sets the process-wide clock, which every later example in the process reads. Restore it from `Journey.process_clock` in an `around` hook or an `ensure`, or move a journey example's clock with `elapse` (ADR-0040 §6).
      RUBY
    end
  end

  describe "a restore that does not restore what was captured" do
    it "is flagged when the around hook restores a local not captured from the process clock" do
      expect_offense(<<~RUBY)
        RSpec.describe Poll do
          around do |example|
            seeded = Journey.clock
            example.run
          ensure
            Journey.clock = seeded
            ^^^^^^^^^^^^^^^^^^^^^^ `Journey.clock=` sets the process-wide clock, [...]
          end

          it do
            Journey.clock = c
            ^^^^^^^^^^^^^^^^^ `Journey.clock=` sets the process-wide clock, [...]
          end
        end
      RUBY
    end

    it "is flagged when the restore names a different local from the capture" do
      expect_offense(<<~RUBY)
        it do
          seeded = Journey.process_clock
          Journey.clock = c
          ^^^^^^^^^^^^^^^^^ `Journey.clock=` sets the process-wide clock, [...]
        ensure
          Journey.clock = other
          ^^^^^^^^^^^^^^^^^^^^^ `Journey.clock=` sets the process-wide clock, [...]
        end
      RUBY
    end

    it "is flagged in a sibling group of the one whose around hook restores" do
      expect_offense(<<~RUBY)
        RSpec.describe Poll do
          describe "restored" do
            around do |example|
              seeded = Journey.process_clock
              example.run
            ensure
              Journey.clock = seeded
            end
          end

          describe "unrestored" do
            it { Journey.clock = c }
                 ^^^^^^^^^^^^^^^^^ `Journey.clock=` sets the process-wide clock, [...]
          end
        end
      RUBY
    end
  end

  describe "a restored assignment" do
    it "is clean under an around hook that captured the process clock and restores it in an ensure" do
      expect_no_offenses(<<~RUBY)
        RSpec.describe Poll do
          around do |example|
            seeded = Journeys::Journey.process_clock
            example.run
          ensure
            Journeys::Journey.clock = seeded
          end

          describe "nested" do
            before { Journeys::Journey.clock = c }

            it do
              Journeys::Journey.clocked(b) { Journeys::Journey.clock = c }
            end
          end
        end
      RUBY
    end

    it "is clean under an around hook that restores after the example runs" do
      expect_no_offenses(<<~RUBY)
        RSpec.describe Poll do
          around do |example|
            seeded = Journey.process_clock
            Journey.clock = c
            example.run
            Journey.clock = seeded
          end
        end
      RUBY
    end

    it "is clean inside a body whose ensure restores what it captured" do
      expect_no_offenses(<<~RUBY)
        it "stamps" do
          seeded = Journey.process_clock
          Journey.clock = c
          expect(stamp).to eq(t)
        ensure
          Journey.clock = seeded
        end
      RUBY
    end

    it "is clean inside a begin whose ensure restores what it captured" do
      expect_no_offenses(<<~RUBY)
        def with_seed(c)
          seeded = Journey.process_clock
          begin
            Journey.clock = c
            yield
          ensure
            Journey.clock = seeded
          end
        end
      RUBY
    end
  end

  it "is clean for reading the clock, for another Journey's clock, and for a clock on any other receiver" do
    expect_no_offenses(<<~RUBY)
      it do
        Journey.clock.call
        Journey.clocked(c) { traverse }
        Other::Journey.clock = c
        self.clock = c
        bench.clock = c
      end
    RUBY
  end

  it "has no autocorrection, since the restore it wants needs a capture placed by hand" do
    expect(described_class.support_autocorrect?).to be(false)
  end
end
