class PollPrintJobJob < ApplicationJob
  INTERVAL = 30.seconds

  def perform(order_id)
    CheckPrintJob.new(Order.find(order_id)).call
  end
end
