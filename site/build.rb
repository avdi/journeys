# frozen_string_literal: true

# Builds the documentation site. Every Markdown file under docs/ becomes a page
# at the same relative path, the guide's parts and chapters are found by their
# directory and NN- filename prefix, and YARD writes the API docs under api/.
# The build fails when an internal link or image does not resolve.
#
#   script/site build

require "cgi"
require "commonmarker"
require "erb"
require "fileutils"
require "pathname"
require "rouge"

ROOT = File.expand_path("..", __dir__)
DOCS = File.expand_path(ENV.fetch("SITE_DOCS", "docs"), ROOT)
OUT = File.expand_path(ENV.fetch("SITE_OUT", "tmp/site"), ROOT)
# Only 404.html needs the base path; every other link is relative.
BASE_PATH = ENV.fetch("SITE_BASE_PATH", "/journeys")
REPO_URL = "https://github.com/avdi/journeys"
PART_TITLES = {
  "refactoring" => "Refactoring a Rails app to Journeys",
  "from-scratch" => "Journeys from scratch",
  "advanced" => "Advanced topics"
}.freeze
IMAGES = "**/*.{svg,png,jpg,jpeg,gif,webp}"
MARKDOWN = {
  render: { unsafe: true },
  extension: { header_ids: "", table: true, strikethrough: true, autolink: true, tasklist: true, footnotes: true }
}.freeze
ELSEWHERE = %r{\A(?:[a-z][a-z0-9+.-]*:|//)}i

def h(text) = CGI.escapeHTML(text.to_s)

def page_path(markdown_path) = markdown_path.sub(/README\.md\z/, "index.html").sub(/\.md\z/, ".html")

def artwork(name) = File.read(File.join(__dir__, "templates", name))

def template(name) = ERB.new(File.read(File.join(__dir__, "templates", "#{name}.html.erb")), trim_mode: "-")

class Page
  attr_reader :source, :url, :heading, :title, :body

  def initialize(source)
    @source = source
    @url = page_path(source)
    @body = frame_images(relink(wrap_tables(highlight(Commonmarker.to_html(markdown, options: MARKDOWN, plugins: { syntax_highlighter: nil })))))
    @heading = take_heading
    @title = CGI.unescapeHTML(heading.gsub(/<[^>]+>/, ""))
  end

  def part = source[%r{\Aguide/([^/]+)/}, 1]
  def number = File.basename(source)[/\A(\d+)-/, 1]
  def chapter? = !!(part && number)
  def short_title = title.sub(/\A\d+\.\s+/, "")
  def short_heading = heading.sub(/\A\d+\.\s+/, "")
  def mermaid? = body.include?('<pre class="mermaid">')

  private

  def markdown = File.read(File.join(DOCS, source))

  def take_heading
    found = nil
    body.sub!(%r{<h1[^>]*>(.*?)</h1>\n?}m) { found = $1.sub(/<a [^>]*class="anchor"><\/a>/, "") and "" }
    found || h(File.basename(source, ".md"))
  end

  def highlight(html)
    html.gsub(%r{<pre><code(?: class="language-([^"]+)")?>(.*?)</code></pre>}m) do
      language, code = $1, CGI.unescapeHTML($2)
      next %(<pre class="mermaid">#{h(code)}</pre>) if language == "mermaid"

      lexer = Rouge::Lexer.find(language.to_s) || Rouge::Lexers::PlainText
      %(<pre class="highlight" tabindex="0"><code>#{Rouge::Formatters::HTML.new.format(lexer.lex(code))}</code></pre>)
    end
  end

  def wrap_tables(html) = html.gsub("<table>", %(<div class="table-wrap" tabindex="0"><table>)).gsub("</table>", "</table></div>")

  def frame_images(html) = html.gsub(/<img src="([^"]+)"[^>]*>/) { %(<a class="plate" href="#{$1}">#{$&}</a>) }

  def relink(html) = html.gsub(/\b(href|src)="([^"]+)"/) { %(#{$1}="#{h(destination(CGI.unescapeHTML($2)))}") }

  def destination(target)
    return target if target.match?(ELSEWHERE) || target.start_with?("#")

    path, fragment = target.split("#", 2)
    absolute = File.expand_path(path, File.dirname(File.join(DOCS, source)))
    return on_github(absolute) unless "#{absolute}/".start_with?("#{DOCS}/")

    [page_path(path), fragment].compact.join("#")
  end

  def on_github(absolute)
    in_repo = Pathname(absolute).relative_path_from(File.dirname(DOCS)).to_s
    "#{REPO_URL}/#{File.directory?(File.join(ROOT, in_repo)) ? "tree" : "blob"}/main/#{in_repo}"
  end
end

Part = Data.define(:key, :title, :index, :chapters) do
  def url = "guide/#{key}/index.html"
  def written? = !!index || chapters.any?
  def sequence = [index, *chapters].compact
end

class Site
  def build
    FileUtils.rm_rf(OUT)
    copy_assets
    pages.each { write_page(it) }
    write_generated_pages
    build_api_docs
    report_broken_links
    puts "site: #{pages.size} pages and the API docs written to #{OUT}"
  end

  def pages = @pages ||= Dir.glob("**/*.md", base: DOCS).sort.map { Page.new(it) }

  def page(source) = pages.find { it.source == source }

  def parts
    @parts ||= (PART_TITLES.keys | pages.select(&:chapter?).map(&:part)).map do |key|
      index = page("guide/#{key}/README.md")
      Part.new(key:, title: PART_TITLES[key] || index&.title || key, index:, chapters: pages.select { it.chapter? && it.part == key })
    end
  end

  def part_of(page) = parts.find { it.key == page.part }

  def itinerary(part, root:, current: nil)
    template("itinerary").result_with_hash(part:, root:, current:)
  end

  private

  def copy_assets
    FileUtils.mkdir_p(OUT)
    FileUtils.cp_r(File.join(__dir__, "assets"), OUT)
    Dir.glob(IMAGES, base: DOCS).each do |image|
      FileUtils.mkdir_p(File.dirname(File.join(OUT, image)))
      FileUtils.cp(File.join(DOCS, image), File.join(OUT, image))
    end
  end

  def write_page(page)
    part = part_of(page)
    write(page.url, title: page.title, heading: page.chapter? ? page.short_heading : page.heading, body: without_links_to_unwritten_pages(page),
                    page:, part:, crumbs: crumbs(page, part), neighbours: neighbours(page, part))
  end

  # A link to a page nobody has written yet is shown as plain text and reported,
  # so a chapter can name its successors before they exist.
  def without_links_to_unwritten_pages(page)
    page.body.gsub(%r{<a href="([^"#]+\.html)(?:#[^"]*)?">(.*?)</a>}m) do
      link, path, text = $&, $1, $2
      next link if path.match?(ELSEWHERE) || urls.include?(File.expand_path(path, "/#{File.dirname(page.url)}").delete_prefix("/"))

      report_unwritten(page, path)
      %(<span class="unwritten" title="Not yet written">#{text}</span>)
    end
  end

  def report_unwritten(page, path)
    message = "docs/#{page.source} links to #{path}, which is not written"
    puts ENV["GITHUB_ACTIONS"] ? "::warning file=docs/#{page.source}::#{message}" : "site: #{message}"
  end

  def urls
    @urls ||= pages.map(&:url) | ["index.html", "guide/index.html"] | parts.select(&:written?).map(&:url)
  end

  def write_generated_pages
    write("index.html", title: nil, heading: nil, body: template("home").result_with_hash(site: self))
    write("404.html", title: "Page not found", heading: "Page not found", root: "#{BASE_PATH.chomp("/")}/",
                      body: %(<p>There is no page at this address. The <a href="#{h(BASE_PATH.chomp("/"))}/index.html">home page</a> lists what the site holds.</p>))
    write("guide/index.html", title: "Guide", heading: "Guide", body: template("guide").result_with_hash(site: self, root: "../")) unless page("guide/README.md")
    parts.reject(&:index).select(&:written?).each do |part|
      write(part.url, title: part.title, heading: h(part.title), body: itinerary(part, root: "../../"), part:, crumbs: [["Guide", "guide/index.html"]])
    end
  end

  def write(url, title:, heading:, body:, page: nil, part: nil, crumbs: [], neighbours: [nil, nil], root: "../" * url.count("/"))
    path = File.join(OUT, url)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, layout.result_with_hash(site: self, url:, title:, heading:, body:, page:, part:, crumbs:, neighbours:, root:))
  end

  def layout = @layout ||= template("layout")

  def crumbs(page, part)
    return [["Guide", "guide/index.html"], *([[part.title, part.url]] if page.chapter?)] if part
    return [["Guide", "guide/index.html"]] if page.source.start_with?("guide/") && page.url != "guide/index.html"
    return [["Decisions", "adr/index.html"]] if page.source.start_with?("adr/") && page.url != "adr/index.html"

    []
  end

  def neighbours(page, part)
    return [nil, nil] unless part

    sequence = part.sequence
    position = sequence.index(page)
    [(sequence[position - 1] if position.positive?), sequence[position + 1] || onward_from(part)]
  end

  # Both tracks continue into the advanced topics.
  def onward_from(part)
    advanced = parts.find { it.key == "advanced" }
    advanced.sequence.first unless part == advanced
  end

  def build_api_docs
    system("yard", "doc", "--output-dir", File.join(OUT, "api"), chdir: ROOT, exception: true)
    FileUtils.cp(File.join(__dir__, "yard.css"), File.join(OUT, "api/css/common.css"))
  end

  def report_broken_links
    broken = Dir.glob("**/*.html", base: OUT).reject { it.start_with?("api/") }.flat_map { |file| broken_links_in(file) }
    abort "site: broken links\n#{broken.map { "  #{it}" }.join("\n")}" if broken.any?
  end

  def broken_links_in(file)
    File.read(File.join(OUT, file)).scan(/\b(?:href|src)="([^"]+)"/).flatten.map { CGI.unescapeHTML(it) }.uniq.filter_map do |target|
      "#{file}: #{target}" unless target.match?(ELSEWHERE) || resolves?(file, target)
    end
  end

  def resolves?(file, target)
    path, fragment = target.split("#", 2)
    found = if path.empty? then File.join(OUT, file)
            elsif path.start_with?("/") then File.join(OUT, path.delete_prefix(BASE_PATH.chomp("/")))
            else File.expand_path(path, File.dirname(File.join(OUT, file)))
            end
    found = File.join(found, "index.html") if File.directory?(found)
    File.file?(found) && (fragment.to_s.empty? || !found.end_with?(".html") || File.read(found).include?(%(id="#{fragment}")))
  end
end

Site.new.build
