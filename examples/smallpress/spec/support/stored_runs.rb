# Rows as earlier code of the app wrote them, for examples that load one with the code of today.
module StoredRuns
  def store_fulfillment(order, **columns)
    Fulfillment::Record.create!(order_id: order.id, enacted: "{}", snapshot_schema_version: 1, **columns).then { |row| Fulfillment.find(row.id) }
  end

  def fulfillment_at_the_printer(order, submitted_at:)
    store_fulfillment(order, stage: "print", log: %w[embark], print_outages: "null",
      print_runs: order.line_items.map { |item| print_run_at_the_printer(item, submitted_at:) }.to_json,
      print_tally: tally_awaiting(order, order.line_items.size).to_json,
      wake_key: "after 30s", wake_at: submitted_at + 30, wake_description: "after 30s")
  end

  def fulfillment_printed(order)
    store_fulfillment(order, stage: "ship", log: %w[embark print], print_outages: "null",
      print_runs: order.line_items.map { |item| print_run_finished(item) }.to_json,
      print_tally: tally_awaiting(order, 0).merge(cursor: "finished", log: %w[embark hear arrive], wait: nil).to_json)
  end

  private

  def print_run_at_the_printer(item, submitted_at:)
    job_id = PrintVendor.submit(order_reference: item.order.reference, items: [ item.print_item ], idempotency_key: item.reference)
    { cursor: "await_print", log: %w[embark submit], error: nil, reason: false, failed: false,
      members: { line_item_id: item.id, vendor: "staple-and-fold", job_id:, requested_at: submitted_at.utc.iso8601(9) },
      version: 1, enacted: { submit_print_job: { item.id.to_s => [ submitted_at.utc.iso8601, "submitted" ] } },
      wait: { wake_key: "after 30s", wake_at: (submitted_at + 30).iso8601, description: "after 30s" } }
  end

  def print_run_finished(item)
    { cursor: "finished", log: %w[embark submit await_print report arrive], error: nil, reason: false, failed: false,
      members: { line_item_id: item.id, vendor: "staple-and-fold", job_id: "pj_#{item.id}", requested_at: "2026-03-01T09:00:00.000000000Z" },
      version: 1, enacted: {}, wait: nil }
  end

  def tally_awaiting(order, titles)
    { cursor: "hear", log: %w[embark], error: nil, reason: false, failed: false, members: { order_id: order.id, awaited: titles },
      version: 1, enacted: {}, wait: { wake_key: "mail matching PrintRun::Printed", wake_at: nil, description: "mail matching PrintRun::Printed" } }
  end
end

RSpec.configure { |config| config.include StoredRuns }
