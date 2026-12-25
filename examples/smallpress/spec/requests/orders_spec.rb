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

    it "shows the order at the printer once the fulfillment has charged the card" do
      post orders_path, params: order_params
      work_off_due_jobs
      follow_redirect!

      expect(response.body).to include("Your zines are being printed.")
    end

    it "shows a failed order when the print vendor rejects the job" do
      zine.update!(page_count: 10)

      post orders_path, params: order_params
      work_off_due_jobs
      follow_redirect!

      expect(response.body).to include("Something went wrong with your order: The print vendor rejected the job")
    end

    it "shows a failed order when the card is declined" do
      post orders_path, params: order_params(card_token: "tok_declined")
      perform_enqueued_jobs
      follow_redirect!

      expect(response.body).to include("Something went wrong with your order: The card was declined")
      expect(response.body).not_to include("Cancel order")
    end

    it "keeps processing while the gateway times out, then charges once" do
      post orders_path, params: order_params(card_token: "tok_flaky")

      perform_enqueued_jobs
      get order_path(Order.last)
      expect(response.body).to include("We are processing your payment.")

      2.times { perform_enqueued_jobs }
      expect(Order.last.status).to eq("printing")
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end

    it "asks again when no zines were chosen" do
      post orders_path, params: order_params(quantity: 0)

      expect(response).to have_http_status(:unprocessable_content)
      expect(Order.count).to eq(0)
    end
  end

  describe "GET /orders/:id" do
    it "describes each status" do
      order = create_order(status: "printing")
      get order_path(order)
      expect(response.body).to include("Your zines are being printed.")

      order.update!(status: "shipped", tracking_number: "1ZTRACK")
      get order_path(order)
      expect(response.body).to include("Tracking number: 1ZTRACK")
    end

    it "offers to cancel only while the order can be cancelled" do
      get order_path(create_order(status: "paid"))
      expect(response.body).to include("Cancel order")

      get order_path(create_order(status: "shipped"))
      expect(response.body).not_to include("Cancel order")
    end
  end

  describe "POST /orders/:id/cancel" do
    it "cancels the order" do
      canceller = instance_double(CancelOrder, call: true)
      order = create_order(status: "paid")
      allow(CancelOrder).to receive(:new).with(order).and_return(canceller)

      post cancel_order_path(order)

      expect(canceller).to have_received(:call)
      expect(response).to redirect_to(order_path(order))
    end

    it "says so when it is too late to cancel" do
      order = create_order(status: "shipped")

      post cancel_order_path(order)
      follow_redirect!

      expect(response.body).to include("This order can no longer be cancelled.")
    end
  end
end
