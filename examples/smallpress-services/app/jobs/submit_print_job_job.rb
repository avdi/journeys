class SubmitPrintJobJob < ApplicationJob
  def perform(order_id)
    SubmitPrintJob.new(Order.find(order_id)).call
  end
end
