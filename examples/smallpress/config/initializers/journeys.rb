require "journeys/active_record_haven"
require "journeys/active_job"

Journeys::Journey.havens.register "Checkout", Journeys::ActiveRecordHaven.new(record: "Checkout::Record")
Journeys::Journey.havens.register "Fulfillment", Journeys::ActiveRecordHaven.new(record: "Fulfillment::Record")
Journeys::Journey.havens.register "Cancellation", Journeys::ActiveRecordHaven.new(record: "Cancellation::Record")
Journeys::Journey.default_launch_strategy = Journeys::ActiveJobLaunchStrategy.new

Journeys::JourneyJob.retry_on StandardError, attempts: 5, wait: :polynomially_longer

Journeys::Journey.guide(:retry_on) { |make_child, options| Smallpress::RetryOnGuide.new(make_child, **options) }
