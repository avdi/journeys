class OrdersController < ApplicationController
  CHARGE_ATTEMPTS = 3
  FAILURES = { card_declined: "The card was declined" }.freeze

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
      fulfillment = drive(Fulfillment.new(order_id: @order.id))
      redirect_to @order, alert: trouble_with(fulfillment)
    else
      load_form_options
      render :new, status: :unprocessable_content
    end
  end

  def show
    @order = Order.find(params[:id])
    @status_message = status_message(@order)
  end

  private

  def order_params
    params.require(:order).permit(:customer_id, :card_token, quantities: {})
  end

  def load_form_options
    @customers = Customer.order(:name)
    @zines = Zine.order(:title)
  end

  def drive(run)
    CHARGE_ATTEMPTS.times { break unless run.traverse.snagged? }
    run
  end

  def trouble_with(fulfillment)
    if fulfillment.failed? then FAILURES.fetch(fulfillment.error)
    elsif fulfillment.snagged? then fulfillment.error.message
    end
  end

  def status_message(order)
    if order.paid_at then "Payment received. We are sending your zines to the printer."
    else "Payment has not been taken for this order."
    end
  end
end
