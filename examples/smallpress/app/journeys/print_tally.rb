class PrintTally
  include Smallpress::Journeying

  snapshot :order_id, :awaited

  def initialize(order_id:, titles:)
    @order_id = order_id
    @awaited = titles
  end

  private

  docket matching: PrintRun::Printed
  stage receive def hear!(printed)
    record_printing(order_id: @order_id, line_item_id: printed.line_item_id, vendor: printed.vendor)
    stage :hear if (@awaited -= 1).positive?
  end

  enact def record_printing!(order_id:, line_item_id:, vendor:) = orders.find(order_id).record_printing(line_item_id, vendor)
end
