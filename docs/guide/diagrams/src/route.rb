#!/usr/bin/env ruby
# frozen_string_literal: true

# Draws a journey two ways. A route map looks down on the itinerary: stages are
# waypoints on a trail, a failure is a spur to a dead end, a wait is a camp, an
# excursion is a loop trail. A side view stands beside one run and shows where
# it is and what it carries.
#
#   ruby docs/guide/diagrams/src/route.rb

module Picture
  PAPER = "#fbfbf8"
  INK = "#222222"
  TRAIL = "#8a6d3b"
  PASSED = "#4f8a4b"
  TROUBLE = "#c0392b"
  CAMP = "#2f6f9f"
  FONT = %(font-family="Helvetica, Arial, sans-serif")

  def self.document(width:, height:, title:, description:, body:)
    <<~SVG
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 #{width} #{height}" role="img" aria-labelledby="title desc" #{FONT}>
      <title id="title">#{title}</title>
      <desc id="desc">#{description}</desc>
      <rect width="#{width}" height="#{height}" fill="#{PAPER}"/>
      #{body}
      </svg>
    SVG
  end

  def self.text(x, y, words, size: 13, anchor: "middle", fill: INK, weight: "normal", style: "normal")
    %(<text x="#{x}" y="#{y}" text-anchor="#{anchor}" font-size="#{size}" fill="#{fill}" font-weight="#{weight}" font-style="#{style}">#{words}</text>)
  end
end

# stages: [{ name:, exit: "failed: card_declined", camp: "wait 30 s", loop: { name:, stages: [] } }]
class RouteMap
  include Picture

  SPACING = 170
  MARGIN = 110
  MIDLINE = 170
  SWING = 34

  def initialize(title:, stages:, here: nil)
    @title = title
    @stages = stages
    @here = here
  end

  def to_svg
    Picture.document(width:, height:, title: @title, description:, body: [
      Picture.text(20, 28, @title, size: 15, anchor: "start", weight: "bold"),
      trail, *points.each_with_index.map { |point, index| waypoint(point, index) }
    ].join("\n"))
  end

  private

  def names = [:embark, *@stages.map { it[:name] }, :arrive]
  def width = MARGIN * 2 + SPACING * (names.length - 1)
  def height = @stages.any? { it[:loop] } ? 420 : (@stages.any? { it[:exit] } ? 380 : 260)

  def points
    names.each_index.map { |index| [MARGIN + index * SPACING, MIDLINE + (index.odd? ? -SWING : SWING)] }
  end

  def trail
    first, *rest = points
    curves = rest.each_with_index.map do |(x, y), index|
      from_x, from_y = points[index]
      "C #{from_x + SPACING / 2} #{from_y}, #{x - SPACING / 2} #{y}, #{x} #{y}"
    end
    %(<path d="M #{first.join(' ')} #{curves.join(' ')}" fill="none" stroke="#{TRAIL}" stroke-width="4" stroke-dasharray="10 7" stroke-linecap="round"/>)
  end

  def waypoint((x, y), index)
    name = names[index]
    return terminus(x, y, name) if index.zero? || index == names.length - 1

    stage = @stages[index - 1]
    [
      (halo(x, y) if name == @here),
      %(<circle cx="#{x}" cy="#{y}" r="11" fill="#ffffff" stroke="#{INK}" stroke-width="2.4"/>),
      Picture.text(x, y - 22, name, size: 15, weight: "bold"),
      (camp(x, y, stage[:camp]) if stage[:camp]),
      (spur(stage[:loop] ? x + 270 : x, y, stage[:exit], from: x) if stage[:exit]),
      (side_loop(x, y, stage[:loop]) if stage[:loop])
    ].compact.join("\n")
  end

  def terminus(x, y, name)
    flag = %(<path d="M #{x} #{y} L #{x} #{y - 34} L #{x + 22} #{y - 27} L #{x} #{y - 20}" fill="#{name == :arrive ? PASSED : '#ffffff'}" stroke="#{INK}" stroke-width="2"/>)
    [flag, %(<circle cx="#{x}" cy="#{y}" r="5" fill="#{INK}"/>), Picture.text(x, y + 24, name, style: "italic")].join("\n")
  end

  def halo(x, y)
    [%(<circle cx="#{x}" cy="#{y}" r="20" fill="none" stroke="#{TROUBLE}" stroke-width="2.5"/>),
     Picture.text(x + 26, y + 5, "the run is here", size: 12, anchor: "start", fill: TROUBLE)].join("\n")
  end

  def camp(x, y, words)
    [%(<path d="M #{x + 20} #{y + 30} l 13 -22 l 13 22 z" fill="#ffffff" stroke="#{CAMP}" stroke-width="2"/>),
     Picture.text(x + 52, y + 28, words, size: 12, anchor: "start", fill: CAMP)].join("\n")
  end

  def spur(x, y, words, from: x)
    end_y = y + 150
    [%(<path d="M #{from} #{y + 11} C #{from - 6} #{y + 60}, #{x - 46} #{y + 90}, #{x - 40} #{end_y}" fill="none" stroke="#{TROUBLE}" stroke-width="2.5" stroke-dasharray="4 5"/>),
     %(<path d="M #{x - 48} #{end_y} l 16 16 m 0 -16 l -16 16" stroke="#{TROUBLE}" stroke-width="3" fill="none"/>),
     Picture.text(x - 40, end_y + 34, words, size: 12, fill: TROUBLE)].join("\n")
  end

  def side_loop(x, y, loop)
    top = y + 60
    stops = loop[:stages]
    step = 110
    left = x - (stops.length - 1) * step / 2.0
    marks = stops.each_with_index.map do |stop, index|
      cx = left + index * step
      [%(<circle cx="#{cx}" cy="#{top + 70}" r="7" fill="#ffffff" stroke="#{INK}" stroke-width="2"/>),
       Picture.text(cx, top + 96, stop[:name], size: 12),
       (camp(cx - 46, top + 96, stop[:camp]) if stop[:camp])].compact.join("\n")
    end
    [%(<path d="M #{x} #{y + 11} C #{x - 30} #{top}, #{left - 60} #{top + 20}, #{left} #{top + 70} L #{left + (stops.length - 1) * step} #{top + 70} C #{left + (stops.length - 1) * step + 60} #{top + 20}, #{x + 30} #{top}, #{x} #{y + 11}" fill="none" stroke="#{TRAIL}" stroke-width="2.5" stroke-dasharray="3 5"/>),
     Picture.text(x, top + 46, "excursion: #{loop[:name]}", size: 12, style: "italic"),
     *marks].join("\n")
  end

  def description
    walk = names.join(", then ")
    extras = @stages.filter_map do |stage|
      [("#{stage[:name]} can end the run as #{stage[:exit]}" if stage[:exit]),
       ("#{stage[:name]} can #{stage[:camp]}" if stage[:camp]),
       ("#{stage[:name]} drives the child journey #{stage[:loop][:name]} through #{stage[:loop][:stages].map { it[:name] }.join(', ')}" if stage[:loop])].compact.join("; ").then { it unless it.empty? }
    end
    "A trail through #{walk}. #{extras.join('. ')}#{'.' unless extras.empty?}#{" The run is at #{@here}." if @here}"
  end
end

# The run seen from beside the trail, with its pack (snapshot members), its
# ledger (enactments already handed over) and its registers.
class SideView
  include Picture

  SPACING = 150
  MARGIN = 90
  GROUND = 250

  def initialize(title:, stages:, here:, pack: {}, ledger: [], registers: {}, mood: nil)
    @title = title
    @stages = stages
    @here = here
    @pack = pack
    @ledger = ledger
    @registers = registers
    @mood = mood
  end

  def to_svg
    Picture.document(width:, height: 470, title: @title, description:, body: [
      Picture.text(20, 28, @title, size: 15, anchor: "start", weight: "bold"),
      ground, *@stages.each_index.map { signpost(it) }, traveler,
      card(20, 330, "pack (snapshot members)", @pack.map { |name, value| "#{name} = #{value}" }, CAMP),
      card(width / 3 + 10, 330, "ledger (enactments done)", @ledger, PASSED),
      card(width * 2 / 3, 330, "registers", @registers.map { |name, value| "#{name}: #{value}" }, INK)
    ].join("\n"))
  end

  private

  def width = [MARGIN * 2 + SPACING * (@stages.length - 1), 760].max
  def x_of(index) = MARGIN + index * SPACING
  def y_of(index) = GROUND - [0, 14, 30, 18, 36, 22, 40][index % 7]
  def here_index = @stages.index(@here)

  def ground
    crest = @stages.each_index.map { "#{x_of(it)} #{y_of(it)}" }
    %(<path d="M 0 #{GROUND + 10} L #{crest.join(' L ')} L #{width} #{y_of(@stages.length - 1) - 6} L #{width} 300 L 0 300 z" fill="#e9e4d4" stroke="#{TRAIL}" stroke-width="2"/>)
  end

  def signpost(index)
    x = x_of(index)
    y = y_of(index)
    passed = index < here_index
    board = passed ? PASSED : "#ffffff"
    ink = passed ? "#ffffff" : INK
    name = @stages[index].to_s
    half = name.length * 4.2 + 10
    [%(<line x1="#{x}" y1="#{y}" x2="#{x}" y2="#{y - 96}" stroke="#{TRAIL}" stroke-width="4"/>),
     %(<rect x="#{x - half}" y="#{y - 118}" width="#{half * 2}" height="24" rx="3" fill="#{board}" stroke="#{INK}" stroke-width="1.6"/>),
     Picture.text(x, y - 101, name, fill: ink, weight: "bold")].join("\n")
  end

  # A stick figure with a pack, standing a little left of its signpost.
  def traveler
    x = x_of(here_index) - 44
    foot = y_of(here_index) + 4
    hip = foot - 26
    neck = hip - 26
    [%(<rect x="#{x - 17}" y="#{neck + 2}" width="13" height="22" rx="4" fill="#{CAMP}" stroke="#{INK}" stroke-width="1.5"/>),
     %(<circle cx="#{x}" cy="#{neck - 9}" r="8" fill="#ffffff" stroke="#{INK}" stroke-width="2"/>),
     %(<path d="M #{x} #{neck} L #{x} #{hip} M #{x} #{hip} l -8 26 M #{x} #{hip} l 9 26 M #{x} #{neck + 8} l 13 9 l 2 -30" fill="none" stroke="#{INK}" stroke-width="2.4" stroke-linecap="round"/>),
     (Picture.text(x - 26, neck + 6, @mood, size: 12, anchor: "end", fill: TROUBLE, style: "italic") if @mood)].compact.join("\n")
  end

  def card(x, y, heading, lines, colour)
    lines = ["(empty)"] if lines.empty?
    rows = lines.each_with_index.map { |line, index| Picture.text(x + 12, y + 44 + index * 18, line, size: 12, anchor: "start") }
    [%(<rect x="#{x}" y="#{y}" width="#{width / 3 - 30}" height="#{36 + lines.length * 18}" rx="6" fill="#ffffff" stroke="#{colour}" stroke-width="2"/>),
     Picture.text(x + 12, y + 22, heading, size: 12, anchor: "start", fill: colour, weight: "bold"), *rows].join("\n")
  end

  def description
    "A traveler stands at the #{@here} signpost#{", #{@mood}" if @mood}; signposts #{@stages.join(', ')} run left to right. " \
      "Pack: #{@pack.map { |name, value| "#{name} #{value}" }.join(', ')}. Ledger: #{@ledger.join(', ')}. " \
      "Registers: #{@registers.map { |name, value| "#{name} #{value}" }.join(', ')}."
  end
end

PICTURES = {
  "route-fulfillment" => RouteMap.new(
    title: "Fulfillment: the route",
    stages: [
      { name: :charge, exit: "failed: card_declined" },
      { name: :confirm },
      { name: :print, exit: "failed: print_rejected",
        loop: { name: "PrintRun", stages: [{ name: :submit }, { name: :await_print, camp: "wait 30 s" }] } },
      { name: :ship },
      { name: :notify }
    ]
  ),
  "side-view-waiting-on-print" => SideView.new(
    title: "A Fulfillment run waiting on the printer",
    stages: %i[embark charge confirm print ship notify arrive],
    here: :print,
    mood: "waiting, wake in 30 s",
    pack: { charge_id: 501, print_run: "PrintRun at await_print" },
    ledger: ["charge_card → 501", "send_confirmation"],
    registers: { stage: ":print", log: "embark, charge, confirm, print", error: "nil" }
  )
}.freeze

out = File.expand_path("..", __dir__)
PICTURES.each { |name, picture| File.write(File.join(out, "#{name}.svg"), picture.to_svg) }
