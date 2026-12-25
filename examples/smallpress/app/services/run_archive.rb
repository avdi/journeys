# Deletes the rows of runs that ended before a time. What a run recorded on its order stays on the order.
module RunArchive
  RUNS = %w[Checkout Fulfillment Cancellation AccountClosure].freeze

  def self.sweep(ended_before:)
    RUNS.index_with { |runs| runs.constantize::Record.journey_ended.where(ended_at: ...ended_before).delete_all }
  end
end
