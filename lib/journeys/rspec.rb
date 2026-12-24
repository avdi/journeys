# frozen_string_literal: true

# The RSpec layer over `Journeys::Journey::TestBench`: `type: :journey` groups,
# their verbs and matchers, ambient-outfit scoping, and the suite-wide sweep.
#
#   require "journeys/rspec"
#
# shortcut: this layer leans on two ActiveSupport core extensions, so a suite
# without ActiveSupport cannot load it; replace them with plain Ruby when such
# a host appears.
require "active_support/core_ext/module/delegation"
require "active_support/core_ext/object/try"
require "journeys"
require "journeys/test_bench"

%w[
  journey_outfitting journey_rehydration journey_snapshot_round_trip journey_test_bench
  journey_store_faults journey_sweep journey_step_cap journey_log_matchers
  journey_example_refusals need_default_helpers
].each { require_relative "rspec/#{_1}" }

RSpec.configure do |config|
  config.include JourneyOutfitting
  config.include JourneyRehydration
  config.backtrace_exclusion_patterns << %r{/lib/journeys/}

  # Each example's own ambient-outfit scope, for what `JourneyOutfitting` writes.
  config.around {|example| JourneyOutfitting.scoped { example.run } }
end
