# frozen_string_literal: true

require_relative "test_helper"

# markdown on hostile, broken and random markup: it takes linear time, the result stays in proportion to the page,
# nothing raises. The cases of MarkdownHardeningTests.cs in z3l.FastHtmlParser.
class MarkdownHardeningTest < Minitest::Test
  Html = FastHtmlParser::Html
  HtmlDocument = FastHtmlParser::HtmlDocument

  # 100,000 in the .NET tests: a quarter of it is enough to tell linear from quadratic in Ruby, and keeps CI short
  MANY = 25_000

  # Markup on which a naive conversion takes quadratic time, recursion as deep as the page, or megabytes of padding.
  HOSTILE = {
    "deep quotes" => -> { ("<blockquote>" * MANY) + "x" + ("</blockquote>" * MANY) },
    "deep lists" => -> { ("<ul><li>" * MANY) + "x" },
    "deep lists with text" => -> { "<ol start=999999999><li>a" * MANY },
    "deep definitions" => -> { "<dl><dd>a" * MANY },
    "deep bold" => -> { ("<b>" * MANY) + "x" + ("</b>" * MANY) },
    "deep divs" => -> { ("<div>" * MANY) + "x" + ("</div>" * MANY) },
    "headings in headings" => -> { ("<h1>" * MANY) + "x" },
    "pairs over many blocks" => -> { "<b><i><del><q><sub><sup><a href=x>" + ("<p>a</p>" * MANY) },
    "unclosed links" => -> { "<a href=x>y" * MANY },
    "line breaks" => -> { ("<br>" * MANY) + "x" + ("<p><br>a<br></p>" * MANY) },
    "stray end tags" => -> { "</div></p></b>" * MANY },
    "special chars" => -> { "&amp;*_[]`<~|\\#-+>1." * MANY },
    "special chars at block starts" => -> { "<p># - + > 1. ===</p><li>---</li>" * MANY },
    "code spans" => -> { "<code>`</code><code>a|b</code>" * MANY },
    "long runs of backticks" => -> { "<code>" + ("`" * MANY) + "</code><pre>" + ("`" * MANY) + "\n" + ("`\n" * MANY) + "</pre>" },
    "pre in pre" => -> { ("<pre>" * MANY) + "x" },
    "a table per cell" => -> { ("<table><tr><td>" * (MANY / 4)) + "x" },
    "many rows" => -> { "<table>" + ("<tr><td>a<td>b" * MANY) + "</table>" },
    "wide cells" => -> { "<table><tr><td colspan=1000>a<td>b</table>" * (MANY / 10) },
    "wide and tall cells" => -> { "<table><tr>" + ("<td rowspan=65534 colspan=1000>a" * 50) + ("<tr><td>c" * MANY) + "</table>" },
    "a tall cell in every row" => -> { "<table>" + ("<tr><td rowspan=65534>a<td>b" * (MANY / 10)) + "</table>" },
    "rows of growing width" => -> { "<table>" + (1..400).map { |n| "<tr>" + ("<td>a" * n) }.join + "</table>" },
    "lists in cells" => -> { "<table><tr><td>a<td>" + ("<ul><li>x" * (MANY / 10)) + "</table>" },
    "captions" => -> { "<table>" + ("<caption>c</caption>" * MANY) + "<tr><td>a<td>b</table>" },
    "images" => -> { "<img src='a b(c' alt='[x]' title='\"t\"'>" * MANY },
    "long attribute values" => -> { "<a href=\"" + ("a(" * MANY) + "\" title=\"" + ("\"\\" * MANY) + "\">x</a>" },
    "plain text" => -> { "word " * MANY },
    "many words in cells" => -> { "<table>" + ("<tr><td>a b c d<td>e f g h" * (MANY / 4)) + "</table>" }
  }.freeze

  def now
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end

  # Linear: the page and a page a quarter of its size take about the same time per byte. A quadratic conversion
  # takes four times as long per byte on the big one (and seconds, not milliseconds).
  HOSTILE.each do |name, make|
    define_method("test_hostile_markup_is_converted_in_linear_time_#{name.tr(' ', '_')}") do
      html = make.call
      doc = HtmlDocument.parse(html)

      started = now
      markdown = doc.markdown
      again = doc.markdown
      seconds = now - started

      # What a page can grow by most is the prefix of nested quotes and lists, at most 64 chars before every line,
      # also before the blank line between two paragraphs: some 130 chars for "<p>x".
      assert_operator markdown.bytesize, :<=, 40 * html.bytesize + 4096,
                      "#{name}: #{html.bytesize} bytes of HTML gave #{markdown.bytesize} of Markdown"
      assert_equal markdown, again, name
      assert_operator seconds, :<, 20, "#{name}: converted twice in #{seconds.round(1)} s"
    end
  end

  # The time per byte does not grow with the page: a quadratic step shows up as a ratio near 8 between a page and an
  # eighth of it.
  def test_time_grows_linearly
    %w[deep\ lists line\ breaks many\ rows wide\ and\ tall\ cells special\ chars pairs\ over\ many\ blocks].each do |name|
      small = HOSTILE_SMALL[name].call
      big = HOSTILE_BIG[name].call
      t_small = best_time(HtmlDocument.parse(small))
      t_big = best_time(HtmlDocument.parse(big))
      per_byte = (t_big / big.bytesize) / (t_small / small.bytesize)
      assert_operator per_byte, :<, 4, "#{name}: #{t_small.round(4)} s for #{small.bytesize} bytes, " \
                                       "#{t_big.round(4)} s for #{big.bytesize} bytes"
    end
  end

  def best_time(doc)
    (1..3).map do
      started = now
      doc.markdown
      now - started
    end.min
  end

  def self.sized(count)
    {
      "deep lists" => -> { ("<ul><li>" * count) + "x" },
      "line breaks" => -> { ("<br>" * count) + "x" + ("<p><br>a<br></p>" * count) },
      "many rows" => -> { "<table>" + ("<tr><td>a<td>b" * count) + "</table>" },
      "wide and tall cells" => -> { "<table><tr>" + ("<td rowspan=65534 colspan=1000>a" * 50) + ("<tr><td>c" * count) + "</table>" },
      "special chars" => -> { "&amp;*_[]`<~|\\#-+>1." * count },
      "pairs over many blocks" => -> { "<b><i><del><q><sub><sup><a href=x>" + ("<p>a</p>" * count) }
    }
  end
  HOSTILE_SMALL = sized(5_000)
  HOSTILE_BIG = sized(40_000)

  def test_deep_nesting_is_indented_up_to_a_limit
    # 40 lists in each other: the first 32 are indented by two chars each, the rest stay at that depth
    lines = Html.to_markdown("<ul><li>level" * 40).split("\n")
    assert_equal 40, lines.size
    assert_equal "- level", lines[0]
    assert_equal "#{' ' * 62}- level", lines[31]
    assert_equal "#{' ' * 64}level", lines[32]
    assert_equal "#{' ' * 64}level", lines[39]

    # lists numbered from 999,999,999: eleven chars each, so five of them fit
    wide = Html.to_markdown(("<ol start=999999999><li>n" * 8) + ("<br>line" * 3))
    assert(wide.split("\n").all? { |line| line.size <= 64 + 16 }, wide)
    assert_includes wide, "#{' ' * 44}999999999. n"
  end

  def test_hostile_markup_keeps_its_text
    # what is too deep to be indented or too wide to be a table is still there
    assert_includes Html.to_markdown(("<blockquote><ul><li>" * 5000) + "the text"), "the text"
    assert_includes Html.to_markdown(("<table><tr><td colspan=1000>a<td>b</table>" * 5000) + "the text"), "the text"

    wide = Html.to_markdown("<table><tr>" + ("<td rowspan=65534 colspan=1000>a" * 50) + ("<tr><td>cell" * 1000) + "</table>")
    assert_equal 1000, wide.scan("cell").size
  end

  ROOT = File.expand_path("../testdata", __dir__)

  def test_page_cut_anywhere_is_converted
    # a page that was not loaded to its end, cut inside a tag, an attribute, an entity, a table
    Dir.glob(File.join(ROOT, "{books,quotes,webscraper}/*.html")).sort.each do |path|
      html = File.binread(path)
      random = Random.new(html.bytesize)
      30.times do
        cut = html.byteslice(0, random.rand(html.bytesize))
        markdown = Html.to_markdown(cut) || ""
        refute markdown.start_with?("\n") || markdown.end_with?("\n") || markdown.end_with?(" "),
               "#{path} cut at #{cut.bytesize}"
      end
    end
  end

  PIECES = [
    "<div>", "</div>", "<p>", "</p>", "<h1>", "</h1>", "<h3>", "</h3>", "<blockquote>", "</blockquote>",
    "<ul>", "</ul>", "<ol>", "</ol>", "<li>", "</li>", "<dl>", "<dt>", "<dd>", "</dl>", "<pre>", "</pre>", "<hr>", "<br>",
    "<b>", "</b>", "<i>", "</i>", "<del>", "</del>", "<a href=\"/u\">", "<a href='x y(z'>", "</a>", "<code>", "</code>",
    "<span>", "</span>", "<q>", "</q>", "<sub>", "</sub>", "<img src=\"i.png\" alt=\"a]b\">", "<input type=checkbox>",
    "<table>", "</table>", "<tr>", "</tr>", "<td>", "</td>", "<th>", "<td colspan=3 rowspan=2>", "<caption>", "<thead>",
    "</thead>", "<script>", "</script>", "<!-- c -->", "<svg>", "</svg>", "<x-y>", "</x-y>", "<", ">", "</", "<a href=",
    "text", " ", "\n", "word ", "1. ", "- ", "# ", "> ", "*", "_", "`", "[x]", "(y)", "|", "~~", "\\", "&amp;",
    "&lt;b&gt;", "&#42;", "&nbsp;", "---", "é", "日本", "\u{1F600}"
  ].freeze

  def test_random_markup_is_converted
    random = Random.new(20_261_120)
    2000.times do
      source = Array.new(random.rand(1...80)) { PIECES[random.rand(PIECES.size)] }.join
      doc = HtmlDocument.parse(source)
      markdown = doc.markdown

      # no line break at the ends, no line that ends with a space other than the two of a line break
      refute markdown.start_with?("\n") || markdown.end_with?("\n") || markdown.end_with?(" "), source
      assert markdown.valid_encoding?, source
      unless markdown.include?("```") # the lines of a code block are as they are written in the page
        markdown.split("\n").each do |line|
          flunk "a line ends with a space: [#{line}]\n#{source}" if line.end_with?(" ") && !line.end_with?("  ")
          flunk "a line ends with three spaces: [#{line}]\n#{source}" if line.end_with?("   ")
        end
      end

      # every tag gives the same Markdown again (nothing is left over from one conversion to the next)
      doc.first(5).each { |tag| assert_equal tag.markdown, tag.markdown, source }
    end
  end
end
