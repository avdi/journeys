# frozen_string_literal: true

require "active_support"
require "active_support/core_ext"
require "active_support/testing/time_helpers"
require "journeys/rspec"
require_relative "support/recording_telemetry"

RSpec.configure do |config|
  config.expect_with(:rspec) { _1.include_chain_clauses_in_custom_matcher_descriptions = true }
  config.mock_with(:rspec) { _1.verify_partial_doubles = true }

  config.shared_context_metadata_behavior = :apply_to_host_groups
  config.filter_run_when_matching :focus
  config.disable_monkey_patching!
  config.warnings = true
  config.order = :random
  Kernel.srand config.seed

  config.include ActiveSupport::Testing::TimeHelpers
end

# One example's quarantined failures or diagnostic tally must not silence the next's.
RSpec.configure do |config|
  config.before do
    Journeys::Journey::QuarantinedListener.throttle =
      Journeys::Journey::RepeatThrottle.new(release_when: Journeys::Journey::QuarantinedListener::RELEASE_CADENCE)
    Journeys::Journey::Diagnostics.throttle = Journeys::Journey::RepeatThrottle.new
  end
end

Time.zone = "UTC"
JourneyTestBenchSupport.configure { nil }
