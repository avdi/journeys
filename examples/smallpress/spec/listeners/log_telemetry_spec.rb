RSpec.describe LogTelemetry do
  let(:log) { StringIO.new }
  let(:telemetry) { described_class.new(ActiveSupport::Logger.new(log)) }

  it "writes an event as one line, at the event's level" do
    telemetry.emit("journey.finished", level: :info, journey: "Checkout", journey_id: 7)

    expect(log.string).to eq("journey.finished journey=Checkout journey_id=7\n")
  end

  it "names the class of an exception, and not its message" do
    telemetry.emit("journey.errored", level: :warn, exception: PaymentGateway::Timeout.new("card 4242"), stage: :charge)

    expect(log.string).to eq("journey.errored stage=charge PaymentGateway::Timeout\n")
  end

  context "behind the gem's telemetry listener" do
    let(:listener) { Journeys::Journey::TelemetryListener.new(telemetry:) }

    it "logs the stages of a checkout and of the fulfillment it relays to, each under its own row id" do
      order = create_order

      Checkout.new(order_id: order.id).traverse(wait: false, listeners: [ listener ])

      checkout = "journey=Checkout journey_id=#{Checkout.for_order(order).id}"
      expect(log.string).to include("journey.stage_completed source=Journeys::Journey::TelemetryListener #{checkout} root_#{checkout.gsub(" ", " root_")} stage=charge\n")
      expect(log.string).to include("journey.finished source=Journeys::Journey::TelemetryListener #{checkout}")
      expect(log.string).to match(/^journey\.waiting .*journey=Fulfillment .*stage=print waiting_for=redacted/)
    end

    it "redacts a snag's error" do
      order = create_order(card_token: "tok_flaky")

      Checkout.new(order_id: order.id).traverse(wait: false, listeners: [ Journeys::Journey::TelemetryListener.new(telemetry:, level_threshold: :warn) ])

      expect(log.string.lines.size).to eq(1)
      expect(log.string).to match(/^journey\.errored .*stage=charge PaymentGateway::Timeout$/)
    end
  end
end
