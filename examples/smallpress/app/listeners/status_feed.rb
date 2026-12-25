class StatusFeed
  HEARD = %i[stage_committed stage_snagged journey_finished journey_failed journey_abandoned].freeze
  UNREMARKABLE_STAGES = %i[embark arrive].freeze

  def call(event, journey, stage: nil, error: nil, reason: error, **)
    return unless HEARD.include?(event) && journey.respond_to?(:order_id)
    return if UNREMARKABLE_STAGES.include?(stage)

    StatusEvent.create!(order_id: journey.order_id, journey: journey.class.name, event:, stage:, reason: published(reason))
  end

  private

  # An error that is not a declared reason may quote what the run was handed.
  def published(reason) = reason.is_a?(Symbol) ? reason : nil
end
