class OrdersController < ApplicationController
  FAILURES = {
    card_declined: "The card was declined",
    print_rejected: "Our print vendors rejected the job",
    print_overdue: "Printing took too long",
    parcel_short: "A copy was missing from the parcel"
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
    @run = run_for(@order)
    @cancellation = Cancellation.for_order(@order)
    @status_message = status_message(@order, @run, @cancellation)
    @live = [ @run, @cancellation ].compact.any? { |run| !run.over? }
  end

  def cancel
    order = Order.find(params[:id])

    if run_for(order)&.cancellable?
      Cancellation.start(order_id: order.id)
      redirect_to order, notice: "Your order is being cancelled."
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

  def run_for(order)
    Fulfillment.for_order(order) || Checkout.for_order(order)
  end

  def status_message(order, run, cancellation)
    if run.nil? then archived_message(order)
    elsif FAILURES.key?(run.error) then failure_message(run.error, refunded: cancellation&.succeeded?)
    elsif cancellation then cancellation_message(cancellation)
    elsif run.is_a?(Checkout) then checkout_message(run)
    else fulfillment_message(order, run)
    end
  end

  def archived_message(order)
    if order.cancelled_at then "This order was cancelled."
    elsif order.shipped_at then "Your order is on its way. Tracking number: #{order.tracking_number}"
    else "This order is closed."
    end
  end

  def checkout_message(checkout)
    checkout.past?(:charge) ? "Payment received. We are sending your zines to the printer." : "We are processing your payment."
  end

  def fulfillment_message(order, fulfillment)
    if fulfillment.succeeded? then "Your order is on its way. Tracking number: #{order.tracking_number}"
    elsif fulfillment.at?(:print) then "Your zines are being printed. #{order.titles_printed} of #{order.line_items.size} titles are done."
    else "Your zines are printed and waiting for a shipping label."
    end
  end

  def cancellation_message(cancellation)
    cancellation.succeeded? ? "This order was cancelled." : "Your order is being cancelled."
  end

  def failure_message(reason, refunded:)
    "Something went wrong with your order: #{FAILURES.fetch(reason)}.#{" We have refunded your card." if refunded}"
  end
end
