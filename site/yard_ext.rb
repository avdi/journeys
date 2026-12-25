# frozen_string_literal: true

# The comments in lib/ are prose written for a reader of the source: a code
# sample is a paragraph indented two spaces, a ruled banner heads a section of
# a file, and a method may carry reek directives. YARD's Markdown wants a fence
# around the first, and the other two mean nothing in the API docs.
module ProseComments
  def parse(content, ...) = super(fence_samples(content.to_s.gsub(banner, "").gsub(reek_directives, "")), ...)

  private

  def banner = /^── .*─\s*$\n?/
  def reek_directives = /(?::reek:\w+\s*)+(?:—\s*)?/
  def list_item = /\A\s*[-*] /

  def fence_samples(text)
    [nil, *text.split(/\n{2,}/)].each_cons(2).map do |previous, paragraph|
      sample?(paragraph) && !previous.to_s.match?(list_item) ? "```ruby\n#{paragraph.gsub(/^  /, "")}\n```" : paragraph
    end.join("\n\n")
  end

  def sample?(paragraph) = paragraph.lines.any? && paragraph.lines.all? { it.start_with?("  ") }
end

YARD::DocstringParser.prepend(ProseComments)
