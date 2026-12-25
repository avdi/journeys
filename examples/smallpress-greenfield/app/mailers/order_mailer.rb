class OrderMailer < ApplicationMailer
  def confirmation(order)
    @order = order
    mail to: order.customer.email, subject: "We got your order #{order.reference}"
  end

  def shipped(order)
    @order = order
    mail to: order.customer.email, subject: "Your order #{order.reference} is on its way"
  end

  def cancelled(order)
    @order = order
    mail to: order.customer.email, subject: "Your order #{order.reference} was cancelled"
  end
end
