RSpec.describe "Runs stored by earlier code", type: :model do
  let(:order) { create_order_of(create_zine, create_zine(title: "Night Bus")) }
  let(:row) { Fulfillment::Record.find_by!(order_id: order.id) }

  before { travel_to Time.utc(2026, 3, 1, 9, 0) }

  def wake(run) = Journeys::JourneyJob.perform_now("Fulfillment", run.id)

  context "with a fulfillment stored at the printer, before the parcel was checked" do
    let!(:run) { fulfillment_at_the_printer(order, submitted_at: Time.current) }

    it "is weighed on its way to shipping" do
      travel PrintVendor.turnaround + 1.minute

      wake(run)

      expect(row.log).to eq(%w[embark print ship send_shipping_notice arrive])
      expect(ShippingCarrier::Label.sole.weight_grams).to eq(96)
    end

    it "holds its print runs to the deadline they were given, and writes them as they are now held" do
      travel 10.minutes

      wake(run)

      expect(JSON.parse(row.print_runs)).to all(include("version" => 2, "members" => include("due_at" => "2026-03-01T11:00:00.000000000Z")))
      expect(JSON.parse(row.print_runs).flat_map { |print_run| print_run["members"].keys }).not_to include("requested_at")
    end

    it "fails for a print run that is overdue by the time the row held" do
      Rails.configuration.x.print_vendor.turnaround = 5.hours
      travel 2.hours + 1.second

      wake(run)

      expect(Fulfillment.find(run.id).error).to eq(:print_overdue)
    ensure
      Rails.configuration.x.print_vendor.turnaround = 20.minutes
    end
  end

  context "with a fulfillment stored on ship, before the parcel was checked" do
    let!(:run) { fulfillment_printed(order) }

    it "is weighed, and then ships" do
      wake(run)

      expect(row.log).to eq(%w[embark print ship send_shipping_notice arrive])
      expect(ShippingCarrier::Label.sole.weight_grams).to eq(96)
    end

    it "does not ship a parcel that is light" do
      PackingScale.simulate_missing_copy

      wake(run)

      expect(Fulfillment.find(run.id).error).to eq(:parcel_short)
      expect(ShippingCarrier::Label.count).to eq(0)
    end
  end

  context "with a fulfillment stored on check_quality, a stage its shipment has taken" do
    let!(:run) { fulfillment_printed(order).tap { row.update_columns(stage: "check_quality") } }

    it "enters ship by the earlier name, is weighed, and ships" do
      wake(run)

      expect(row.reload.log).to eq(%w[embark print check_quality ship send_shipping_notice arrive])
      expect(ShippingCarrier::Label.sole.weight_grams).to eq(96)
    end
  end
end
