# frozen_string_literal: true

require_relative "test_helper"
require_relative "sanitize_hardening_test"

# article and probably_readable? on hostile markup: linear time, nothing raises. The Article part of
# ArticleAndSanitizerHardeningTests.cs in z3l.FastHtmlParser: before 1.8.1 the article extractor read the text of every
# nested heading, byline or small block.
class ArticleHardeningTest < Minitest::Test
  HtmlDocument = FastHtmlParser::HtmlDocument

  # 100,000 in the .NET tests: a quarter of it is enough to tell linear from quadratic in Ruby, and keeps CI short
  MANY = 25_000

  HOSTILE = SanitizeHardeningTest::HOSTILE.slice(
    "deep divs", "deep divs with line breaks", "deep headings", "deep bylines", "deep articles", "deep spans",
    "unclosed paragraphs", "unclosed list items", "unclosed cells", "cells out of tables", "many paragraphs"
  ).freeze

  HOSTILE.each do |name, make|
    define_method("test_#{name.tr(' ', '_')}") do
      doc = HtmlDocument.parse("<html><body>" + make.call + "</body></html>")
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      article = doc.article
      readable = doc.probably_readable?
      elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

      # well under a second or two when linear, under the limit on a slow CI runner
      assert_operator elapsed, :<, 20, name
      assert [true, false].include?(readable)
      article&.markdown
    end
  end

  # Twice the markup takes about twice the time, not four times.
  def test_time_grows_linearly
    time = lambda do |n|
      doc = HtmlDocument.parse("<title>A title of the page here</title>" + ("<div class=\"author\"><h2>" * n) + "x" + ("</h2></div>" * n))
      doc.article # warm up
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      doc.article
      Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    end
    small = time.call(MANY / 4)
    large = time.call(MANY)
    assert_operator large, :<, small * 10, "4x the markup took #{(large / small).round(1)}x the time"
  end
end
