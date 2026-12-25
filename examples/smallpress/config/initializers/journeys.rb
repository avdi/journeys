require "journeys/active_record_haven"
require "journeys/active_job"

Journeys.havens.register "Checkout", Journeys::ActiveRecordHaven.new(record: "Checkout::Record")
Journeys.havens.register "Fulfillment", Journeys::ActiveRecordHaven.new(record: "Fulfillment::Record")
Journeys.havens.register "Cancellation", Journeys::ActiveRecordHaven.new(record: "Cancellation::Record")
Journeys.default_launch_strategy = Journeys::ActiveJobLaunchStrategy.new

Journeys::JourneyJob.retry_on StandardError, attempts: 5, wait: :polynomially_longer

Journeys.guide(:retry_on) { |make_child, options| Smallpress::RetryOnGuide.new(make_child, **options) }
