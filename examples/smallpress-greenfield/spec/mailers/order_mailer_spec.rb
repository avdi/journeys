RSpec.describe OrderMailer do
  let(:order) { create_order(tracking_number: "1ZTRACK", payment_charge_id: "ch_123") }

  it "confirms the order" do
    mail = OrderMailer.confirmation(order)

    expect(mail.to).to eq([ "robin@example.com" ])
    expect(mail.subject).to include(order.reference)
    expect(mail.body.encoded).to include("2 x Moss Atlas", "$16.00")
  end

  it "sends the tracking number when the order ships" do
    mail = OrderMailer.shipped(order)

    expect(mail.body.encoded).to include("1ZTRACK")
  end

  it "mentions the refund when a paid order is cancelled" do
    mail = OrderMailer.cancelled(order)

    expect(mail.body.encoded).to include("refunded $16.00")
  end
end
