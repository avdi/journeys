class StatusEvent < ApplicationRecord
  WORDS = {
    "stage_committed" => "done",
    "stage_snagged" => "held up",
    "journey_finished" => "finished",
    "journey_failed" => "failed",
    "journey_abandoned" => "stopped"
  }.freeze

  belongs_to :order

  def summary
    [ journey, stage, WORDS.fetch(event), reason && "(#{reason.humanize.downcase})" ].compact.join(" ")
  end
end
