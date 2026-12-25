RSpec.describe "Orders" do
  let(:customer) { create_customer }
  let(:zine) { create_zine }

  describe "GET /orders/new" do
    it "lists the zines" do
      zine

      get new_order_path

      expect(response.body).to include("Moss Atlas")
    end
  end

  describe "POST /orders" do
    def order_params(card_token: "tok_visa", quantity: 2)
      { order: { customer_id: customer.id, card_token: card_token, quantities: { zine.id => quantity } } }
    end

    it "places the order, launches its fulfillment, and shows its status page" do
      expect { post orders_path, params: order_params }.to have_enqueued_job(Journeys::JourneyJob)

      order = Order.last
      expect(response).to redirect_to(order_path(order))
      follow_redirect!
      expect(response.body).to include("We are processing your payment.")
    end

    it "shows the order at the printer once the checkout has handed it over" do
      post orders_path, params: order_params
      work_off_due_jobs
      follow_redirect!

      expect(response.body).to include("Your zines are being printed.")
    end

    it "counts the titles printed while the others are at the printer" do
      misprint = create_zine(title: "Misprint", page_count: 10)

      post orders_path, params: { order: order_params[:order].merge(quantities: { zine.id => 1, misprint.id => 1 }) }
      work_off_due_jobs
      travel PrintVendor.turnaround + 1.second
      work_off_due_jobs
      follow_redirect!

      expect(response.body).to include("Your zines are being printed. 1 of 2 titles are done.")
    end

    it "shows the order at the printer while the second vendor prints it" do
      zine.update!(page_count: 10)

      post orders_path, params: order_params
      work_off_due_jobs
      follow_redirect!

      expect(response.body).to include("Your zines are being printed.")
    end

    it "shows a failed order when both print vendors reject the job" do
      zine.update!(page_count: 7)

      post orders_path, params: order_params
      work_off_due_jobs
      follow_redirect!

      expect(response.body).to include("Something went wrong with your order: Our print vendors rejected the job. We have refunded your card.")
    end

    it "shows a failed order when the card is declined" do
      post orders_path, params: order_params(card_token: "tok_declined")
      perform_enqueued_jobs
      follow_redirect!

      expect(response.body).to include("Something went wrong with your order: The card was declined.")
      expect(response.body).not_to include("refunded")
      expect(response.body).not_to include("Cancel order")
    end

    it "keeps processing while the gateway times out, then charges once" do
      post orders_path, params: order_params(card_token: "tok_flaky")

      perform_enqueued_jobs
      get order_path(Order.last)
      expect(response.body).to include("We are processing your payment.")

      2.times { perform_enqueued_jobs }
      expect(Checkout.for_order(Order.last)).to be_succeeded
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end

    it "asks again when the checkout cannot be stored" do
      refuse_lodging(Checkout, with: ActiveRecord::ConnectionFailed)

      post orders_path, params: order_params

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("We could not take your order. Please try again.")
      expect(Order.count).to eq(0)
    end

    it "asks again when no zines were chosen" do
      post orders_path, params: order_params(quantity: 0)

      expect(response).to have_http_status(:unprocessable_content)
      expect(Order.count).to eq(0)
    end
  end

  describe "GET /orders/:id" do
    it "describes where the fulfillment stands" do
      order = order_at_the_printer
      get order_path(order)
      expect(response.body).to include("Your zines are being printed.")

      travel PrintVendor.turnaround + 1.minute
      work_off_due_jobs
      get order_path(order)
      expect(response.body).to include("Tracking number: #{order.reload.tracking_number}")
    end

    it "lists what has happened to the order, and asks the browser to look again while it is in flight" do
      order = order_at_the_printer
      get order_path(order)

      expect(response.body).to match(/<li>\d\d:\d\d:\d\d Checkout charge done<\/li>/)
      expect(response.body).to include('<meta http-equiv="refresh" content="5">')

      get order_path(shipped_order)

      expect(response.body).to include("Fulfillment finished</li>")
      expect(response.body).not_to include("http-equiv")
    end

    it "offers to cancel only while the order can be cancelled" do
      get order_path(order_at_the_printer)
      expect(response.body).to include("Cancel order")

      get order_path(shipped_order)
      expect(response.body).not_to include("Cancel order")
    end
  end

  describe "GET /orders/:id, when the rows of its runs have been archived" do
    def archive_runs
      travel 91.days
      RunArchive.sweep(ended_before: 90.days.ago)
    end

    it "shows a shipped order from what the order holds" do
      order = shipped_order
      archive_runs

      get order_path(order)

      expect(response.body).to include("Your order is on its way. Tracking number: #{order.tracking_number}")
      expect(response.body).not_to include("Cancel order")
    end

    it "shows a cancelled order from what the order holds" do
      order = order_at_the_printer
      Cancellation.start(order_id: order.id)
      work_off_due_jobs
      archive_runs

      get order_path(order)

      expect(response.body).to include("This order was cancelled.")
    end

    it "says no more than that the order is closed, for one that neither shipped nor was cancelled" do
      order = create_order(card_token: "tok_declined")
      Checkout.new(order_id: order.id).launch
      perform_enqueued_jobs
      archive_runs

      get order_path(order)

      expect(response.body).to include("This order is closed.")
    end

    it "does not offer to cancel it" do
      order = shipped_order
      archive_runs

      post cancel_order_path(order)

      expect(response).to redirect_to(order_path(order))
      expect(Cancellation.for_order(order)).to be_nil
    end
  end

  describe "POST /orders/:id/cancel" do
    it "cancels the order" do
      order = order_at_the_printer

      post cancel_order_path(order)
      follow_redirect!
      expect(response.body).to include("Your order is being cancelled.")
      expect(response.body).not_to include("Cancel order")

      work_off_due_jobs
      get order_path(order)
      expect(response.body).to include("This order was cancelled.")
    end

    it "says so when it is too late to cancel" do
      order = shipped_order

      post cancel_order_path(order)
      follow_redirect!

      expect(response.body).to include("This order can no longer be cancelled.")
    end
  end
end
