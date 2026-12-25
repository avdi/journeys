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

    it "places the order, charges the card, and shows the status page" do
      post orders_path, params: order_params

      order = Order.last
      expect(response).to redirect_to(order_path(order))
      follow_redirect!
      expect(response.body).to include("Payment received. We are sending your zines to the printer.")
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end

    it "says so when the card is declined" do
      post orders_path, params: order_params(card_token: "tok_declined")
      follow_redirect!

      expect(response.body).to include("The card was declined")
      expect(response.body).to include("Payment has not been taken for this order.")
    end

    it "charges a card whose first two attempts time out" do
      post orders_path, params: order_params(card_token: "tok_flaky")
      follow_redirect!

      expect(response.body).to include("Payment received.")
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end

    it "gives up on a gateway that times out three times" do
      stub_const("PaymentGateway::FLAKY_TIMEOUTS", 3)

      post orders_path, params: order_params(card_token: "tok_flaky")
      follow_redirect!

      expect(response.body).to include("The payment gateway did not respond")
      expect(PaymentGateway::Charge.succeeded.count).to eq(0)
    end

    it "asks again when no zines were chosen" do
      post orders_path, params: order_params(quantity: 0)

      expect(response).to have_http_status(:unprocessable_content)
      expect(Order.count).to eq(0)
    end
  end
end
