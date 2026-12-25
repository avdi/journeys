RSpec.describe PaymentGateway do
  describe ".charge" do
    it "records a charge and returns its id" do
      charge_id = PaymentGateway.charge(amount_cents: 1600, card_token: "tok_visa")

      charge = PaymentGateway::Charge.succeeded.find_by!(reference: charge_id)
      expect(charge.amount_cents).to eq(1600)
    end

    it "answers a repeated idempotency key with the first charge" do
      first, second = Array.new(2) { PaymentGateway.charge(amount_cents: 1600, card_token: "tok_visa", idempotency_key: "SP-000001") }

      expect(second).to eq(first)
      expect(PaymentGateway.find_charge("SP-000001")).to eq(first)
      expect(PaymentGateway.find_charge("SP-000002")).to be_nil
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end

    it "declines tok_declined" do
      expect { PaymentGateway.charge(amount_cents: 1600, card_token: "tok_declined") }
        .to raise_error(PaymentGateway::CardDeclined)
      expect(PaymentGateway::Charge.succeeded).to be_empty
    end

    it "times out the first calls for a flaky token, then succeeds" do
      PaymentGateway::FLAKY_TIMEOUTS.times do
        expect { PaymentGateway.charge(amount_cents: 1600, card_token: "tok_flaky") }
          .to raise_error(PaymentGateway::Timeout)
      end

      expect(PaymentGateway.charge(amount_cents: 1600, card_token: "tok_flaky")).to start_with("ch_")
      expect(PaymentGateway::Charge.succeeded.count).to eq(1)
    end
  end

  describe ".refund" do
    it "marks the charge refunded" do
      charge_id = PaymentGateway.charge(amount_cents: 1600, card_token: "tok_visa")

      PaymentGateway.refund(charge_id)

      expect(PaymentGateway::Charge.find_by!(reference: charge_id).refunded_at).to be_present
    end

    it "does not know charges it never made" do
      expect { PaymentGateway.refund("ch_missing") }.to raise_error(ActiveRecord::RecordNotFound)
    end
  end
end
