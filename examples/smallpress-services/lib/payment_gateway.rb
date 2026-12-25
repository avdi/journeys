# Stands in for a card processor's API. A charge sent again with the idempotency key of
# one that succeeded answers with that charge and takes no more money.
class PaymentGateway
  class Error < StandardError; end
  class CardDeclined < Error; end
  class Timeout < Error; end

  DECLINED_TOKEN = "tok_declined"
  FLAKY_TOKEN_PREFIX = "tok_flaky"
  FLAKY_TIMEOUTS = 2

  def self.table_name_prefix
    "payment_gateway_"
  end

  class Charge < ApplicationRecord
    scope :succeeded, -> { where(outcome: "succeeded") }
    scope :timed_out, -> { where(outcome: "timed_out") }
  end

  class << self
    def charge(amount_cents:, card_token:, idempotency_key: nil)
      raise CardDeclined, "The card was declined" if card_token == DECLINED_TOKEN

      earlier = idempotency_key && find_charge(idempotency_key)
      return earlier if earlier

      attempt = Charge.new(reference: "ch_#{SecureRandom.hex(6)}", amount_cents: amount_cents, card_token: card_token)
      if timing_out?(card_token)
        attempt.update!(outcome: "timed_out")
        raise Timeout, "The payment gateway did not respond"
      end
      attempt.update!(outcome: "succeeded", idempotency_key: idempotency_key)
      attempt.reference
    end

    def find_charge(idempotency_key)
      Charge.succeeded.find_by(idempotency_key: idempotency_key)&.reference
    end

    def refund(charge_id)
      Charge.succeeded.find_by!(reference: charge_id).update!(refunded_at: Time.current)
    end

    private

    def timing_out?(card_token)
      card_token.start_with?(FLAKY_TOKEN_PREFIX) &&
        Charge.timed_out.where(card_token: card_token).count < FLAKY_TIMEOUTS
    end
  end
end
