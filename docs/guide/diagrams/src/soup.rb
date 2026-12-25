#!/usr/bin/env ruby
# frozen_string_literal: true

# Draws the objects of the service-object Smallpress app as scattered bubbles:
# soup.svg shows every reference between them, soup-traced.svg numbers the
# calls that make up order fulfillment.
#
#   ruby docs/guide/diagrams/src/soup.rb

WIDTH = 960
HEIGHT = 640

Bubble = Data.define(:name, :kind, :x, :y, :note) do
  def rx = [name.length * 5.2 + 18, 58].max
  def ry = note ? 34 : 26

  def edge_toward(other)
    dx = other.x - x
    dy = other.y - y
    scale = 1 / Math.sqrt((dx / rx)**2 + (dy / ry)**2)
    [x + dx * scale, y + dy * scale]
  end
end

FILLS = {
  controller: "#e6e6e6", service: "#cfe3f7", job: "#fbe0b8",
  model: "#d3ecd0", mailer: "#e6d7f3", vendor: "#ffffff"
}.freeze

LEGEND = {
  controller: "controller", service: "service object", job: "job",
  model: "ActiveRecord model", mailer: "mailer", vendor: "outside service"
}.freeze

BUBBLES = [
  [:OrdersController, :controller, 120, 80],
  [:CancelOrder, :service, 310, 66],
  [:Zine, :model, 490, 56],
  [:PollPrintJobJob, :job, 720, 70],
  [:ShippingCarrier, :vendor, 860, 120],
  [:Customer, :model, 84, 226],
  [:ChargeCard, :service, 296, 200],
  [:Order, :model, 440, 296, "status"],
  [:SubmitPrintJob, :service, 596, 190],
  [:BuyShippingLabel, :service, 850, 284],
  [:PaymentGateway, :vendor, 112, 396],
  [:PlaceOrder, :service, 296, 372],
  [:CheckPrintJob, :service, 720, 404],
  [:ShipOrderJob, :job, 880, 480],
  [:LineItem, :model, 100, 548],
  [:SubmitPrintJobJob, :job, 310, 548],
  [:OrderMailer, :mailer, 480, 474],
  [:PrintVendor, :vendor, 600, 574]
].to_h { |name, kind, x, y, note| [name, Bubble.new(name.to_s, kind, x, y, note)] }.freeze

# The calls of order fulfillment, in the order they happen.
ROUTE = [
  %i[OrdersController PlaceOrder],
  %i[PlaceOrder ChargeCard],
  %i[ChargeCard PaymentGateway],
  %i[PlaceOrder SubmitPrintJobJob],
  %i[SubmitPrintJobJob SubmitPrintJob],
  %i[SubmitPrintJob PrintVendor],
  %i[SubmitPrintJob OrderMailer],
  %i[SubmitPrintJob PollPrintJobJob],
  %i[PollPrintJobJob CheckPrintJob],
  %i[CheckPrintJob PrintVendor],
  %i[CheckPrintJob ShipOrderJob],
  %i[ShipOrderJob BuyShippingLabel],
  %i[BuyShippingLabel ShippingCarrier],
  %i[BuyShippingLabel OrderMailer]
].freeze

OTHER_REFERENCES = [
  %i[OrdersController CancelOrder], %i[OrdersController Order], %i[OrdersController Zine],
  %i[PlaceOrder Customer], %i[PlaceOrder Order], %i[PlaceOrder Zine], %i[Order LineItem],
  %i[Order Customer], %i[LineItem Zine], %i[ChargeCard Order], %i[SubmitPrintJob Order],
  %i[CheckPrintJob Order], %i[CheckPrintJob PollPrintJobJob], %i[BuyShippingLabel Order],
  %i[CancelOrder Order], %i[CancelOrder PaymentGateway], %i[CancelOrder ShippingCarrier],
  %i[CancelOrder OrderMailer]
].freeze

def segment(from, to)
  a = BUBBLES.fetch(from)
  b = BUBBLES.fetch(to)
  [*a.edge_toward(b), *b.edge_toward(a)].map { it.round(1) }
