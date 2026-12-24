# frozen_string_literal: true

require "rubocop"
require "rubocop/rspec/support"
require_relative "../../../../lib/rubocop/cop/journey/travel_in_journey_example"

# The fixtures below are strings the cop reads, not examples that run.
RSpec.describe RuboCop::Cop::Journey::TravelInJourneyExample, :config do
  let(:ruby_version) { 3.3 }
  let(:cop_config) { { "MovingHelpers" => %w[written_at touched_at] } }

  def travel_message(helper)
    "`#{helper}` moves the process clock, which is not a journey example's to move. State the time " \
      "with `provide`, or move the example's clock with `elapse`; a claim about process time belongs " \
      "in a non-journey group (ADR-0040 §6)."
  end

  def clocked_message(call)
    "`#{call}` layers a clock over the one the bench binds, so `elapse` no longer moves the framework's " \
      "stamps. Move the example's clock with `elapse`, or prove `clocked` in a non-journey group."
  end

  describe "where a journey example travels" do
    {
      "an example" => 'it "wakes" do',
      "a before hook" => "before do",
      "an around hook" => "around do |example|",
      "a let" => "let(:t) do",
      "a subject" => "subject(:run) do",
      "a helper method" => "def helper",
      "a travelog body" => "travelog :default do",
      "a provide block" => "provide(:time_x) do",
      "a shared example group" => 'shared_examples "x" do',
      "a model group nested in it" => 'describe "rows", type: :model do'
    }.each do |location, opening|
      it "flags it in #{location}" do
        expect_offense(<<~RUBY)
          RSpec.describe Poll, type: :journey do
            #{opening}
              travel 60
              ^^^^^^^^^ #{travel_message('travel')}
            end
          end
        RUBY
      end
    end
  end

  describe "which calls it flags" do
    it "flags travel_to, in its block form" do
      expect_offense(<<~RUBY)
        describe Poll, type: :journey do
          it { travel_to(t) { traverse } }
               ^^^^^^^^^^^^ #{travel_message('travel_to')}
        end
      RUBY
    end

    it "flags freeze_time, in its block form" do
      expect_offense(<<~RUBY)
        describe Poll, type: :journey do
          it { freeze_time { traverse } }
               ^^^^^^^^^^^ #{travel_message('freeze_time')}
        end
      RUBY
    end

    it "flags travel by a duration" do
      expect_offense(<<~RUBY)
        describe Poll, type: :journey do
          it { travel 1.hour }
               ^^^^^^^^^^^^^ #{travel_message('travel')}
        end
      RUBY
    end

    it "flags a travel helper called on self" do
      expect_offense(<<~RUBY)
        describe Poll, type: :journey do
          it { self.travel_to(t) }
               ^^^^^^^^^^^^^^^^^ #{travel_message('travel_to')}
        end
      RUBY
    end

    it "flags each configured wrapper over the travel helpers" do
      expect_offense(<<~RUBY)
        describe Poll, type: :journey do
          it { written_at(t) { persisted_run } }
               ^^^^^^^^^^^^^ #{travel_message('written_at')}
          it { touched_at(run, t) }
               ^^^^^^^^^^^^^^^^^^ #{travel_message('touched_at')}
        end
      RUBY
    end

    it "flags Journey.clocked however it is qualified, with or without a block" do
      expect_offense(<<~RUBY)
        describe Poll, type: :journey do
          it { Journey.clocked(c) { traverse } }
               ^^^^^^^^^^^^^^^^^^ #{clocked_message('Journey.clocked')}
          it { Journeys::Journey.clocked(c, &run) }
               ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ #{clocked_message('Journeys::Journey.clocked')}
          it { ::Journeys::Journey.clocked(c) { traverse } }
               ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ #{clocked_message('::Journeys::Journey.clocked')}
        end
      RUBY
    end
  end

  describe "what makes a journey example" do
    it "flags under an outer journey group, however deep the plain blocks inside it" do
      expect_offense(<<~RUBY)
        RSpec.describe Poll, type: :journey do
          context "waiting" do
            it "wakes" do
              travel 60
              ^^^^^^^^^ #{travel_message('travel')}
            end
          end
        end
      RUBY
    end

    it "flags under a nested context that alone carries the type" do
      expect_offense(<<~RUBY)
        RSpec.describe Poll do
          context "waiting", type: :journey do
            it { travel 60 }
                 ^^^^^^^^^ #{travel_message('travel')}
          end
        end
      RUBY
    end

    it "flags in an example that alone carries the type" do
      expect_offense(<<~RUBY)
        RSpec.describe Poll do
          it "wakes", type: :journey do
            travel 60
            ^^^^^^^^^ #{travel_message('travel')}
          end
        end
      RUBY
    end

    it "flags whatever else the metadata says, in whatever order" do
      expect_offense(<<~RUBY)
        RSpec.describe Poll, :aggregate_failures, passthrough: :time_checked, type: :journey, flavour: :x do
          it(:integrated) { travel 60 }
                            ^^^^^^^^^ #{travel_message('travel')}
        end
      RUBY
    end

    it "is clean under a model group or a group with no type" do
      expect_no_offenses(<<~RUBY)
        RSpec.describe Poll, type: :model do
          it { travel_to(t) { traverse! } }
        end
        RSpec.describe Poll do
          it { freeze_time }
        end
      RUBY
    end

    it "is clean under a bare :journey symbol, which is not the type" do
      expect_no_offenses(<<~RUBY)
        RSpec.describe Poll, :journey do
          it { travel 60 }
        end
      RUBY
    end

    it "is clean under a call that is not an example group, whatever its metadata" do
      expect_no_offenses(<<~RUBY)
        RSpec.describe Poll do
          create(:run, type: :journey) do
            travel_to(t)
          end
          travel_to(t, type: :journey) { travel 60 }
        end
      RUBY
    end

    it "is clean in a group built by a helper, which the cop cannot see" do
      expect_no_offenses(<<~RUBY)
        RSpec.describe "the bench" do
          defining(Poll) { it { travel_to(t) } }
          RSpec.describe(Poll, **meta) { it { travel 60 } }
        end
      RUBY
    end

    it "cannot see travel in examples a journey group includes from outside it" do
      expect_no_offenses(<<~RUBY)
        RSpec.shared_examples "travelling" do
          it { travel 60 }
        end
        RSpec.describe Poll, type: :journey do
          include_examples "travelling"
        end
      RUBY
    end
  end

  describe "what it leaves alone in a journey group" do
    it "is clean for a travel helper on another receiver, and for the restoring helpers" do
      expect_no_offenses(<<~RUBY)
        RSpec.describe Poll, type: :journey do
          it do
            clock.travel_to(t)
            Foo.travel(60)
            travel_back
            unfreeze_time
            elapse 60
          end
        end
      RUBY
    end

    it "is clean for a clocked on another Journey, and for assigning the process clock" do
      expect_no_offenses(<<~RUBY)
        RSpec.describe Poll, type: :journey do
          it do
            Other::Journey.clocked(c) { traverse }
            clocked(c)
            Journey.clock = c
          end
        end
      RUBY
    end

    context "with no wrappers configured" do
      let(:cop_config) { {} }

      it "is clean for an application's wrapper" do
        expect_no_offenses(<<~RUBY)
          RSpec.describe Poll, type: :journey do
            it { written_at(t) { persisted_run } }
          end
        RUBY
      end
    end
  end

  it "is clean for Journey.clocked outside a journey group" do
    expect_no_offenses(<<~RUBY)
      RSpec.describe "Journey.clocked" do
        it { Journeys::Journey.clocked(c) { traverse! } }
      end
    RUBY
  end
end
