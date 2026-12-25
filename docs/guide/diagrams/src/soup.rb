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
  controller: "#e6e6e6", service: "#cfe3f7", job: "#fbe0b8", journey: "#f6d6d0",
  model: "#d3ecd0", mailer: "#e6d7f3", vendor: "#ffffff"
}.freeze

LEGEND = {
  controller: "controller", service: "service object", job: "job", journey: "journey",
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

def segment(from, to, bubbles = BUBBLES)
  a = bubbles.fetch(from)
  b = bubbles.fetch(to)
  [*a.edge_toward(b), *b.edge_toward(a)].map { it.round(1) }
end

def reference_line((from, to), colour, bubbles = BUBBLES)
  x1, y1, x2, y2 = segment(from, to, bubbles)
  %(<line x1="#{x1}" y1="#{y1}" x2="#{x2}" y2="#{y2}" stroke="#{colour}" stroke-width="1.2"/>)
end

def route_arrow((from, to), number, bubbles = BUBBLES)
  x1, y1, x2, y2 = segment(from, to, bubbles)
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

def legend(kinds = LEGEND.keys - [:journey])
  LEGEND.slice(*kinds).each_with_index.map do |(kind, label), index|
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

# The finished app: the same classes, less the eight that only passed the
# process along, plus the three journeys that now hold it.
GONE = %i[CancelOrder PollPrintJobJob ChargeCard SubmitPrintJob BuyShippingLabel CheckPrintJob ShipOrderJob SubmitPrintJobJob].freeze

AFTER = BUBBLES.except(*GONE).merge(
  Fulfillment: Bubble.new("Fulfillment", :journey, 520, 170, "charge · confirm · print · ship · send_shipping_notice"),
  PrintRun: Bubble.new("PrintRun", :journey, 690, 400, "submit · await_print"),
  Cancellation: Bubble.new("Cancellation", :journey, 330, 540, "end_fulfillment · refund · void · close"),
  Order: Bubble.new("Order", :model, 300, 280, nil),
  PlaceOrder: Bubble.new("PlaceOrder", :service, 250, 170, nil),
  OrderMailer: Bubble.new("OrderMailer", :mailer, 480, 420, nil),
  PrintVendor: Bubble.new("PrintVendor", :vendor, 850, 540, nil),
  ShippingCarrier: Bubble.new("ShippingCarrier", :vendor, 850, 250, nil),
  PaymentGateway: Bubble.new("PaymentGateway", :vendor, 112, 420, nil)
).freeze

AFTER_ROUTE = [%i[OrdersController PlaceOrder], %i[PlaceOrder Fulfillment], %i[Fulfillment PrintRun]].freeze

AFTER_REFERENCES = [
  %i[Fulfillment PaymentGateway], %i[Fulfillment ShippingCarrier], %i[Fulfillment OrderMailer], %i[Fulfillment Order],
  %i[PrintRun PrintVendor], %i[Cancellation PaymentGateway], %i[Cancellation ShippingCarrier], %i[Cancellation OrderMailer],
  %i[Cancellation Order], %i[Cancellation Fulfillment], %i[OrdersController Cancellation], %i[OrdersController Order],
  %i[OrdersController Zine], %i[PlaceOrder Order], %i[PlaceOrder Customer], %i[Order Customer], %i[Order LineItem], %i[LineItem Zine]
].freeze

def ghost(b)
  <<~SVG
    <ellipse cx="#{b.x}" cy="#{b.y}" rx="#{b.rx.round}" ry="#{b.ry}" fill="none" stroke="#bbbbbb" stroke-width="1.2" stroke-dasharray="2 4"/>
    <text x="#{b.x}" y="#{b.y + 5}" text-anchor="middle" font-size="13" fill="#aaaaaa" text-decoration="line-through">#{b.name}</text>
  SVG
end

def journey_bubble(b)
  half = [b.note.length * 3.2 + 16, b.rx].max.round
  <<~SVG
    <rect x="#{b.x - half}" y="#{b.y - 30}" width="#{half * 2}" height="60" rx="30" fill="#{FILLS.fetch(:journey)}" stroke="#c0392b" stroke-width="2.4"/>
    <text x="#{b.x}" y="#{b.y - 5}" text-anchor="middle" font-size="15" font-weight="bold" fill="#111111">#{b.name}</text>
    <text x="#{b.x}" y="#{b.y + 15}" text-anchor="middle" font-size="12" fill="#333333">#{b.note}</text>
  SVG
end

def after_svg
  ghosts = BUBBLES.slice(*GONE).values.map { ghost(it) }
  # Ghosts keep their old places, so the living bubbles are drawn over them.
  living = AFTER.values.map { it.kind == :journey ? journey_bubble(it) : bubble(it) }
  <<~SVG
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 #{WIDTH} #{HEIGHT}" role="img" aria-labelledby="title desc" font-family="Helvetica, Arial, sans-serif">
    <title id="title">The objects of Smallpress after the refactoring</title>
    <desc id="desc">Thirteen bubbles. Three are journeys and list their stages: Fulfillment (charge, confirm, print, ship, send_shipping_notice), PrintRun (submit, await_print) and Cancellation (end_fulfillment, refund, void, close). Three numbered arrows: 1 OrdersController to PlaceOrder, 2 PlaceOrder to Fulfillment, 3 Fulfillment to PrintRun. Eight classes of the service-object app appear as struck-out dotted outlines: #{GONE.join(', ')}.</desc>
    <defs>
      <marker id="arrow" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="6" markerHeight="6" orient="auto-start-reverse">
        <path d="M 0 0 L 10 5 L 0 10 z" fill="#c0392b"/>
      </marker>
    </defs>
    <rect width="#{WIDTH}" height="#{HEIGHT}" fill="#fbfbf8"/>
    #{ghosts.join}
    #{AFTER_REFERENCES.map { reference_line(it, "#b5b5b5", AFTER) }.join("\n")}
    #{living.join}
    #{AFTER_ROUTE.each_with_index.map { |call, index| route_arrow(call, index + 1, AFTER) }.join}
    #{legend(%i[controller service journey model mailer vendor])}
    </svg>
  SVG
end

out = File.expand_path("..", __dir__)
File.write File.join(out, "soup-after.svg"), after_svg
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
