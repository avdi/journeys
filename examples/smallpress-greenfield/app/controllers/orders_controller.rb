class OrdersController < ApplicationController
  FAILURES = {
    card_declined: "The card was declined",
    print_rejected: "The print vendor rejected the job",
    print_overdue: "Printing took too long"
  }.freeze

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

  private

  def order_params
    params.require(:order).permit(:customer_id, :card_token, quantities: {})
  end

  def load_form_options
    @customers = Customer.order(:name)
    @zines = Zine.order(:title)
  end

  def status_message(order, fulfillment)
    if fulfillment.failed? then failure_message(fulfillment.error)
    elsif fulfillment.succeeded? then "Your order is on its way. Tracking number: #{order.tracking_number}"
    elsif fulfillment.past?(:await_print) then "Your zines are printed and waiting for a shipping label."
    elsif fulfillment.past?(:send_to_printer) then "Your zines are being printed."
    elsif fulfillment.past?(:charge) then "Payment received. We are sending your zines to the printer."
    else "We are processing your payment."
    end
  end

  def failure_message(reason)
    "Something went wrong with your order: #{FAILURES.fetch(reason)}."
  end
end
