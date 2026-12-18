# frozen_string_literal: true

require_relative "test_helper"

# sanitize on hostile markup: linear time, nothing raises, a second pass changes nothing. The sanitizer part of
# ArticleAndSanitizerHardeningTests.cs in z3l.FastHtmlParser: before 1.8.1 the sanitizer looked through all the open
# elements at every block (6 s for 100,000 nested divs, 1 MB).
class SanitizeHardeningTest < Minitest::Test
  Html = FastHtmlParser::Html
  HtmlDocument = FastHtmlParser::HtmlDocument

  # 100,000 in the .NET tests: a quarter of it is enough to tell linear from quadratic in Ruby, and keeps CI short
  MANY = 25_000

  HOSTILE = {
    "deep divs" => -> { ("<div>" * MANY) + "text, with commas" + ("</div>" * MANY) },
    "deep divs with line breaks" => -> { ("<div>x<br>" * (MANY / 4)) + ("</div>" * (MANY / 4)) },
    "deep headings" => -> { "<title>A title of the page here</title>" + ("<h2>" * MANY) + "x" + ("</h2>" * MANY) },
    "deep bylines" => -> { ("<div class=\"author\">" * MANY) + "x" + ("</div>" * MANY) },
    "deep articles" => -> { ("<article>" * (MANY / 4)) + ("text of an article, long enough to count. " * 10) + ("</article>" * (MANY / 4)) },
    "deep spans" => -> { ("<span>" * MANY) + "x" },
    "unclosed paragraphs" => -> { "<p>a" * MANY },
    "unclosed list items" => -> { "<ul>" + ("<li>a" * MANY) },
    "unclosed cells" => -> { "<table><tr><td>a" * (MANY / 4) },
    "cells out of tables" => -> { "<p><td><div>a" * (MANY / 4) },
    "many paragraphs" => -> { "<div>" + ("<div class=\"x\"><p>Some text, with commas, long enough to count as a paragraph.</p></div>" * (MANY / 4)) + "</div>" },
    # and a few of the sanitizer's own: many open elements that are not nested, attributes, styles, URLs
    "unclosed fonts" => -> { ("<font>" * MANY) + ("<p>a" * MANY) },
    "deep paragraphs in buttons" => -> { ("<p><button>" * (MANY / 4)) + ("<div>x" * (MANY / 4)) },
    "many attributes" => -> { "<div " + (1..MANY).map { |n| "a#{n}=x id=y " }.join + ">x</div>" },
    "long styles" => -> { "<p style=\"" + ("color:red;" * MANY) + "\">x</p>" },
    "long srcset" => -> { "<img srcset=\"" + ("a.png 1x, " * MANY) + "\">" },
    "references" => -> { "&amp;&lt;&#60;&copy&nbsp;\u00A0<>\r\n" * MANY }
  }.freeze

  HOSTILE.each do |name, make|
    define_method("test_#{name.tr(' ', '_')}") do
      doc = HtmlDocument.parse("<html><body>" + make.call + "</body></html>", "https://example.com/a/")
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      sanitized = doc.sanitize
      elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

      # a fraction of a second when linear, well under the limit on a slow CI runner
      assert_operator elapsed, :<, 10, name
      assert_equal sanitized, Html.sanitize(sanitized), name
    end
  end

  # Twice the markup takes about twice the time, not four times: checked on the case that was quadratic in .NET.
  def test_time_grows_linearly
    time = lambda do |n|
      doc = HtmlDocument.parse(("<div>" * n) + "x" + ("</div>" * n))
      doc.sanitize # warm up
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      3.times { doc.sanitize }
      Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    end
    small = time.call(MANY)
    large = time.call(MANY * 4)
    assert_operator large, :<, small * 10, "4x the markup took #{(large / small).round(1)}x the time"
  end
end
