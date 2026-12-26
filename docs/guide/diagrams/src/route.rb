#!/usr/bin/env ruby
# frozen_string_literal: true

# Draws a journey two ways. A route map looks down on the itinerary: stages are
# waypoints on a trail, a failure is a spur to a dead end, a wait is a camp, an
# excursion is a loop trail, a diversion is a side track. A side view stands
# beside one run and shows where it is and what it carries. A party shows
# detached children leaving and rejoining. Timelines show when things happen.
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
  HATCH = %(<defs><pattern id="hatch" width="8" height="8" patternUnits="userSpaceOnUse" patternTransform="rotate(45)"><line x1="0" y1="0" x2="0" y2="8" stroke="#{CAMP}" stroke-width="3"/></pattern></defs>)
  ARROWHEAD = %(<defs><marker id="arrowhead" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M 0 0 L 10 5 L 0 10 z" fill="#{INK}"/></marker></defs>)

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

  # A stick figure with a pack, feet at (x, foot).
  def self.figure(x, foot, pack: CAMP)
    hip = foot - 26
    neck = hip - 26
    [%(<rect x="#{x - 17}" y="#{neck + 2}" width="13" height="22" rx="4" fill="#{pack}" stroke="#{INK}" stroke-width="1.5"/>),
     %(<circle cx="#{x}" cy="#{neck - 9}" r="8" fill="#ffffff" stroke="#{INK}" stroke-width="2"/>),
     %(<path d="M #{x} #{neck} L #{x} #{hip} M #{x} #{hip} l -8 26 M #{x} #{hip} l 9 26 M #{x} #{neck + 8} l 13 9 l 2 -30" fill="none" stroke="#{INK}" stroke-width="2.4" stroke-linecap="round"/>)]
  end

  def self.signpost(x, y, name, board: "#ffffff", ink: INK)
    half = name.length * 4.2 + 10
    [%(<line x1="#{x}" y1="#{y}" x2="#{x}" y2="#{y - 96}" stroke="#{TRAIL}" stroke-width="4"/>),
     %(<rect x="#{x - half}" y="#{y - 118}" width="#{half * 2}" height="24" rx="3" fill="#{board}" stroke="#{INK}" stroke-width="1.6"/>),
     text(x, y - 101, name, fill: ink, weight: "bold")].join("\n")
  end

  def self.dead_end(x, y) = %(<path d="M #{x - 8} #{y - 8} l 16 16 m 0 -16 l -16 16" stroke="#{TROUBLE}" stroke-width="3" fill="none"/>)

  # A provider's house standing on base, with its name over the roof or under the door.
  def self.building(x, base, name, label: :above)
    [%(<rect x="#{x - 24}" y="#{base - 28}" width="48" height="28" fill="#e9e4d4" stroke="#{INK}" stroke-width="1.8"/>),
     %(<path d="M #{x - 30} #{base - 28} L #{x} #{base - 46} L #{x + 30} #{base - 28} z" fill="#ffffff" stroke="#{INK}" stroke-width="1.8" stroke-linejoin="round"/>),
     %(<rect x="#{x - 6}" y="#{base - 16}" width="12" height="16" fill="#ffffff" stroke="#{INK}" stroke-width="1.5"/>),
     text(x, label == :above ? base - 54 : base + 18, name, size: 13, weight: "bold")].join("\n")
  end

  def self.arrowhead(id, colour)
    %(<defs><marker id="#{id}" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M 0 0 L 10 5 L 0 10 z" fill="#{colour}"/></marker></defs>)
  end

  MONO = %(font-family="DejaVu Sans Mono, Menlo, Consolas, monospace")
  MONO_ADVANCE = 0.602

  def self.mono(x, y, words, size: 13, fill: INK)
    %(<text x="#{x}" y="#{y}" #{MONO} font-size="#{size}" fill="#{fill}">#{words}</text>)
  end

  # A listener, centred on (x, y).
  def self.ear(x, y, colour: INK)
    [%(<path d="M #{x - 2} #{y + 11} C #{x - 10} #{y + 4}, #{x - 10} #{y - 11}, #{x} #{y - 11} C #{x + 9} #{y - 11}, #{x + 10} #{y - 1}, #{x + 5} #{y + 3} C #{x + 2} #{y + 6}, #{x + 4} #{y + 11}, #{x - 2} #{y + 11} z" fill="#ffffff" stroke="#{colour}" stroke-width="2" stroke-linejoin="round"/>),
     %(<path d="M #{x - 4} #{y - 1} C #{x - 5} #{y - 7}, #{x + 4} #{y - 8}, #{x + 4} #{y - 2} C #{x + 4} #{y + 1}, #{x} #{y + 1}, #{x} #{y + 4}" fill="none" stroke="#{colour}" stroke-width="1.6" stroke-linecap="round"/>)].join("\n")
  end
end

# stages: [{ name:, exit: "failed: card_declined", camp: "wait 30 s", loop: { name:, at:, stages: [] },
#            note: ["still calls", "ChargeCard"],
#            diversion: { name:, label: [], exit:, loop: {} } }]
# A diversion is a stop above the trail, reached from its stage and rejoining at the next one.
class RouteMap
  include Picture

  SPACING = 170
  MARGIN = 110
  MIDLINE = 170
  SWING = 34
  DIVERSION_ROOM = 240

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
  def diverted? = @stages.any? { it[:diversion] }
  def midline = MIDLINE + (diverted? ? DIVERSION_ROOM : 0)

  def height
    return midline + 200 if diverted?

    @stages.any? { it[:loop] || it[:exit] } ? 440 : (@stages.any? { it[:note] } ? 380 : 260)
  end

  def points
    names.each_index.map { |index| [MARGIN + index * SPACING, midline + (index.odd? ? -SWING : SWING)] }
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
      (camp(*(index.odd? ? [x - 70, y - 78] : [x + 4, y + 6]), stage[:camp]) if stage[:camp]),
      (spur(stage[:loop] ? x + 270 : x, y, stage[:exit], from: x) if stage[:exit]),
      (side_loop(x, y, stage[:loop]) if stage[:loop]),
      (note(x, y, stage[:note]) if stage[:note]),
      (diversion(x, y, stage[:diversion], points[index + 1]) if stage[:diversion])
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

  def note(x, y, lines)
    top = y + 60
    half = lines.map(&:length).max * 3.4 + 12
    rows = lines.each_with_index.map { |line, index| Picture.text(x, top + 20 + index * 16, line, size: 12, fill: "#555555") }
    [%(<line x1="#{x}" y1="#{y + 11}" x2="#{x}" y2="#{top}" stroke="#999999" stroke-width="1.5"/>),
     %(<rect x="#{x - half}" y="#{top}" width="#{half * 2}" height="#{12 + lines.length * 16}" rx="4" fill="#f0f0f0" stroke="#999999"/>),
     *rows].join("\n")
  end

  # The loop hangs below its stage, or stands above it when up: is true.
  def side_loop(x, y, loop, up: false)
    way = up ? -1 : 1
    top = y + 60 * way
    far = top + 70 * way
    stops = loop[:stages]
    step = loop[:at] ? 150 : 110
    left = x - (stops.length - 1) * step / 2.0
    marks = stops.each_with_index.map do |stop, index|
      cx = left + index * step
      [%(<circle cx="#{cx}" cy="#{far}" r="7" fill="#ffffff" stroke="#{INK}" stroke-width="2"/>),
       Picture.text(cx, up ? far - 16 : top + 96, stop[:name], size: 12),
       (camp(cx - 46, top + 96, stop[:camp]) if stop[:camp])].compact.join("\n")
    end
    [%(<path d="M #{x} #{y + 11 * way} C #{x - 30} #{top}, #{left - 60} #{top + 20 * way}, #{left} #{far} L #{left + (stops.length - 1) * step} #{far} C #{left + (stops.length - 1) * step + 60} #{top + 20 * way}, #{x + 30} #{top}, #{x} #{y + 11 * way}" fill="none" stroke="#{TRAIL}" stroke-width="2.5" stroke-dasharray="3 5"/>),
     *loop_name(x, top, loop, up:),
     *marks].join("\n")
  end

  def loop_name(x, top, loop, up:)
    return [Picture.text(x, top + 46, "excursion: #{loop[:name]}", size: 12, style: "italic")] unless loop[:at]

    first = up ? top - 42 : top + 36
    [Picture.text(x, first, "excursion: #{loop[:name]}", size: 12, style: "italic"),
     Picture.text(x, first + 16, "at #{loop[:at]}", size: 12, style: "italic")]
  end

  def diversion(x, y, diversion, (next_x, next_y))
    stop_x = (x + next_x) / 2
    stop_y = y - 156
    track = "M #{x + 9} #{y - 7} C #{x + 50} #{y - 40}, #{stop_x - 22} #{stop_y + 80}, #{stop_x - 5} #{stop_y + 10} " \
            "M #{stop_x + 5} #{stop_y + 10} C #{stop_x + 22} #{stop_y + 80}, #{next_x - 62} #{next_y - 48}, #{next_x - 24} #{next_y - 3}"
    labels = diversion[:label].each_with_index.map do |line, index|
      Picture.text(stop_x - 44, stop_y + 62 + index * 16, line, size: 12, anchor: "end", style: "italic")
    end
    [%(<path d="#{track}" fill="none" stroke="#{TRAIL}" stroke-width="3" stroke-dasharray="8 6" stroke-linecap="round"/>),
     *labels,
     (side_loop(stop_x, stop_y, diversion[:loop], up: true) if diversion[:loop]),
     (side_spur(stop_x, stop_y, diversion[:exit]) if diversion[:exit]),
     %(<circle cx="#{stop_x}" cy="#{stop_y}" r="11" fill="#ffffff" stroke="#{INK}" stroke-width="2.4"/>),
     Picture.text(stop_x + 20, stop_y + 5, diversion[:name], size: 15, anchor: "start", weight: "bold"),
     Picture.text(stop_x + 20, stop_y + 22, "a diversion", size: 12, anchor: "start", style: "italic")].compact.join("\n")
  end

  def side_spur(x, y, words)
    end_x = x - 150
    [%(<path d="M #{x - 11} #{y} C #{x - 60} #{y - 8}, #{end_x + 50} #{y + 8}, #{end_x + 8} #{y}" fill="none" stroke="#{TROUBLE}" stroke-width="2.5" stroke-dasharray="4 5"/>),
     Picture.dead_end(end_x, y),
     Picture.text(end_x - 16, y + 4, words, size: 12, anchor: "end", fill: TROUBLE)].join("\n")
  end

  def description
    walk = names.join(", then ")
    extras = @stages.filter_map do |stage|
      [("#{stage[:name]} can end the run as #{stage[:exit]}" if stage[:exit]),
       ("#{stage[:name]} can #{stage[:camp]}" if stage[:camp]),
       ("#{stage[:name]} drives the child journey #{stage[:loop][:name]} through #{stage[:loop][:stages].map { it[:name] }.join(', ')}" if stage[:loop]),
       (diversion_description(stage) if stage[:diversion])].compact.join("; ").then { it unless it.empty? }
    end
    "A trail through #{walk}. #{extras.join('. ')}#{'.' unless extras.empty?}#{" The run is at #{@here}." if @here}"
  end

  def diversion_description(stage)
    diversion = stage[:diversion]
    following = names[names.index(stage[:name]) + 1]
    loop = diversion[:loop]
    "on #{diversion[:label].join(' ')}, a side track leaves #{stage[:name]} for the diversion #{diversion[:name]} and rejoins the trail at #{following}" \
      "#{"; #{diversion[:name]} drives the child journey #{loop[:name]} at #{loop[:at]} through #{loop[:stages].map { it[:name] }.join(', ')}" if loop}" \
      "#{"; #{diversion[:name]} can end the run as #{diversion[:exit]}" if diversion[:exit]}"
  end
end

# The run seen from beside the trail, with its pack (snapshot members), its
# ledger (enactments already handed over) and its registers.
class SideView
  include Picture

  SPACING = 150
  MARGIN = 90
  GROUND = 250

  def initialize(title:, stages:, here:, pack: {}, ledger: [], registers: {}, mood: nil, says: [], warning: nil, cards: nil)
    @title = title
    @stages = stages
    @here = here
    @pack = pack
    @ledger = ledger
    @registers = registers
    @mood = mood
    @says = says
    @warning = warning
    @cards = cards || [["pack (snapshot members)", pack.map { |name, value| "#{name} = #{value}" }, CAMP],
                       ["ledger (enactments done)", ledger, PASSED],
                       ["registers", registers.map { |name, value| "#{name}: #{value}" }, INK]]
  end

  def to_svg
    Picture.document(width:, height: @cards.empty? ? 320 : 470, title: @title, description:, body: [
      Picture.text(20, 28, @title, size: 15, anchor: "start", weight: "bold"),
      ground, *@stages.each_index.map { signpost(it) }, traveler, speech, warning_sign,
      *@cards.each_with_index.map { |(heading, lines, colour), index| card(20 + index * (width - 20) / @cards.length, 330, heading, lines, colour) }
    ].compact.join("\n"))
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
    Picture.signpost(x, y, @stages[index].to_s, board: passed ? PASSED : "#ffffff", ink: passed ? "#ffffff" : INK)
  end

  # A stick figure with a pack, standing a little left of its signpost.
  def traveler
    x = x_of(here_index) - 44
    foot = y_of(here_index) + 4
    [*Picture.figure(x, foot),
     (Picture.text(x - 26, foot - 46, @mood, size: 12, anchor: "end", fill: TROUBLE, style: "italic") if @mood)].compact.join("\n")
  end

  def speech
    return if @says.empty?

    half = @says.map(&:length).max * 3.5 + 12
    x = x_of(here_index) - 60 - half
    top = 44
    rows = @says.each_with_index.map { |line, index| Picture.text(x, top + 19 + index * 17, line, size: 12) }
    bottom = top + 10 + @says.length * 17
    [%(<rect x="#{x - half}" y="#{top}" width="#{half * 2}" height="#{bottom - top}" rx="8" fill="#ffffff" stroke="#{INK}" stroke-width="1.4"/>),
     %(<path d="M #{x + half - 30} #{bottom} L #{x_of(here_index) - 50} #{y_of(here_index) - 76} L #{x + half - 16} #{bottom}" fill="#ffffff" stroke="#{INK}" stroke-width="1.4"/>),
     *rows].join("\n")
  end

  def warning_sign
    return unless @warning

    x = x_of(here_index) + 16
    y = y_of(here_index) - 70
    [%(<path d="M #{x} #{y} l 12 -21 l 12 21 z" fill="#ffffff" stroke="#{TROUBLE}" stroke-width="2"/>),
     Picture.text(x + 12, y - 5, "!", size: 12, fill: TROUBLE, weight: "bold"),
     Picture.text(x + 30, y - 4, @warning, size: 12, anchor: "start", fill: TROUBLE)].join("\n")
  end

  def card(x, y, heading, lines, colour)
    lines = ["(empty)"] if lines.empty?
    rows = lines.each_with_index.map { |line, index| Picture.text(x + 12, y + 44 + index * 18, line, size: 12, anchor: "start") }
    [%(<rect x="#{x}" y="#{y}" width="#{(width - 20) / @cards.length - 20}" height="#{36 + lines.length * 18}" rx="6" fill="#ffffff" stroke="#{colour}" stroke-width="2"/>),
     Picture.text(x + 12, y + 22, heading, size: 12, anchor: "start", fill: colour, weight: "bold"), *rows].join("\n")
  end

  def description
    "A traveler stands at the #{@here} signpost#{", #{@mood}" if @mood}#{", marked #{@warning}" if @warning}; " \
      "signposts #{@stages.join(', ')} run left to right. #{"The run answers: #{@says.join('; ')}. " unless @says.empty?}" +
      @cards.map { |heading, lines, _| "#{heading}: #{lines.empty? ? 'empty' : lines.join(', ')}." }.join(" ")
  end
end

# Time runs left to right. Each lane holds waits (hatched bars), moments of
# work (blocks) and marks (ticks with a label). A cut is a line across all lanes.
#
# lanes: [{ name:, waits: [[from, to, label]], work: [[at, label, level]], marks: [[at, label, level]],
#           ends_at: seconds }]
class Timeline
  include Picture

  LEFT = 150
  RIGHT = 40
  LANE = 150
  TOP = 70

  def initialize(title:, seconds:, tick:, lanes:, cuts: [], width: 1000)
    @title = title
    @seconds = seconds
    @tick = tick
    @lanes = lanes
    @cuts = cuts
    @width = width
  end

  def to_svg
    Picture.document(width: @width, height:, title: @title, description:, body: [
      HATCH,
      Picture.text(20, 28, @title, size: 15, anchor: "start", weight: "bold"),
      axis, *@lanes.each_with_index.map { |lane, index| lane(lane, TOP + index * LANE + 70) }, *@cuts.map { cut(*it) }
    ].join("\n"))
  end

  private

  def height = TOP + @lanes.length * LANE + 60
  def x_of(second) = LEFT + (second.to_f / @seconds) * (@width - LEFT - RIGHT)
  def clock(second) = format("%d:%02d", second / 60, second % 60)

  def axis
    y = height - 34
    ticks = (0..@seconds).step(@tick).map do |second|
      [%(<line x1="#{x_of(second)}" y1="#{TOP}" x2="#{x_of(second)}" y2="#{y}" stroke="#e2e2e2"/>),
       Picture.text(x_of(second), y + 18, clock(second), size: 12, fill: "#555555")].join("\n")
    end
    [*ticks, %(<line x1="#{LEFT}" y1="#{y}" x2="#{@width - RIGHT}" y2="#{y}" stroke="#888888"/>)].join("\n")
  end

  def lane(lane, y)
    ends = lane[:ends_at] || @seconds
    [Picture.text(20, y + 5, lane[:name], anchor: "start", weight: "bold"),
     %(<line x1="#{LEFT}" y1="#{y}" x2="#{x_of(ends)}" y2="#{y}" stroke="#bbbbbb" stroke-width="2"/>),
     (%(<line x1="#{x_of(ends)}" y1="#{y - 12}" x2="#{x_of(ends)}" y2="#{y + 12}" stroke="#{INK}" stroke-width="4"/>) if lane[:ends_at]),
     *lane.fetch(:waits, []).map { |from, to, label| wait(from, to, label, y) },
     *lane.fetch(:work, []).map { |at, label, level| moment(at, label, level || 1, y, INK, block: true) },
     *lane.fetch(:marks, []).map { |at, label, level| moment(at, label, level || 1, y, TROUBLE, block: false) }].compact.join("\n")
  end

  def wait(from, to, label, y)
    [%(<rect x="#{x_of(from)}" y="#{y - 9}" width="#{x_of(to) - x_of(from)}" height="18" fill="url(#hatch)" stroke="#{CAMP}" stroke-width="1.2" fill-opacity="0.55"/>),
     Picture.text((x_of(from) + x_of(to)) / 2, y + 28, label, size: 11, fill: CAMP)].join("\n")
  end

  # A label sits above the lane; higher levels clear their neighbours.
  def moment(at, label, level, y, colour, block:)
    x = x_of(at)
    top = y - 14 - level * 17
    shape = block ? %(<rect x="#{x - 4}" y="#{y - 13}" width="8" height="26" fill="#{colour}"/>) : %(<path d="M #{x} #{y - 9} l 6 9 l -6 9 l -6 -9 z" fill="#{colour}"/>)
    [%(<line x1="#{x}" y1="#{y - 13}" x2="#{x}" y2="#{top + 4}" stroke="#{colour}" stroke-width="1"/>), shape,
     Picture.text(x + 4, top, label, size: 11, anchor: "start", fill: colour)].join("\n")
  end

  def cut(at, label)
    [%(<line x1="#{x_of(at)}" y1="#{TOP - 8}" x2="#{x_of(at)}" y2="#{height - 34}" stroke="#{TROUBLE}" stroke-width="2.5"/>),
     Picture.text(x_of(at) + 6, TOP - 12, label, size: 12, anchor: "start", fill: TROUBLE, weight: "bold")].join("\n")
  end

  def description
    lanes = @lanes.map do |lane|
      events = [*lane.fetch(:work, []).map { |at, label, _| [at, label] }, *lane.fetch(:marks, []).map { |at, label, _| [at, label] },
                *lane.fetch(:waits, []).map { |from, to, label| [from, "#{label} until #{clock(to)}"] }].sort_by(&:first)
      "#{lane[:name]}: #{events.map { |at, label| "#{clock(at)} #{label}" }.join('; ')}"
    end
    "A timeline of #{@seconds} seconds. #{lanes.join('. ')}.#{@cuts.map { |at, label| " At #{clock(at)}, #{label}." }.join}"
  end
end

# Several route maps drawn one under another, as one network.
class Network
  def initialize(title:, routes:)
    @title = title
    @routes = routes
  end

  def to_svg
    offset = 0
    width = 0
    groups = @routes.map do |route|
      inner = route.to_svg
      route_width, route_height = inner.match(/viewBox="0 0 (\d+) (\d+)"/).captures.map(&:to_i)
      width = [width, route_width].max
      group = %(<g transform="translate(0 #{offset})">#{inner.sub(/\A<svg[^>]*>/, '').sub(%r{</svg>\s*\z}, '').gsub(/<title.*?<\/title>|<desc.*?<\/desc>/m, '').gsub(/ id="[^"]*"/, '')}</g>)
      offset += route_height - 30
      group
    end
    Picture.document(width:, height: offset + 30, title: @title,
                     description: @routes.map { it.to_svg[%r{<desc id="desc">(.*?)</desc>}m, 1] }.join(" "), body: groups.join("\n"))
  end
end

# A journey's party splits at one signpost, each detached child walks its own
# path past a vendor, and the party is whole again at a second signpost.
#
# paths: [{ title:, vendor:, refused: "failed: print_rejected" }]
class Party
  include Picture

  WIDTH = 1180
  ROAD = 345
  ROW = 128
  FORK = 290
  JOIN = 900
  CHILD_PACK = TRAIL

  def initialize(title:, parent:, child:, splits_at:, joins_at:, onward:, stops:, paths:)
    @title = title
    @parent = parent
    @child = child
    @splits_at = splits_at
    @joins_at = joins_at
    @onward = onward
    @stops = stops
    @paths = paths
  end

  def to_svg
    Picture.document(width: WIDTH, height:, title: @title, description:, body: [
      Picture.text(20, 28, @title, size: 15, anchor: "start", weight: "bold"),
      road(0, FORK), road(JOIN, WIDTH - 20),
      *@paths.each_with_index.map { |path, index| side_path(path, row_y(index)) },
      party(88), Picture.signpost(FORK - 20, ROAD, @splits_at), *Picture.figure(FORK - 64, ROAD),
      Picture.text(FORK - 64, ROAD + 24, "#{@parent} waits here", size: 13, style: "italic"),
      Picture.signpost(JOIN + 20, ROAD, @joins_at), party(JOIN + 110),
      %(<circle cx="#{WIDTH - 70}" cy="#{ROAD}" r="11" fill="#ffffff" stroke="#{INK}" stroke-width="2.4"/>),
      Picture.text(WIDTH - 70, ROAD - 22, @onward, size: 15, weight: "bold")
    ].join("\n"))
  end

  private

  def height = row_y(@paths.length - 1) + 60
  def row_y(index) = ROAD + ((index - (@paths.length - 1) / 2.0) * ROW).round
  def walkers = @paths.reject { it[:refused] }

  def road(from, to)
    %(<path d="M #{from} #{ROAD} L #{to} #{ROAD}" fill="none" stroke="#{TRAIL}" stroke-width="4" stroke-dasharray="10 7" stroke-linecap="round"/>)
  end

  # The parent leads, and one child follows for each path that comes home.
  def party(centre)
    spread = 30
    left = centre - walkers.length * spread / 2
    [*walkers.each_index.flat_map { Picture.figure(left + it * spread, ROAD, pack: CHILD_PACK) },
     *Picture.figure(left + walkers.length * spread, ROAD),
     Picture.text(centre, ROAD - 84, @parent, size: 14, weight: "bold")].join("\n")
  end

  def side_path(path, y)
    out = "M #{FORK} #{ROAD} C #{FORK + 70} #{ROAD}, #{FORK + 40} #{y}, #{FORK + 100} #{y}"
    home = "L #{JOIN - 100} #{y} C #{JOIN - 40} #{y}, #{JOIN - 70} #{ROAD}, #{JOIN} #{ROAD}"
    vendor_x = FORK + 370
    line = path[:refused] ? "#{out} L #{vendor_x} #{y}" : "#{out} #{home}"
    stop_xs = [FORK + 260, FORK + 480]
    stops = @stops.zip(stop_xs).first(path[:refused] ? 1 : 2).map do |name, x|
      [%(<circle cx="#{x}" cy="#{y}" r="7" fill="#ffffff" stroke="#{INK}" stroke-width="2"/>), Picture.text(x, y + 24, name, size: 13)].join("\n")
    end
    [%(<path d="#{line}" fill="none" stroke="#{TRAIL}" stroke-width="2.5" stroke-dasharray="3 5"/>),
     *Picture.figure(FORK + 128, y, pack: CHILD_PACK),
     Picture.text(FORK + 150, y - 42, @child, size: 13, anchor: "start", weight: "bold"),
     Picture.text(FORK + 150, y - 25, path[:title], size: 13, anchor: "start", style: "italic"),
     *stops, building(vendor_x, y - 16, path[:vendor]),
     *([Picture.dead_end(vendor_x, y), Picture.text(vendor_x, y + 28, path[:refused], size: 13, fill: TROUBLE)] if path[:refused])].join("\n")
  end

  def building(x, base, name) = Picture.building(x, base, name)

  def description
    paths = @paths.map do |path|
      "#{@child} for #{path[:title]} goes to #{path[:vendor]} and #{path[:refused] ? "is turned back, #{path[:refused]}" : "comes back to #{@joins_at}"}"
    end
    "A party labelled #{@parent} walks one road to a signpost marked #{@splits_at}. There #{@parent} waits while " \
      "#{@paths.length} side paths leave, each with the stops #{@stops.join(' and ')}. #{paths.join('. ')}. " \
      "The paths meet at a signpost marked #{@joins_at}, and the party walks on to #{@onward}."
  end
end

# Panels stacked over one axis of seconds. In each panel a row is one wait: a
# mark where it starts, a hatched bar, a mark where it ends. Under the rows a
# solid bar shows what the waits add up to.
#
# panels: [{ title:, rows: [[name, from, to]], whole: [name, from, to] }]
class Panels
  include Picture

  LEFT = 250
  RIGHT = 40
  ROW = 32
  TOP = 52

  def initialize(title:, seconds:, tick:, panels:, starts:, waits:, ends:, width: 1000)
    @title = title
    @seconds = seconds
    @tick = tick
    @panels = panels
    @starts = starts
    @waits = waits
    @ends = ends
    @width = width
  end

  def to_svg
    Picture.document(width: @width, height:, title: @title, description:, body: [
      HATCH, Picture.text(20, 28, @title, size: 15, anchor: "start", weight: "bold"),
      axis, *@panels.each_with_index.map { |panel, index| panel(panel, panel_top(index)) }
    ].join("\n"))
  end

  private

  def panel_height(panel) = 44 + (panel[:rows].length + 1) * ROW + 26
  def panel_top(index) = TOP + @panels.first(index).sum { panel_height(it) }
  def axis_y = panel_top(@panels.length)
  def height = axis_y + 40
  def x_of(second) = (LEFT + (second.to_f / @seconds) * (@width - LEFT - RIGHT)).round(1)

  def axis
    ticks = (0..@seconds.floor).step(@tick).map do |second|
      [%(<line x1="#{x_of(second)}" y1="#{TOP + 30}" x2="#{x_of(second)}" y2="#{axis_y}" stroke="#e2e2e2"/>),
       Picture.text(x_of(second), axis_y + 20, "#{second} s", fill: "#555555")].join("\n")
    end
    [*ticks, %(<line x1="#{LEFT}" y1="#{axis_y}" x2="#{@width - RIGHT}" y2="#{axis_y}" stroke="#888888"/>)].join("\n")
  end

  def panel(panel, top)
    whole_name, whole_from, whole_to = panel[:whole]
    whole_y = top + 44 + panel[:rows].length * ROW + 22
    [Picture.text(20, top + 20, panel[:title], size: 14, anchor: "start", weight: "bold"),
     *panel[:rows].each_with_index.map { |(name, from, to), index| row(name, from, to, top + 44 + index * ROW + 12) },
     Picture.text(20, whole_y + 5, whole_name, anchor: "start", weight: "bold"),
     %(<rect x="#{x_of(whole_from)}" y="#{whole_y - 10}" width="#{(x_of(whole_to) - x_of(whole_from)).round(1)}" height="20" fill="#e9e4d4" stroke="#{TRAIL}" stroke-width="2"/>),
     Picture.text(x_of(whole_to) + 10, whole_y + 5, "#{whole_to - whole_from} s", anchor: "start", weight: "bold", fill: TRAIL)].join("\n")
  end

  def row(name, from, to, y)
    middle = ((x_of(from) + x_of(to)) / 2).round(1)
    [Picture.text(20, y + 4, name, anchor: "start"),
     %(<rect x="#{x_of(from)}" y="#{y - 8}" width="#{(x_of(to) - x_of(from)).round(1)}" height="16" fill="url(#hatch)" stroke="#{CAMP}" stroke-width="1.2" fill-opacity="0.55"/>),
     %(<rect x="#{middle - 24}" y="#{y - 8}" width="48" height="16" fill="#{PAPER}" stroke="#{CAMP}" stroke-width="1.2"/>),
     Picture.text(middle, y + 4, @waits, size: 12, fill: CAMP),
     mark(x_of(from), y), Picture.text(x_of(from) - 9, y + 4, @starts, size: 12, anchor: "end"),
     mark(x_of(to), y), Picture.text(x_of(to) + 9, y + 4, @ends, size: 12, anchor: "start")].join("\n")
  end

  def mark(x, y) = %(<rect x="#{x - 3}" y="#{y - 12}" width="6" height="24" fill="#{INK}"/>)

  def description
    panels = @panels.map do |panel|
      rows = panel[:rows].map { |name, from, to| "#{name} #{@starts} at #{from} s, #{@waits} until #{to} s, then #{@ends}" }
      whole_name, whole_from, whole_to = panel[:whole]
      "#{panel[:title]}. #{rows.join('; ')}. #{whole_name} lasts from #{whole_from} s to #{whole_to} s"
    end
    "Two panels over one axis of #{@seconds} seconds. #{panels.join('. ')}."
  end
end

# Rows of lanes over one unmarked axis of time. A lane holds a journey as a bar
# of segments; a waiting segment is hatched. An arrow passes the drive from one
# lane of a row to another, and a bracket under a row names a span.
#
# rows: [{ name:, lanes: [{ name:, segments: [[from, to, label, :waiting]], ends: "note" }],
#          arrows: [[at, from_lane, to_lane, label]], bracket: [from, to, label] }]
class Handover
  include Picture

  LEFT = 215
  RIGHT = 40
  LANE = 62
  BAR = 28
  TOP = 50

  def initialize(title:, rows:, width: 1000)
    @title = title
    @rows = rows
    @width = width
  end

  def to_svg
    Picture.document(width: @width, height:, title: @title, description:, body: [
      HATCH, ARROWHEAD, Picture.text(20, 28, @title, size: 15, anchor: "start", weight: "bold"),
      *@rows.each_with_index.map { |row, index| row(row, row_top(index)) }, axis
    ].join("\n"))
  end

  private

  def row_height(row) = 50 + row[:lanes].length * LANE + (row[:bracket] ? 30 : 0)
  def row_top(index) = TOP + @rows.first(index).sum { row_height(it) }
  def axis_y = row_top(@rows.length) + 10
  def height = axis_y + 40
  def x_of(at) = (LEFT + (at / 100.0) * (@width - LEFT - RIGHT)).round(1)
  def lane_y(top, index) = top + 58 + index * LANE

  def axis
    [%(<line x1="#{LEFT}" y1="#{axis_y}" x2="#{@width - RIGHT}" y2="#{axis_y}" stroke="#888888" stroke-width="1.5" marker-end="url(#arrowhead)"/>),
     Picture.text(@width - RIGHT, axis_y + 22, "time", anchor: "end", fill: "#555555", style: "italic")].join("\n")
  end

  def row(row, top)
    [Picture.text(20, top + 20, row[:name], size: 16, anchor: "start", weight: "bold"),
     (Picture.text(LEFT, top + 20, row[:says], anchor: "start", style: "italic", fill: "#555555") if row[:says]),
     *row[:lanes].each_with_index.map { |lane, index| lane(lane, lane_y(top, index)) },
     *row.fetch(:arrows, []).map { |at, from, to, label| arrow(x_of(at), lane_y(top, from), lane_y(top, to), label) },
     (bracket(*row[:bracket], lane_y(top, row[:lanes].length - 1) + BAR / 2 + 14) if row[:bracket])].compact.join("\n")
  end

  def lane(lane, y)
    finish = x_of(lane[:segments].last[1])
    [Picture.text(20, y + 5, lane[:name], anchor: "start", weight: "bold"),
     *lane[:segments].map { |from, to, label, kind| segment(x_of(from), x_of(to), label, kind, y) },
     %(<line x1="#{finish}" y1="#{y - BAR / 2 - 5}" x2="#{finish}" y2="#{y + BAR / 2 + 5}" stroke="#{INK}" stroke-width="5"/>),
     (Picture.text(finish + 12, y + 5, lane[:ends], anchor: "start", style: "italic", fill: "#555555") if lane[:ends])].compact.join("\n")
  end

  def segment(from, to, label, kind, y)
    waiting = kind == :waiting
    middle = ((from + to) / 2).round(1)
    half = label.length * 3.4 + 8
    [%(<rect x="#{from}" y="#{y - BAR / 2}" width="#{(to - from).round(1)}" height="#{BAR}" fill="#{waiting ? 'url(#hatch)' : '#ffffff'}" stroke="#{waiting ? CAMP : INK}" stroke-width="1.6"#{' fill-opacity="0.55"' if waiting}/>),
     (%(<rect x="#{middle - half}" y="#{y - 9}" width="#{(half * 2).round(1)}" height="18" fill="#{PAPER}" stroke="#{CAMP}" stroke-width="1.2"/>) if waiting),
     Picture.text(middle, y + 4, label, size: 12, fill: waiting ? CAMP : INK)].compact.join("\n")
  end

  def arrow(x, from_y, to_y, label)
    down = to_y > from_y
    reach = BAR / 2 + 2
    [%(<line x1="#{x}" y1="#{from_y + (down ? reach : -reach)}" x2="#{x}" y2="#{to_y + (down ? -reach : reach)}" stroke="#{INK}" stroke-width="2" marker-end="url(#arrowhead)"/>),
     Picture.text(x + 9, (from_y + to_y) / 2 + 4, label, anchor: "start", weight: "bold")].join("\n")
  end

  def bracket(from, to, label, y)
    left = x_of(from)
    right = x_of(to)
    [%(<path d="M #{left} #{y} l 0 10 L #{right} #{y + 10} l 0 -10" fill="none" stroke="#{TRAIL}" stroke-width="2.5"/>),
     Picture.text(((left + right) / 2).round(1), y + 28, label, size: 14, weight: "bold", fill: TRAIL)].join("\n")
  end

  def description
    @rows.map do |row|
      lanes = row[:lanes].map do |lane|
        "#{lane[:name]} runs #{lane[:segments].map { |_, _, label, kind| kind == :waiting ? "(#{label})" : label }.join(', then ')} and ends#{", #{lane[:ends]}" if lane[:ends]}"
      end
      arrows = row.fetch(:arrows, []).map { |_, from, to, label| "an arrow marked #{label} goes from #{row[:lanes][from][:name]} to #{row[:lanes][to][:name]}" }
      "#{row[:name]}: #{[*lanes, *arrows].join('; ')}#{". A bracket marks all of it as #{row[:bracket].last}" if row[:bracket]}."
    end.join(" ")
  end
end

# Three places a listener can stand, one inside another: the outfit, one drive,
# one journey. An ear on each border says what is heard from there. The run
# driven hands over to its successor, whose detached children stand outside the
# drive.
#
# scopes: [[name, hears]], outermost first
class Scopes
  include Picture

  WIDTH = 860
  HEIGHT = 510
  BOXES = [[20, 62, 820, 428, TRAIL], [50, 118, 680, 208, CAMP], [80, 176, 310, 130, PASSED]].freeze
  ROAD = 270
  DRIVEN = 235
  SUCCESSOR = 590
  CHILDREN = 450
  CHILD_PACK = TRAIL

  def initialize(title:, scopes:, driven:, successor:, handover:, children:, sent:)
    @title = title
    @scopes = scopes
    @driven = driven
    @successor = successor
    @handover = handover
    @children = children
    @sent = sent
  end

  def to_svg
    Picture.document(width: WIDTH, height: HEIGHT, title: @title, description:, body: [
      ARROWHEAD, Picture.text(20, 28, @title, size: 15, anchor: "start", weight: "bold"),
      *BOXES.zip(@scopes).map { |box, scope| scope(*box, *scope) },
      walker(DRIVEN, ROAD, @driven), walker(SUCCESSOR, ROAD, @successor), handover,
      *@children.each_with_index.map { |child, index| child(child, index) }
    ].join("\n"))
  end

  private

  def scope(x, y, width, height, colour, name, hears)
    name_width = name.length * 7.9
    [%(<rect x="#{x}" y="#{y}" width="#{width}" height="#{height}" rx="14" fill="none" stroke="#{colour}" stroke-width="2.5"/>),
     %(<rect x="#{x + 20}" y="#{y - 13}" width="#{(name_width + hears.length * 6.0 + 58).round}" height="26" fill="#{PAPER}"/>),
     Picture.text(x + 30, y + 5, name, size: 15, anchor: "start", weight: "bold", fill: colour),
     Picture.ear((x + 48 + name_width).round, y, colour:),
     Picture.text((x + 66 + name_width).round, y + 5, hears, anchor: "start", style: "italic")].join("\n")
  end

  def walker(x, foot, name, pack: CAMP)
    [*Picture.figure(x, foot, pack:), Picture.text(x, foot + 20, name, size: 14, weight: "bold")].join("\n")
  end

  def handover
    [%(<line x1="#{DRIVEN + 40}" y1="#{ROAD - 30}" x2="#{SUCCESSOR - 42}" y2="#{ROAD - 30}" stroke="#{INK}" stroke-width="2" marker-end="url(#arrowhead)"/>),
     Picture.text((BOXES[2][0] + BOXES[2][2] + SUCCESSOR - 42) / 2, ROAD - 38, @handover, weight: "bold")].join("\n")
  end

  def child(name, index)
    lean = index - (@children.length - 1) / 2.0
    x = (SUCCESSOR + lean * 120).round
    label_x = (SUCCESSOR + lean * 76 + (lean.negative? ? -16 : 16)).round
    [%(<line x1="#{SUCCESSOR}" y1="#{ROAD + 28}" x2="#{x}" y2="#{CHILDREN - 78}" stroke="#{TRAIL}" stroke-width="2.5" stroke-dasharray="3 5"/>),
     Picture.text(label_x, ROAD + 28 + (lean.zero? ? 64 : 50), @sent, anchor: lean.negative? ? "end" : "start", style: "italic"),
     walker(x, CHILDREN, name, pack: CHILD_PACK)].join("\n")
  end

  def description
    (outfit, outfit_hears), (drive, drive_hears), (journey, journey_hears) = @scopes
    "Three boxes, one inside another. The outermost, #{outfit}, holds #{[@driven, @successor, *@children].join(', ')}; a listener on it #{outfit_hears}. " \
      "Inside it, #{drive} holds #{@driven} and #{@successor}, joined by an arrow marked #{@handover}; a listener on it #{drive_hears}. " \
      "Inside that, #{journey} holds #{@driven} alone; a listener on it #{journey_hears}. " \
      "#{@children.join(', ')} hang below #{@successor} on lines marked #{@sent}, outside #{drive}."
  end
end

# One stage as a bar of what it does, in order, with the points a process can
# be killed at marked above it. Every mark leads back to the start of a second
# bar, the stage as the next process runs it.
#
# segments: [[[line, line], width]], crashes: [[offset, label, anchor]]
class CrashPoints
  include Picture

  WIDTH = 960
  HEIGHT = 312
  LEFT = 170
  BAR_TOP = 116
  BAR = 48
  WAY_BACK = 192
  AGAIN_TOP = 228

  def initialize(title:, first:, resumed:, segments:, crashes:, again:, caption:)
    @title = title
    @first = first
    @resumed = resumed
    @segments = segments
    @crashes = crashes
    @again = again
    @caption = caption
  end

  def to_svg
    Picture.document(width: WIDTH, height: HEIGHT, title: @title, description:, body: [
      Picture.arrowhead("back", TROUBLE), Picture.text(20, 28, @title, size: 15, anchor: "start", weight: "bold"),
      Picture.text(20, BAR_TOP + 29, @first, anchor: "start", weight: "bold"), *segments,
      Picture.text(20, AGAIN_TOP + 23, @resumed, anchor: "start", weight: "bold"), again,
      way_back, *@crashes.map { crash(*it) }
    ].join("\n"))
  end

  private

  def right = LEFT + @segments.sum(&:last)

  def segments
    left = LEFT
    @segments.map do |lines, width|
      middle = left + width / 2
      rows = lines.each_with_index.map { |line, index| Picture.text(middle, BAR_TOP + 21 + index * 17 + (lines.length == 1 ? 8 : 0), line) }
      [%(<rect x="#{left}" y="#{BAR_TOP}" width="#{width}" height="#{BAR}" fill="#ffffff" stroke="#{INK}" stroke-width="1.6"/>), *rows].join("\n").tap { left += width }
    end
  end

  def crash(offset, label, anchor)
    x = LEFT + offset
    [%(<line x1="#{x}" y1="#{BAR_TOP - 16}" x2="#{x}" y2="#{WAY_BACK}" stroke="#{TROUBLE}" stroke-width="2.5" stroke-dasharray="4 5"/>),
     Picture.dead_end(x, BAR_TOP - 26),
     Picture.text(anchor == "end" ? x + 8 : x - 8, BAR_TOP - 46, label, anchor:, fill: TROUBLE, weight: "bold")].join("\n")
  end

  def way_back
    furthest = LEFT + @crashes.map(&:first).max
    %(<path d="M #{furthest} #{WAY_BACK} L #{LEFT} #{WAY_BACK} L #{LEFT} #{AGAIN_TOP - 3}" fill="none" stroke="#{TROUBLE}" stroke-width="2.5" stroke-dasharray="4 5" marker-end="url(#back)"/>)
  end

  def again
    [%(<rect x="#{LEFT}" y="#{AGAIN_TOP}" width="#{right - LEFT}" height="36" fill="#ffffff" stroke="#{PASSED}" stroke-width="2.4"/>),
     Picture.text(LEFT + 14, AGAIN_TOP + 23, @again, anchor: "start"),
     Picture.text(LEFT, AGAIN_TOP + 64, @caption, size: 14, anchor: "start", weight: "bold", fill: PASSED)].join("\n")
  end

  def description
    "A bar for #{@first}, in four parts from left to right: #{@segments.map { |lines, _| lines.join(' ') }.join('; ')}. " \
      "Four red marks stand over it where a crash can be put: #{@crashes.map { it[1] }.join('; ')}. " \
      "A line leads from every mark back to the left edge of a second bar, #{@resumed}: #{@again}. #{@caption}."
  end
end

# A stored row as a card of its columns. The rows a class reads in its own
# terms carry a tinted band and a bracket naming the reading. A run held by
# value is a smaller card inside its column, with the same brackets.
#
# rows: [[text, reading]] or [[{ held: rows }, reading]]
# readings: { name => [colour, how it is read] }
class RecordCard
  include Picture

  LEFT = 20
  TOP = 46
  SIZE = 13
  LINE = 19
  CHAR = SIZE * MONO_ADVANCE
  INSET = 30
  BRACKET = 22
  HELD_LABEL = 70
  LABEL = 240

  def initialize(title:, rows:, readings:)
    @title = title
    @rows = rows
    @readings = readings
  end

  def to_svg
    Picture.document(width: LEFT + card_width(@rows) + BRACKET + LABEL, height: TOP + card_height(@rows) + 20, title: @title, description:, body: [
      Picture.text(20, 28, @title, size: 15, anchor: "start", weight: "bold"), card(LEFT, TOP, @rows, held: false)
    ].join("\n"))
  end

  private

  def card_width(rows)
    rows.map { |content, _| content.is_a?(Hash) ? INSET + card_width(content[:held]) + BRACKET + HELD_LABEL : content.length * CHAR }.max.ceil + 28
  end

  def row_height(content) = content.is_a?(Hash) ? card_height(content[:held]) + 10 : LINE
  def card_height(rows) = rows.sum { |content, _| row_height(content) } + 20

  def card(x, y, rows, held:)
    width = card_width(rows)
    tops = rows.each_with_object([y + 10]) { |(content, _), found| found << found.last + row_height(content) }
    read = rows.each_index.chunk_while { |one, next_one| rows[one][1] == rows[next_one][1] }.select { rows[it.first][1] }
    [%(<rect x="#{x}" y="#{y}" width="#{width}" height="#{card_height(rows)}" rx="6" fill="#ffffff" stroke="#{INK}" stroke-width="#{held ? 1.5 : 2}"/>),
     *read.map { band(x, width, tops[it.first], tops[it.last + 1], rows[it.first][1]) },
     *rows.each_with_index.map { |(content, _), index| content.is_a?(Hash) ? card(x + INSET, tops[index] + 5, content[:held], held: true) : row(x + 14, tops[index] + 14, content) },
     *read.map { bracket(x + width + 8, tops[it.first] + 3, tops[it.last + 1] - 3, rows[it.first][1], held:) }].join("\n")
  end

  def row(x, y, content)
    indent = content[/\A */].length
    Picture.mono((x + indent * CHAR).round(1), y, content.strip, size: SIZE)
  end

  def band(x, width, top, bottom, reading)
    %(<rect x="#{x + 2}" y="#{top}" width="#{width - 4}" height="#{bottom - top}" fill="#{@readings.fetch(reading).first}" fill-opacity="0.14"/>)
  end

  def bracket(x, top, bottom, reading, held:)
    colour, reads = @readings.fetch(reading)
    middle = (top + bottom) / 2
    words = if held
      [Picture.text(x + 14, middle + 5, reading, anchor: "start", weight: "bold", fill: colour)]
    else
      [Picture.text(x + 16, middle - 2, reading, size: 14, anchor: "start", weight: "bold", fill: colour),
       Picture.text(x + 16, middle + 15, reads, anchor: "start")]
    end
    [%(<path d="M #{x} #{top} h 7 V #{bottom} h -7" fill="none" stroke="#{colour}" stroke-width="2.5"/>), *words].join("\n")
  end

  def description
    held = @rows.map(&:first).grep(Hash).first
    "A row drawn as a card, one column a line: #{@rows.map(&:first).grep(String).map(&:strip).join('; ')}. " \
      "Three brackets stand down its right side. #{@readings.map { |name, (_, reads)| "#{name}: #{reads}, beside #{columns_read(@rows, name)}" }.join('. ')}. " \
      "#{"Inside the card a smaller card holds a run held by value, with the same three brackets: #{@readings.keys.map { "#{it} beside #{columns_read(held[:held], it)}" }.join('; ')}." if held}"
  end

  def columns_read(rows, reading)
    rows.select { |content, read| read == reading && content.is_a?(String) && content.match?(/\A"?\w+"?:/) }.map { |content, _| content[/\w+/] }.join(", ")
  end
end

# A map drawn by hand, in the marks of a route map: trails with stops and
# flags, loop trails for child journeys, buildings for providers, barriers and
# dead ends. The block places each mark.
class TrailMap
  include Picture

  MARKERS = [["ink", INK], ["trouble", TROUBLE], ["mail", CAMP]].map { |name, colour| Picture.arrowhead("arrow-#{name}", colour) }.join

  def initialize(title:, width:, height:, description:, &drawing)
    @title = title
    @width = width
    @height = height
    @description = description
    @drawing = drawing
  end

  def to_svg
    @marks = []
    instance_exec(&@drawing)
    Picture.document(width: @width, height: @height, title: @title, description: @description, body: [
      MARKERS, Picture.text(20, 28, @title, size: 15, anchor: "start", weight: "bold"), *@marks
    ].join("\n"))
  end

  private

  def draw(*marks) = @marks.concat(marks.flatten.compact)
  def words(x, y, text, **how) = draw(Picture.text(x, y, text, **how))
  def trail_name(x, y, name, anchor: "start") = words(x, y, name, size: 17, anchor:, weight: "bold", fill: TRAIL)

  # A durable journey's trail through the points, bending as it goes.
  def trail(*points)
    curves = points.each_cons(2).map do |(from_x, from_y), (x, y)|
      if (x - from_x).abs >= (y - from_y).abs
        "C #{(from_x + x) / 2} #{from_y}, #{(from_x + x) / 2} #{y}, #{x} #{y}"
      else
        "C #{from_x} #{(from_y + y) / 2}, #{x} #{(from_y + y) / 2}, #{x} #{y}"
      end
    end
    draw %(<path d="M #{points.first.join(' ')} #{curves.join(' ')}" fill="none" stroke="#{TRAIL}" stroke-width="4" stroke-dasharray="10 7" stroke-linecap="round"/>)
  end

  def stop(x, y, name, label: :above)
    draw %(<circle cx="#{x}" cy="#{y}" r="11" fill="#ffffff" stroke="#{INK}" stroke-width="2.4"/>), named(x, y, name, label, reach: 11, size: 14, weight: "bold")
  end

  def small_stop(x, y, name, label: :below)
    draw %(<circle cx="#{x}" cy="#{y}" r="7" fill="#ffffff" stroke="#{INK}" stroke-width="2"/>), named(x, y, name, label, reach: 7, size: 13)
  end

  def named(x, y, name, label, reach:, **how)
    return unless name

    case label
    when :above then Picture.text(x, y - reach - 10, name, **how)
    when :below then Picture.text(x, y + reach + 18, name, **how)
    when :right then Picture.text(x + reach + 8, y + 5, name, anchor: "start", **how)
    when :left then Picture.text(x - reach - 8, y + 5, name, anchor: "end", **how)
    end
  end

  def flag(x, y, name, arrived: false, label: :below)
    draw %(<path d="M #{x} #{y} L #{x} #{y - 34} L #{x + 22} #{y - 27} L #{x} #{y - 20}" fill="#{arrived ? PASSED : '#ffffff'}" stroke="#{INK}" stroke-width="2"/>),
         %(<circle cx="#{x}" cy="#{y}" r="5" fill="#{INK}"/>), named(x, y, name, label, reach: 6, size: 13, style: "italic")
  end

  # A child journey's loop: out from its parent's stop, along its own stops, and back.
  # out: and back: are the two control points of each leg, for a loop that leans.
  def loop_trail((x, y), stops, up: false, out: nil, back: nil)
    way = up ? -1 : 1
    top = y + 60 * way
    (first_x, first_y), (last_x, last_y) = stops.first, stops.last
    out ||= [[x - 30, top], [first_x - 60, top + 20 * way]]
    back ||= [[last_x + 60, top + 20 * way], [x + 30, top]]
    draw %(<path d="M #{x} #{y + 11 * way} C #{out.flatten.join(' ')} #{first_x} #{first_y} L #{stops.flatten.join(' ')} C #{back.flatten.join(' ')} #{x} #{y + 11 * way}" fill="none" stroke="#{TRAIL}" stroke-width="2.5" stroke-dasharray="3 5"/>)
  end

  def line(path, colour: INK, width: 2, dash: nil, arrow: nil)
    draw %(<path d="#{path}" fill="none" stroke="#{colour}" stroke-width="#{width}"#{%( stroke-dasharray="#{dash}") if dash}#{%( marker-end="url(#arrow-#{arrow})") if arrow}/>)
  end

  def spur(path) = line(path, colour: TROUBLE, width: 2.5, dash: "4 5")
  def dead_end(x, y) = draw(Picture.dead_end(x, y))
  def junction(x, y) = draw(%(<circle cx="#{x}" cy="#{y}" r="4.5" fill="#{TROUBLE}"/>))
  def building(x, base, name, label: :above) = draw(Picture.building(x, base, name, label:))

  def hut(x, base)
    draw %(<rect x="#{x - 18}" y="#{base - 22}" width="36" height="22" fill="#e9e4d4" stroke="#{INK}" stroke-width="1.8"/>),
         %(<path d="M #{x - 24} #{base - 22} L #{x} #{base - 40} L #{x + 24} #{base - 22} z" fill="#ffffff" stroke="#{INK}" stroke-width="1.8" stroke-linejoin="round"/>),
         %(<rect x="#{x - 5}" y="#{base - 13}" width="10" height="13" fill="#ffffff" stroke="#{INK}" stroke-width="1.5"/>)
  end

  # A closed-trail barrier standing across a trail that runs left to right.
  def barrier(x, y)
    draw %(<rect x="#{x - 6}" y="#{y - 18}" width="12" height="36" rx="2" fill="#ffffff" stroke="#{TROUBLE}" stroke-width="2"/>),
         *[-11, 0, 11].map { %(<rect x="#{x - 6}" y="#{y + it - 3}" width="12" height="6" fill="#{TROUBLE}"/>) }
  end

  def envelope(x, y)
    draw %(<rect x="#{x - 10}" y="#{y - 7}" width="20" height="14" fill="#ffffff" stroke="#{CAMP}" stroke-width="1.6"/>),
         %(<path d="M #{x - 10} #{y - 7} L #{x} #{y + 1} L #{x + 10} #{y - 7}" fill="none" stroke="#{CAMP}" stroke-width="1.6"/>)
  end

  # A post with a board that points right.
  def signboard(x, foot, text, height: 84)
    half = (text.length * 3.8 + 12).round
    top = foot - height
    draw %(<line x1="#{x}" y1="#{foot}" x2="#{x}" y2="#{top + 24}" stroke="#{TRAIL}" stroke-width="4"/>),
         %(<path d="M #{x - half} #{top} L #{x + half} #{top} L #{x + half + 13} #{top + 12} L #{x + half} #{top + 24} L #{x - half} #{top + 24} z" fill="#ffffff" stroke="#{INK}" stroke-width="1.6" stroke-linejoin="round"/>),
         Picture.text(x, top + 17, text, weight: "bold")
  end

  def frame(x, y, width, height)
    draw %(<rect x="#{x}" y="#{y}" width="#{width}" height="#{height}" rx="6" fill="#ffffff" stroke="#999999" stroke-width="1.2"/>)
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
  "route-refactor-01" => RouteMap.new(
    title: "Fulfillment after chapter 1",
    stages: [
      { name: :charge, note: ["calls ChargeCard,", "which calls PaymentGateway"] },
      { name: :send_to_printer, note: ["enqueues SubmitPrintJobJob;", "print, wait, ship and notify", "are still services and jobs"] }
    ]
  ),
  "side-view-refactor-01" => SideView.new(
    title: "A run after traverse(to: :send_to_printer)",
    stages: %i[embark charge send_to_printer arrive],
    here: :send_to_printer,
    says: ["past?(:charge)  true", "at?(:send_to_printer)  true", "finished?  false"],
    cards: []
  ),
  "side-view-refactor-04-snagged" => SideView.new(
    title: "A snagged run rests in its row between job attempts",
    stages: %i[embark charge send_to_printer arrive],
    here: :charge,
    mood: "snagged",
    warning: "PaymentGateway::Timeout",
    cards: [["fulfillments row", ["stage: charge", "error_message: PaymentGateway::Timeout", "enacted: {}"], Picture::INK],
            ["JourneyJob attempts", ["attempt 1: Timeout", "attempt 2: Timeout", "attempt 3: in 18 s"], Picture::TROUBLE]]
  ),
  "route-refactor-06" => RouteMap.new(
    title: "Fulfillment after chapter 6",
    stages: [
      { name: :charge, exit: "failed: card_declined" },
      { name: :send_to_printer, exit: "failed: print_rejected" },
      { name: :await_print, camp: "wait 30 s, then await_print again", exit: "failed: print_rejected, print_overdue" },
      { name: :ship },
      { name: :send_shipping_notice }
    ]
  ),
  "timeline-polling-the-printer" => Timeline.new(
    title: "Polling the printer: the run waits in its row, and a job wakes it",
    seconds: 105, tick: 15,
    lanes: [
      { name: "Fulfillment run", ends_at: 96,
        waits: [[0, 30, "waiting, wake_at 0:30"], [30, 60, "waiting, wake_at 1:00"], [60, 90, "waiting, wake_at 1:30"]],
        work: [[0, "send_to_printer; await_print: wait for 30 s", 1], [30, "print_status queued; stage :await_print", 1],
               [60, "print_status printing; stage :await_print", 1], [90, "print_status done; ship", 1]],
        marks: [[45, "driven early: still waiting on 1:00", 2]] },
      { name: "job queue",
        work: [[0, "JourneyJob", 1], [30, "JourneyJob, set for wake_at", 1], [60, "JourneyJob, set for wake_at", 1], [90, "JourneyJob, set for wake_at", 1]] }
    ]
  ),
  "timeline-cancelling-mid-print" => Timeline.new(
    title: "Cancelling an order while it prints",
    seconds: 120, tick: 15,
    cuts: [[70, "abandon!(:cancelled)"]],
    lanes: [
      { name: "Fulfillment", ends_at: 70,
        waits: [[4, 70, "waiting on print (PrintRun polls every 30 s)"]],
        work: [[0, "charge, confirm, print", 1]],
        marks: [[34, "wake", 1], [64, "wake", 1], [94, "wake: run over, nothing done", 1]] },
      { name: "Cancellation", ends_at: 100,
        marks: [[52, "customer clicks Cancel", 1]],
        work: [[70, "end_fulfillment", 4], [78, "refund: PaymentGateway", 3], [86, "void: no label to void", 2], [94, "close: email", 1]] }
    ]
  ),
  "network-finished" => Network.new(
    title: "The finished app: two durable journeys and a child",
    routes: [
      RouteMap.new(
        title: "Fulfillment",
        stages: [
          { name: :charge, exit: "failed: card_declined" },
          { name: :confirm },
          { name: :print, exit: "failed: print_rejected, print_overdue",
            loop: { name: "PrintRun", stages: [{ name: :submit }, { name: :await_print, camp: "wait 30 s" }] } },
          { name: :ship },
          { name: :send_shipping_notice }
        ]
      ),
      RouteMap.new(
        title: "Cancellation",
        stages: [
          { name: :end_fulfillment, note: ["abandon!(:cancelled)", "on the Fulfillment"] },
          { name: :refund, note: ["PaymentGateway"] },
          { name: :void, note: ["ShippingCarrier"] },
          { name: :close, note: ["OrderMailer"] }
        ]
      )
    ]
  ),
  "route-the-shop" => RouteMap.new(
    title: "What the shop does with one order",
    stages: [
      { name: :charge, note: ["PaymentGateway"] },
      { name: :print, note: ["PrintVendor"] },
      { name: :wait, camp: "20 minutes or more", note: ["PrintVendor"] },
      { name: :ship, note: ["ShippingCarrier"] },
      { name: :notify, note: ["OrderMailer"] }
    ]
  ),
  "route-scratch-01" => RouteMap.new(
    title: "Fulfillment after chapter 1",
    stages: [
      { name: :charge, note: ["PaymentGateway;", "record_payment on the order"] },
      { name: :confirm, note: ["OrderMailer;", "record_printing on the order"] }
    ]
  ),
  "side-view-scratch-01" => SideView.new(
    title: "A run after traverse(to: :confirm)",
    stages: %i[embark charge confirm arrive],
    here: :confirm,
    says: ["past?(:charge)  true", "at?(:confirm)  true", "finished?  false"],
    cards: []
  ),
  "side-view-scratch-05-snagged" => SideView.new(
    title: "A snagged run rests in its row between job attempts",
    stages: %i[embark charge confirm arrive],
    here: :charge,
    mood: "snagged",
    warning: "PaymentGateway::Timeout",
    cards: [["fulfillments row", ["stage: charge", "error_message: PaymentGateway::Timeout", "enacted: {}"], Picture::INK],
            ["JourneyJob attempts", ["attempt 1: Timeout", "attempt 2: Timeout", "attempt 3: in 18 s"], Picture::TROUBLE]]
  ),
  "route-scratch-07" => RouteMap.new(
    title: "Fulfillment after chapter 7",
    stages: [
      { name: :charge, exit: "failed: card_declined" },
      { name: :confirm },
      { name: :send_to_printer, exit: "failed: print_rejected" },
      { name: :await_print, camp: "wait 30 s, then await_print again", exit: "failed: print_rejected, print_overdue" },
      { name: :ship },
      { name: :send_shipping_notice }
    ]
  ),
  "side-view-waiting-on-print" => SideView.new(
    title: "A Fulfillment run waiting on the printer",
    stages: %i[embark charge confirm print ship send_shipping_notice arrive],
    here: :print,
    mood: "waiting, wake in 30 s",
    pack: { print_run: "PrintRun at await_print" },
    ledger: ["charge_card → :charged", "record_payment", "record_printing", "send_confirmation"],
    registers: { stage: ":print", log: "embark, charge, confirm, print", error: "nil" }
  ),
  "route-advanced-01-fallback" => RouteMap.new(
    title: "Fulfillment with a second vendor to fall back on",
    stages: [
      { name: :charge },
      { name: :confirm },
      { name: :print, exit: "call_off: start_cancellation, fail",
        loop: { name: "PrintRun", at: "staple-and-fold", stages: [{ name: :submit }, { name: :await_print }] },
        diversion: { name: :reprint, label: ["print_rejected,", "or a third outage"], exit: "call_off: start_cancellation, fail",
                     loop: { name: "PrintRun", at: "perfect-bound-press", stages: [{ name: :submit }, { name: :await_print }] } } },
      { name: :ship },
      { name: :send_shipping_notice }
    ]
  ),
  "party-advanced-03-detach-rejoin" => Party.new(
    title: "detach and rejoin: three print runs leave the party at print and come back to it",
    parent: "Fulfillment", child: "PrintRun", splits_at: "print", joins_at: "rejoin", onward: :ship,
    stops: %i[submit await_print],
    paths: [
      { title: "Moss Atlas", vendor: "staple-and-fold" },
      { title: "Misprint", vendor: "staple-and-fold", refused: "failed: print_rejected" },
      { title: "Misprint, sent elsewhere", vendor: "perfect-bound-press" },
      { title: "Night Bus", vendor: "staple-and-fold" }
    ]
  ),
  "timeline-advanced-04-abreast" => Panels.new(
    title: "Five print runs, each waiting 3 s on the vendor, under two outfits",
    seconds: 16.5, tick: 3, starts: "submit", waits: "waits", ends: "asks: done",
    panels: [
      { title: "the outfit the app boots with: finished after 15.8 s",
        rows: (1..5).map { ["PrintRun #{it}", (it - 1) * 3, it * 3] }, whole: ["Fulfillment, stage print", 0, 15] },
      { title: "the fiber outfit: finished after 3.8 s",
        rows: (1..5).map { ["PrintRun #{it}", 0, 3] }, whole: ["Fulfillment, stage print", 0, 3] }
    ]
  ),
  "timeline-advanced-06-relay" => Handover.new(
    title: "An excursion comes back to its parent; a relay does not",
    rows: [
      { name: "excurse", says: "the parent waits for its child and goes on afterwards",
        lanes: [{ name: "Fulfillment, stage ship", segments: [[4, 28, "ship begins"], [28, 58, "waits for its child", :waiting], [58, 82, "ship goes on"]] },
                { name: "LabelPurchase", segments: [[28, 58, "buy"]] }],
        arrows: [[28, 0, 1, "excurse"], [58, 1, 0, "the label"]] },
      { name: "relay", says: "the first journey is finished, and nobody waits",
        lanes: [{ name: "Checkout", segments: [[4, 18, "charge"], [18, 32, "confirm"], [32, 46, "hand_over"]], ends: "arrived, succeeded" },
                { name: "Fulfillment", segments: [[46, 60, "print"], [60, 74, "ship"], [74, 96, "send_shipping_notice"]] }],
        arrows: [[46, 0, 1, "relay"]], bracket: [4, 96, "one drive"] }
    ]
  ),
  "scopes-advanced-07-listeners" => Scopes.new(
    title: "Three places to listen, and what is heard from each",
    scopes: [["the outfit", "hears all of these"], ["one drive", "hears the run driven and its successors"], ["one journey", "hears this run"]],
    driven: "Checkout", successor: "Fulfillment", handover: "relay",
    children: %w[PrintRun PrintRun PrintTally], sent: "detach"
  ),
  "timeline-advanced-11-crash-points" => CrashPoints.new(
    title: "Four places a process can die in charge, and where the next one starts",
    first: "the first process", resumed: "the next process",
    segments: [[["charge_card", "handed over"], 190], [["the ledger", "records it"], 150],
               [["charge id asked,", "record_payment handed over"], 290], [["the boundary", "is written"], 130]],
    crashes: [[0, "crash_in(:charge)", "start"], [190, "after: :charge_card", "start"],
              [586, "after: :record_payment", "end"], [630, "after: :body", "start"]],
    again: "charge, from its first line",
    caption: "every crash resumes here: the row is the boundary before the stage"
  ),
  "record-advanced-12-stored-run" => RecordCard.new(
    title: "A row of fulfillments, and the three things today's class reads in it",
    readings: { position: [Picture::CAMP, "read as stage names of today's class"],
                snapshot: [Picture::PASSED, "read as today's declared members"],
                ledger: [Picture::TRAIL, "read as today's effect names and keys"] },
    rows: [
      ["id: 1"], ["order_id: 1"],
      ['log: ["embark"]', :position], ['stage: "print"', :position],
      ["error_message: nil"], ["abandonment_reason: nil"], ["failed: false"],
      ["enacted: {}", :ledger],
      ["snapshot_schema_version: 1"], ["lock_version: 2"], ["ended_at: nil"],
      ['wake_key: "after 30s"'], ["wake_at: 2026-03-01 09:00:30.000000000 UTC +00:00"], ['wake_description: "after 30s"'],
      ['print_outages: "null"', :snapshot],
      ["print_runs: [", :snapshot],
      [{ held: [
        ['"cursor": "await_print",', :position],
        ['"log": ["embark", "submit"],', :position],
        ['"error": null, "reason": false, "failed": false,'],
        ['"members": {', :snapshot],
        ['  "line_item_id": 1,', :snapshot],
        ['  "vendor": "staple-and-fold",', :snapshot],
        ['  "job_id": "pj_224982f15006",', :snapshot],
        ['  "requested_at": "2026-03-01T09:00:00.000000000Z"', :snapshot],
        ["},", :snapshot],
        ['"version": 1,'],
        ['"enacted": {', :ledger],
        ['  "submit_print_job": {', :ledger],
        ['    "1": ["2026-03-01T09:00:00Z", "submitted"]', :ledger],
        ["  }", :ledger],
        ["},", :ledger],
        ['"wait": { "wake_key": "after 30s", … }']
      ] }, :snapshot],
      ["  { ... the second title, the same shape ... }", :snapshot],
      ["]", :snapshot],
      ['print_tally: { "cursor": "hear", "log": ["embark"], … }', :snapshot]
    ]
  ),
  "route-advanced-13-shipment" => TrailMap.new(
    title: "Fulfillment with the shipment as a child of ship",
    width: 900, height: 500,
    description: "A trail through embark, then print, then ship, then send_shipping_notice, then arrive. A loop trail leaves ship and comes back to it: " \
                 "the excursion Shipment, with the stops weigh and buy_label. A smaller loop leaves buy_label for the excursion LabelPurchase and its stop buy. " \
                 "A spur marked parcel_short runs from weigh to a dead end, and a spur from ship runs to the same dead end, marked call_off. " \
                 "A signpost on the trail before ship reads check_quality: this way, for rows stored under that name."
  ) do
    trail [60, 180], [220, 160], [470, 185], [700, 160], [840, 180]
    loop_trail [470, 185], [[370, 340], [570, 340]]
    loop_trail [570, 336], [[570, 450]], out: [[528, 370], [528, 430]], back: [[612, 430], [612, 370]]
    spur "M 460 191 C 390 210, 240 250, 167 361"
    spur "M 363 342 C 300 356, 230 380, 172 372"
    dead_end 160, 370
    words 160, 400, "call_off", fill: Picture::TROUBLE, weight: "bold"
    words 270, 392, "parcel_short", fill: Picture::TROUBLE
    signboard 385, 178, "check_quality: this way", height: 100
    words 385, 68, "for rows stored under that name", style: "italic"
    flag 60, 180, :embark
    stop 220, 160, :print
    stop 470, 185, :ship
    stop 700, 160, :send_shipping_notice
    flag 840, 180, :arrive, arrived: true
    words 470, 288, "excursion: Shipment", style: "italic"
    small_stop 370, 340, nil
    words 384, 327, "weigh", anchor: "start"
    small_stop 570, 340, nil
    words 556, 327, "buy_label", anchor: "end"
    words 626, 404, "excursion: LabelPurchase", anchor: "start", style: "italic"
    small_stop 570, 450, :buy
  end,
  "map-advanced-14-finished-app" => TrailMap.new(
    title: "Smallpress: the trails a run takes, and who it calls on the way",
    width: 1000, height: 950,
    description: "A trail map of the finished app. Checkout runs through charge, confirm and hand_over, calling PaymentGateway at charge and OrderMailer at confirm; " \
                 "an arrow marked relay joins hand_over to the trailhead of Fulfillment. Fulfillment runs through print, ship and send_shipping_notice, " \
                 "calling OrderMailer at the last. Above print stand two loop trails, one PrintRun a title, each with the stops submit, await_print and report; " \
                 "one passes PrintVendor and the other PerfectBoundPress, and each sends a letter marked mail: Printed to a hut, PrintTally, with the stop hear. " \
                 "Below ship hangs the loop trail Shipment, with the stops weigh, beside PackingScale, and buy_label; a smaller loop off buy_label is " \
                 "LabelPurchase, with the stop buy, beside ShippingCarrier. Along the bottom Cancellation runs through end_checkout, end_fulfillment, refund, " \
                 "void and close, calling PaymentGateway, ShippingCarrier and OrderMailer at the last three. Rescue routes marked :cancelled climb from " \
                 "end_checkout and end_fulfillment to barriers marked abandon! across Checkout and Fulfillment. On the left AccountClosure runs down through " \
                 "close, end_runs and cancel_orders; a rescue route marked :account_closed leaves end_runs and joins both routes to the barriers, and an arrow " \
                 "marked start joins cancel_orders to the trailhead of Cancellation. A legend names where each trail was built: Checkout, chapter 6; " \
                 "Fulfillment, refactoring 1 and from-scratch 1; PrintRun, refactoring 7 and from-scratch 8; PrintTally, chapter 5; Shipment, chapter 13; " \
                 "LabelPurchase, chapter 2; Cancellation, refactoring 8 and from-scratch 9; AccountClosure, chapter 14."
  ) do
    red = Picture::TROUBLE
    blue = Picture::CAMP

    frame 20, 46, 305, 200
    words 34, 70, "Where each trail was built", anchor: "start", weight: "bold"
    [["Checkout", "chapter 6"], ["Fulfillment", "refactoring 1, from-scratch 1"], ["PrintRun", "refactoring 7, from-scratch 8"],
     ["PrintTally", "chapter 5"], ["Shipment", "chapter 13"], ["LabelPurchase", "chapter 2"],
     ["Cancellation", "refactoring 8, from-scratch 9"], ["AccountClosure", "chapter 14"]].each_with_index do |(name, built), index|
      words 34, 94 + index * 19, name, anchor: "start", weight: "bold", fill: Picture::TRAIL
      words 140, 94 + index * 19, built, anchor: "start"
    end

    trail [36, 396], [100, 384], [205, 396], [315, 384]
    trail [405, 396], [510, 384], [730, 396], [870, 384], [965, 396]
    trail [130, 565], [130, 620], [130, 675], [130, 730], [130, 792]
    trail [185, 810], [262, 810], [440, 810], [620, 810], [810, 810], [915, 810], [972, 810]

    loop_trail [510, 384], [[350, 240], [420, 240], [490, 240]], up: true, out: [[478, 340], [308, 318]], back: [[503, 280], [498, 340]]
    loop_trail [510, 384], [[550, 240], [620, 240], [690, 240]], up: true, out: [[522, 340], [517, 280]], back: [[732, 318], [542, 340]]
    loop_trail [730, 396], [[650, 530], [810, 530]]
    loop_trail [810, 526], [[810, 640]], out: [[768, 560], [768, 620]], back: [[852, 620], [852, 560]]

    line "M 490 232 L 490 128 Q 490 100 518 100 L 770 100 Q 800 100 808 124 L 815 146", colour: blue, width: 1.8, dash: "6 4", arrow: "mail"
    line "M 698 236 L 816 184", colour: blue, width: 1.8, dash: "6 4", arrow: "mail"
    envelope 640, 100
    envelope 757, 210
    words 640, 84, "mail: Printed", fill: blue
    words 772, 232, "mail: Printed", anchor: "start", fill: blue

    spur "M 262 799 L 262 414"
    spur "M 440 799 L 440 412"
    spur "M 141 675 L 440 675"
    junction 262, 675
    junction 440, 675
    barrier 262, 390
    barrier 440, 392
    words 272, 446, "abandon!", anchor: "start", fill: red, weight: "bold"
    words 450, 446, "abandon!", anchor: "start", fill: red, weight: "bold"
    words 200, 694, ":account_closed", fill: red
    words 271, 762, ":cancelled", anchor: "start", fill: red
    words 449, 762, ":cancelled", anchor: "start", fill: red

    line "M 326 385 L 397 394", arrow: "ink"
    words 360, 413, "relay", weight: "bold"
    line "M 141 731 C 172 738, 160 790, 177 805", arrow: "ink"
    words 178, 752, "start", anchor: "start", weight: "bold"

    building 100, 464, "PaymentGateway", label: :below
    building 205, 464, "OrderMailer", label: :below
    building 420, 200, "PrintVendor"
    building 620, 200, "PerfectBoundPress"
    building 870, 326, "OrderMailer"
    building 545, 545, "PackingScale"
    building 620, 770, "PaymentGateway"
    building 810, 770, "ShippingCarrier"
    building 915, 770, "OrderMailer"
    hut 838, 190
    words 870, 174, "PrintTally", anchor: "start", weight: "bold"
    words 870, 191, "hear", anchor: "start"

    trail_name 22, 346, "Checkout"
    flag 36, 396, :embark
    stop 100, 384, :charge
    stop 205, 396, :confirm
    stop 315, 384, :hand_over

    trail_name 600, 430, "Fulfillment", anchor: "middle"
    flag 405, 396, :embark
    stop 510, 384, :print, label: :below
    stop 730, 396, :ship
    stop 870, 384, :send_shipping_notice
    flag 965, 396, :arrive, arrived: true

    [[350, 420, 490], [550, 620, 690]].each do |submit, await_print, report|
      small_stop submit, 240, :submit, label: :above
      small_stop await_print, 240, :await_print, label: :above
      small_stop report, 240, :report, label: :above
      words await_print, 266, "PrintRun", weight: "bold"
      words await_print, 283, "detach, one a title", style: "italic"
    end

    words 730, 480, "Shipment", weight: "bold"
    words 730, 497, "excurse, held", style: "italic"
    small_stop 650, 530, :weigh, label: :left
    small_stop 810, 530, :buy_label, label: :right
    words 862, 588, "LabelPurchase", anchor: "start", weight: "bold"
    words 862, 605, "excurse, retry_on", anchor: "start", style: "italic"
    small_stop 810, 640, :buy

    trail_name 22, 522, "AccountClosure"
    flag 130, 565, :embark, label: :left
    stop 130, 620, :close, label: :left
    stop 130, 675, :end_runs, label: :left
    stop 130, 730, :cancel_orders, label: :left
    flag 130, 792, :arrive, arrived: true, label: :left

    trail_name 351, 790, "Cancellation", anchor: "middle"
    flag 185, 810, :embark
    stop 262, 810, :end_checkout, label: :below
    stop 440, 810, :end_fulfillment, label: :below
    stop 620, 810, :refund, label: :below
    stop 810, 810, :void, label: :below
    stop 915, 810, :close, label: :below
    flag 972, 810, :arrive, arrived: true
    words 185, 872, "started from OrdersController, from Fulfillment's call_off, or from cancel_orders", anchor: "start", style: "italic"

    words 20, 918, "Signs", anchor: "start", weight: "bold"
    line "M 76 914 L 116 914", colour: Picture::TRAIL, width: 4, dash: "10 7"
    words 124, 918, "a durable journey", anchor: "start"
    line "M 262 914 L 302 914", colour: Picture::TRAIL, width: 2.5, dash: "3 5"
    words 310, 918, "a child journey", anchor: "start"
    line "M 432 914 L 472 914", colour: red, width: 2.5, dash: "4 5"
    barrier 484, 914
    words 498, 918, "ended from outside", anchor: "start"
    line "M 640 914 L 672 914", colour: blue, width: 1.8, dash: "6 4"
    envelope 688, 914
    words 706, 918, "mail", anchor: "start"
    draw %(<g transform="translate(776 926) scale(0.6)">#{Picture.building(0, 0, "")}</g>)
    words 800, 918, "a provider", anchor: "start"
  end
}.freeze

out = File.expand_path("..", __dir__)
PICTURES.each { |name, picture| File.write(File.join(out, "#{name}.svg"), picture.to_svg) }
