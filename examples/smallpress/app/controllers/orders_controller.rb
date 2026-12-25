class OrdersController < ApplicationController
  PAYMENT_FAILURES = { card_declined: "The card was declined" }.freeze

  def new
    @order = Order.new(card_token: "tok_visa")
    load_form_options
  end

  def create
    @order = PlaceOrder.new(
      customer: Customer.find(order_params[:customer_id]),
      card_token: order_params[:card_token],
      quantities: order_params[:quantities].to_h
    ).call

    if @order.persisted?
      redirect_to @order
    else
      load_form_options
      render :new, status: :unprocessable_content
    end
  end

  def show
    @order = Order.find(params[:id])
    @status_message = status_message(@order, Fulfillment.for_order(@order))
  end

  def cancel
    order = Order.find(params[:id])

    if CancelOrder.new(order).call
      redirect_to order, notice: "Your order was cancelled."
    else
      redirect_to order, alert: "This order can no longer be cancelled."
    end
  end

  private

  def order_params
    params.require(:order).permit(:customer_id, :card_token, quantities: {})
  end

  def load_form_options
    @customers = Customer.order(:name)
    @zines = Zine.order(:title)
  end

  def status_message(order, fulfillment)
    return payment_message(fulfillment) if fulfillment && !fulfillment.past_charge?

    case order.status
    when "pending" then "We are processing your payment."
    when "paid" then "Payment received. We are sending your zines to the printer."
    when "printing" then "Your zines are being printed."
    when "printed" then "Your zines are printed and waiting for a shipping label."
    when "shipped" then "Your order is on its way. Tracking number: #{order.tracking_number}"
    when "failed" then "Something went wrong with your order: #{order.failure_reason}"
    when "cancelled" then "This order was cancelled."
    end
  end

  def payment_message(fulfillment)
    if fulfillment.failed?
      "Something went wrong with your order: #{PAYMENT_FAILURES.fetch(fulfillment.error)}"
    else
      "We are processing your payment."
    end
  end
end
