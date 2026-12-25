require "journeys/active_record_haven"
require "journeys/active_job"

Journeys.havens.register "Checkout", Journeys::ActiveRecordHaven.new(record: "Checkout::Record")
Journeys.havens.register "Fulfillment", Journeys::ActiveRecordHaven.new(record: "Fulfillment::Record")
Journeys.havens.register "Cancellation", Journeys::ActiveRecordHaven.new(record: "Cancellation::Record")
Journeys.havens.register "AccountClosure", Journeys::ActiveRecordHaven.new(record: "AccountClosure::Record")
Journeys.default_launch_strategy = Journeys::ActiveJobLaunchStrategy.new
Journeys.default_diagnostics = Rails.env.production? ? :guarded : :development

Journeys::JourneyJob.retry_on StandardError, attempts: 5, wait: :polynomially_longer
Journeys::JourneyJob.retry_on Journeys::StoreError, attempts: 5, wait: :polynomially_longer

Journeys.guide(:retry_on) { |make_child, options| Smallpress::RetryOnGuide.new(make_child, **options) }

Rails.application.config.after_initialize do
  Journeys::Diagnostics.report = ->(finding) { Rails.logger.warn(finding.to_s) }

  telemetry = LogTelemetry.new(Rails.logger)
  Journeys::Telemetry.adapter_source = -> { telemetry }

  outfit = Journeys.default_outfit
  heard_by = [ StatusFeed.new, Journeys::TelemetryListener.new(telemetry:) ]
  Journeys.default_outfit = outfit.with(listeners: outfit.listeners + heard_by)
end
