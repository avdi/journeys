# frozen_string_literal: true

require "rubocop"
require "rubocop/rspec/support"
require_relative "../../../../lib/rubocop/cop/journey/raw_need_call"

RSpec.describe RuboCop::Cop::Journey::RawNeedCall, :config do
  let(:ruby_version) { 3.3 }

  def message(read)
    "`#{read}` is the default of `need def #{read}`; calling it skips the provisioner. " \
      "Ask `#{read.chomp('!')}`."
  end

  it "flags a receiverless call to a declared need def's bang" do
    expect_offense(<<~RUBY)
      class Run
        need def clock! = Time.current
        stage def stamp = @at = clock!
                                ^^^^^^ #{message('clock!')}
      end
    RUBY
  end

  it "flags a self call" do
    expect_offense(<<~RUBY)
      class Run
        need def clock! = Time.current
        def stamp = self.clock!
                    ^^^^^^^^^^^ #{message('clock!')}
      end
    RUBY
  end

  it "is quiet on the mediated reader" do
    expect_no_offenses(<<~RUBY)
      class Run
        need def clock! = Time.current
        stage def stamp = @at = clock
      end
    RUBY
  end

  it "is quiet on a bang that is not a declared need def, an enact's included" do
    expect_no_offenses(<<~RUBY)
      class Run
        need def clock! = Time.current
        enact def confirm!(items:) = items
        def go = confirm!(items: [])
      end
    RUBY
  end

  it "is quiet on a call on another receiver, as a unit spec makes" do
    expect_no_offenses(<<~RUBY)
      class Run
        need def clock! = Time.current
        def other(run) = run.clock!
      end
    RUBY
  end
end
