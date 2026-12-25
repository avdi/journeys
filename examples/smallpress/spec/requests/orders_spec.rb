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

    it "places the order and shows its status page" do
      expect { post orders_path, params: order_params }.to have_enqueued_job(SubmitPrintJobJob)

      order = Order.last
      expect(order.status).to eq("paid")
      expect(response).to redirect_to(order_path(order))
    end

    it "shows a failed order when the card is declined" do
      post orders_path, params: order_params(card_token: "tok_declined")
      follow_redirect!

      expect(response.body).to include("Something went wrong with your order: The card was declined")
    end

    it "charges a card whose first two attempts time out" do
      post orders_path, params: order_params(card_token: "tok_flaky")

      expect(Order.last.status).to eq("paid")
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
