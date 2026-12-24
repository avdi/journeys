# frozen_string_literal: true

require "rubocop"
require "rubocop/rspec/support"
require_relative "../../../../lib/rubocop/cop/journey/concierge_in_default"

RSpec.describe RuboCop::Cop::Journey::ConciergeInDefault, :config do
  let(:ruby_version) { 3.3 }

  def message(read)
    "`#{read}` is framework machinery in a default. A default holds what " \
      "non-journey code would write: Time.current."
  end

  it "flags journey_concierge in a need's default" do
    expect_offense(<<~RUBY)
      class Run
        include Journey
        need(:time_x) { journey_concierge.now }
                        ^^^^^^^^^^^^^^^^^ #{message('journey_concierge')}
      end
    RUBY
  end

  it "flags journey_concierge in a need def, which is the need's default" do
    expect_offense(<<~RUBY)
      class Run
        include Journey
        need def time_x! = journey_concierge.now
                           ^^^^^^^^^^^^^^^^^ #{message('journey_concierge')}
      end
    RUBY
  end

  it "flags journey_concierge in a need_fresh default" do
    expect_offense(<<~RUBY)
      class Run
        include Journey
        stage def s = need_fresh(:time_x) { journey_concierge.now }
                                            ^^^^^^^^^^^^^^^^^ #{message('journey_concierge')}
      end
    RUBY
  end

  it "flags journey_concierge in a companion's default" do
    expect_offense(<<~RUBY)
      class Run
        include Journey
        companion(:limiter) { RateLimiter.new(clock: -> { journey_concierge.now }) }
                                                          ^^^^^^^^^^^^^^^^^ #{message('journey_concierge')}
      end
    RUBY
  end

  it "flags Journey.clock and Journeys::Journey.clock in a need's default" do
    expect_offense(<<~RUBY)
      class Run
        include Journey
        need(:time_x) { Journey.clock.call }
                        ^^^^^^^^^^^^^ #{message('Journey.clock')}
        need(:time_y) { Journeys::Journey.clock.call }
                        ^^^^^^^^^^^^^^^^^^^^^^^ #{message('Journeys::Journey.clock')}
      end
    RUBY
  end

  it "flags Journey.now and Journeys::Journey.now in a need's default" do
    expect_offense(<<~RUBY)
      class Run
        include Journey
        need(:time_x) { Journey.now }
                        ^^^^^^^^^^^ #{message('Journey.now')}
        need(:time_y) { Journeys::Journey.now }
                        ^^^^^^^^^^^^^^^^^^^^^ #{message('Journeys::Journey.now')}
      end
    RUBY
  end

  it "flags the clock written from the top-level namespace" do
    expect_offense(<<~RUBY)
      class Run
        include Journey
        need(:time_x) { ::Journey.clock.call }
                        ^^^^^^^^^^^^^^^ #{message('::Journey.clock')}
        need(:time_y) { ::Journeys::Journey.clock.call }
                        ^^^^^^^^^^^^^^^^^^^^^^^^^ #{message('::Journeys::Journey.clock')}
      end
    RUBY
  end

  it "is clean for Time.current in a default" do
    expect_no_offenses(<<~RUBY)
      class Run
        include Journey
        need(:time_x) { Time.current }
      end
    RUBY
  end

  it "is clean for the concierge in a stage body" do
    expect_no_offenses(<<~RUBY)
      class Run
        include Journey
        stage def s = journey_concierge.now
      end
    RUBY
  end

  it "is clean for a concierge sent to a receiver" do
    expect_no_offenses(<<~RUBY)
      class Run
        include Journey
        need(:time_x) { outfit.journey_concierge.now }
      end
    RUBY
  end

  it "is clean for the concierge in the arguments given to a need" do
    expect_no_offenses(<<~RUBY)
      class Run
        include Journey
        stage def s = need(:time_x, journey_concierge.now) { 1 }
      end
    RUBY
  end
end