end

def reference_line((from, to), colour)
  x1, y1, x2, y2 = segment(from, to)
  %(<line x1="#{x1}" y1="#{y1}" x2="#{x2}" y2="#{y2}" stroke="#{colour}" stroke-width="1.2"/>)
end

def route_arrow((from, to), number)
  x1, y1, x2, y2 = segment(from, to)
  badge_x = (x1 + (x2 - x1) * 0.42).round(1)
  badge_y = (y1 + (y2 - y1) * 0.42).round(1)
  <<~SVG
    <line x1="#{x1}" y1="#{y1}" x2="#{x2}" y2="#{y2}" stroke="#c0392b" stroke-width="2.6" marker-end="url(#arrow)"/>
    <circle cx="#{badge_x}" cy="#{badge_y}" r="11" fill="#c0392b"/>
    <text x="#{badge_x}" y="#{badge_y + 4}" text-anchor="middle" font-size="12" font-weight="bold" fill="#ffffff">#{number}</text>
  SVG
end

def bubble(b)
  dash = b.kind == :vendor ? %( stroke-dasharray="6 4") : ""
  label_y = b.note ? b.y - 2 : b.y + 5
  note = b.note && %(<text x="#{b.x}" y="#{b.y + 16}" text-anchor="middle" font-size="12" font-style="italic" fill="#444444">#{b.note}</text>)
  <<~SVG
    <ellipse cx="#{b.x}" cy="#{b.y}" rx="#{b.rx.round}" ry="#{b.ry}" fill="#{FILLS.fetch(b.kind)}" stroke="#555555" stroke-width="1.4"#{dash}/>
    <text x="#{b.x}" y="#{label_y}" text-anchor="middle" font-size="14" fill="#111111">#{b.name}</text>
    #{note}
  SVG
end

def legend
  LEGEND.each_with_index.map do |(kind, label), index|
    x = 24 + index * 156
    dash = kind == :vendor ? %( stroke-dasharray="4 3") : ""
    <<~SVG
      <rect x="#{x}" y="#{HEIGHT - 30}" width="18" height="14" rx="7" fill="#{FILLS.fetch(kind)}" stroke="#555555"#{dash}/>
      <text x="#{x + 24}" y="#{HEIGHT - 18}" font-size="12" fill="#333333">#{label}</text>
    SVG
  end.join
end

def svg(title:, description:, traced:)
  faint = traced ? "#d5d5d5" : "#9a9a9a"
  references = (traced ? OTHER_REFERENCES : OTHER_REFERENCES + ROUTE).map { reference_line(it, faint) }
  route = traced ? ROUTE.each_with_index.map { |call, index| route_arrow(call, index + 1) } : []
  <<~SVG
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 #{WIDTH} #{HEIGHT}" role="img" aria-labelledby="title desc" font-family="Helvetica, Arial, sans-serif">
    <title id="title">#{title}</title>
    <desc id="desc">#{description}</desc>
    <defs>
      <marker id="arrow" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="6" markerHeight="6" orient="auto-start-reverse">
        <path d="M 0 0 L 10 5 L 0 10 z" fill="#c0392b"/>
      </marker>
    </defs>
    <rect width="#{WIDTH}" height="#{HEIGHT}" fill="#fbfbf8"/>
    #{references.join("\n")}
    #{BUBBLES.values.map { bubble(it) }.join}
    #{route.join}
    #{legend}
    </svg>
  SVG
end

out = File.expand_path("..", __dir__)
File.write File.join(out, "soup.svg"), svg(
  traced: false,
  title: "The objects of the service-object Smallpress app",
  description: "Eighteen bubbles, one per class, joined by a line wherever one refers to another. " \
               "Nothing in the picture gives the order of the calls."
)
File.write File.join(out, "soup-traced.svg"), svg(
  traced: true,
  title: "Order fulfillment traced through the objects",
  description: "The same bubbles with fourteen numbered arrows: #{ROUTE.each_with_index.map { |(from, to), i| "#{i + 1} #{from} to #{to}" }.join(', ')}."
)
