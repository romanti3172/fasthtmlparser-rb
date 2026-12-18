# frozen_string_literal: true

require_relative "test_helper"

# HtmlDocument#article: the main content of a page and its metadata, as Mozilla's Readability finds them. Port of
# ArticleTests.cs and of the Article part of SanitizerAndReadabilityPackageTests.cs from z3l.FastHtmlParser.
class ArticleTest < Minitest::Test
  HtmlDocument = FastHtmlParser::HtmlDocument
  Html = FastHtmlParser::Html

  PARAGRAPH =
    "The quick brown fox jumps over the lazy dog, again and again, while the reporters watch, take notes, and ask " \
    "whether the dog will ever wake up, which, as everyone knows, it never does before noon."

  def page(head, body)
    "<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\">#{head}</head><body>#{body}</body></html>"
  end

  NEWS_BODY =
    "<nav class=\"menu\"><ul><li><a href=\"/\">Home</a></li><li><a href=\"/news\">News</a></li><li><a href=\"/sport\">Sport</a></li></ul></nav>" \
    "<div class=\"sidebar\"><h3>Popular</h3><ul><li><a href=\"/a\">Another story people read</a></li><li><a href=\"/b\">And one more story</a></li></ul></div>" \
    "<div id=\"main\"><article class=\"post\">" \
    "<h1>Foxes and dogs: a story of a long morning</h1>" \
    "<p class=\"byline\">By <a rel=\"author\" href=\"/authors/jane\">Jane Doe</a></p>" \
    "<p>#{PARAGRAPH}</p>" \
    "<p style=\"color:red\" onclick=\"track()\">A second paragraph, with <a href=\"/more\">a link</a> and <b>bold</b> text, " \
    "long enough to count as a paragraph of the story and not as a caption, as the rules say.</p>" \
    "<img data-src=\"/img/fox.jpg\" src=\"data:image/gif;base64,R0lGODlhAQABAAAAACw=\" alt=\"A fox\">" \
    "<script>var tracking = 1;</script>" \
    "<p>#{PARAGRAPH} #{PARAGRAPH}</p>" \
    "<div class=\"share-buttons\"><a href=\"https://twitter.com/share\">Tweet</a> <a href=\"https://facebook.com/share\">Share</a></div>" \
    "<p hidden>A hidden paragraph that a reader does not see, so it is not a part of the article that is shown.</p>" \
    "</article></div>" \
    "<div id=\"comments\"><h3>Comments</h3><p>First! What a great story about a fox, I loved every word of it, really.</p></div>" \
    "<footer class=\"footer\"><p>Copyright 2026 Example News. All rights reserved. Terms of use and privacy policy.</p></footer>"

  def test_the_article_is_the_story_without_the_rest_of_the_page
    article = HtmlDocument.parse(page("<title>Foxes and dogs: a story of a long morning | Example News</title>", NEWS_BODY),
                                 "https://news.example.com/2026/11/foxes").article

    refute_nil article
    text = article.text_content
    assert_includes text, "The quick brown fox jumps over the lazy dog"
    assert_includes text, "A second paragraph"
    ["Home", "Popular", "First!", "Copyright", "tracking", "hidden paragraph", "Tweet"].each do |not_article|
      refute_includes text, not_article
    end

    # clean HTML: no scripts, handlers, styles, classes; the links and the lazy image absolute
    content = article.content
    refute_match(/onclick|style=|class=|<script/i, content)
    assert_includes content, "<a href=\"https://news.example.com/more\">a link</a>"
    assert_includes content, "<img src=\"https://news.example.com/img/fox.jpg\" alt=\"A fox\">"
    assert_includes article.markdown, "[a link](https://news.example.com/more)"
    assert_includes article.markdown, "![A fox](https://news.example.com/img/fox.jpg)"

    assert_equal "Foxes and dogs: a story of a long morning", article.title
    assert_equal "By Jane Doe", article.byline # the text of the byline element, as Readability takes it
    assert_equal "en", article.language
    assert_equal article.text_content.length, article.length
    assert article.excerpt.start_with?("The quick brown fox")
    assert_equal Encoding::UTF_8, article.content.encoding
    assert_equal Encoding::UTF_8, article.title.encoding
  end

  def test_metadata_from_json_ld_comes_first
    json_ld =
      "<script type=\"application/ld+json\">{\"@context\":\"https://schema.org\",\"@graph\":[{\"@type\":\"WebSite\",\"name\":\"Site\"}," \
      "{\"@type\":\"NewsArticle\",\"headline\":\"Foxes and dogs\",\"author\":[{\"@type\":\"Person\",\"name\":\"Jane Doe\"},{\"name\":\"John Roe\"}]," \
      "\"datePublished\":\"2026-11-20T08:00:00Z\",\"description\":\"What the fox did.\",\"publisher\":{\"name\":\"Example News\"}," \
      "\"image\":{\"@type\":\"ImageObject\",\"url\":\"/img/lead.jpg\"}}]}</script>"
    meta =
      "<meta property=\"og:title\" content=\"OG title\"><meta property=\"og:site_name\" content=\"OG site\">" \
      "<meta name=\"author\" content=\"Meta Author\"><meta property=\"og:image\" content=\"https://cdn.example.com/og.jpg\">"

    article = HtmlDocument.parse(page("<title>Page title</title>" + json_ld + meta, NEWS_BODY),
                                 "https://news.example.com/2026/11/foxes").article

    refute_nil article
    assert_equal "Foxes and dogs", article.title
    assert_equal "Jane Doe, John Roe", article.byline
    assert_equal "What the fox did.", article.excerpt
    assert_equal "Example News", article.site_name
    assert_equal "2026-11-20T08:00:00Z", article.published_time
    assert_equal "https://news.example.com/img/lead.jpg", article.image
  end

  def test_metadata_from_json_ld_references_leave_it_to_the_meta_tags_yoast
    # Yoast gives the author, the publisher and the image as {"@id"} references into the graph. They are not
    # followed, as in Readability: the publisher is the company, not the site, and the "primaryimage" may be any
    # picture of the text, so og:site_name and og:image win
    json_ld =
      "<script type=\"application/ld+json\">{\"@context\":\"https://schema.org\",\"@graph\":[" \
      "{\"@type\":\"Article\",\"@id\":\"https://news.example.com/foxes/#article\",\"headline\":\"Foxes and dogs\"," \
      "\"author\":{\"@id\":\"https://news.example.com/#/schema/person/jane\"},\"publisher\":{\"@id\":\"https://news.example.com/#organization\"}," \
      "\"image\":{\"@id\":\"https://news.example.com/foxes/#primaryimage\"},\"datePublished\":\"2026-11-20T08:00:00+00:00\"}," \
      "{\"@type\":\"ImageObject\",\"@id\":\"https://news.example.com/foxes/#primaryimage\",\"url\":\"https://news.example.com/img/lead.jpg\"}," \
      "{\"@type\":\"Organization\",\"@id\":\"https://news.example.com/#organization\",\"name\":\"Example News\"}," \
      "{\"@type\":\"Person\",\"@id\":\"https://news.example.com/#/schema/person/jane\",\"name\":\"Jane Doe\"}]}</script>"
    meta = "<meta property=\"og:site_name\" content=\"OG site\"><meta property=\"og:image\" content=\"https://cdn.example.com/og.jpg\">"

    article = HtmlDocument.parse(page("<title>Page title</title>" + json_ld + meta, NEWS_BODY), "https://news.example.com/foxes/").article

    refute_nil article
    assert_equal "Foxes and dogs", article.title
    assert_equal "2026-11-20T08:00:00+00:00", article.published_time
    assert_equal "OG site", article.site_name
    assert_equal "https://cdn.example.com/og.jpg", article.image
  end

  def test_metadata_from_json_ld_as_sites_write_it
    # a raw line break in a string and a trailing semicolon: not JSON, read anyway
    json_ld = "<script type=\"application/ld+json\">\n{\"@type\":\"NewsArticle\",\"headline\":\"Foxes and dogs\"," \
              "\"description\":\"What the fox\ndid.\",\"author\":\"Jane Doe\"};\n</script>"

    article = HtmlDocument.parse(page("<title>Page title</title>" + json_ld, NEWS_BODY), "https://news.example.com/x").article

    assert_equal "Foxes and dogs", article&.title
    assert_equal "What the fox did.", article&.excerpt
    assert_equal "Jane Doe", article&.byline
  end

  def test_image_is_the_image_not_its_type_or_size
    # og:image:type came after og:image and took its place: "image/jpeg" as the address of the image
    meta = "<meta property=\"og:image\" content=\"https://cdn.example.com/lead.webp\">" \
           "<meta property=\"og:image:width\" content=\"1920\"><meta property=\"og:image:type\" content=\"image/jpeg\">" \
           "<meta property=\"og:title:alt\" content=\"not the title\"><meta property=\"og:title\" content=\"The title\">"
    article = HtmlDocument.parse(page(meta, NEWS_BODY), "https://news.example.com/x").article

    assert_equal "https://cdn.example.com/lead.webp", article&.image
    assert_equal "The title", article&.title
  end

  def test_image_is_a_web_address_only
    ["javascript:alert(1)", "data:image/svg+xml,<svg onload=alert(1)>", "vbscript:x"].each do |image|
      meta = "<meta property=\"og:image\" content=\"#{image}\">"
      assert_nil HtmlDocument.parse(page(meta, NEWS_BODY), "https://news.example.com/x").article&.image, image
      assert_nil HtmlDocument.parse(page(meta, NEWS_BODY)).article&.image, image
    end
    assert_equal "/img/a.png", HtmlDocument.parse(page("<meta property=\"og:image\" content=\"/img/a.png\">", NEWS_BODY)).article&.image
  end

  def test_metadata_from_meta_tags_when_there_is_no_json_ld
    meta =
      "<meta property=\"og:title\" content=\"The &amp; title\"><meta property=\"og:site_name\" content=\"Example News\">" \
      "<meta name=\"author\" content=\"Meta Author\"><meta property=\"article:published_time\" content=\"2026-11-21\">" \
      "<meta name=\"description\" content=\"A description.\"><meta name=\"twitter:image\" content=\"/t.jpg\">" \
      "<script type=\"application/ld+json\">{ broken json</script>"

    article = HtmlDocument.parse(page("<title>Page title</title>" + meta, NEWS_BODY), "https://news.example.com/x").article

    refute_nil article
    assert_equal "The & title", article.title
    assert_equal "Meta Author", article.byline
    assert_equal "A description.", article.excerpt
    assert_equal "Example News", article.site_name
    assert_equal "2026-11-21", article.published_time
    assert_equal "https://news.example.com/t.jpg", article.image
  end

  def test_title_without_the_site_name
    {
      "A long article title about foxes | Example News" => "A long article title about foxes",
      "Example News - A long article title about foxes and dogs" => "A long article title about foxes and dogs",
      "Example News: A long article title about foxes" => "A long article title about foxes",
      "Short | Site" => "Short | Site"
    }.each do |title, expected|
      article = HtmlDocument.parse(page("<title>#{title}</title>", "<div><p>#{PARAGRAPH}</p><p>#{PARAGRAPH}</p></div>")).article
      assert_equal expected, article&.title, title
    end
  end

  def test_a_page_without_text_has_no_article
    assert_nil HtmlDocument.parse("").article
    assert_nil HtmlDocument.parse("<html><body><script>x()</script><img src=a.png></body></html>").article
    assert_nil Html.article(nil)
    assert_nil Html.article("")
  end

  def test_a_short_page_still_gives_its_text
    # less than 500 chars: Readability tries again with fewer rules and takes the longest result
    article = HtmlDocument.parse(page("<title>Note</title>",
                                      "<div class=\"comment\"><p>Only a short note here, in a part named comment.</p></div>")).article

    refute_nil article
    assert_equal "Only a short note here, in a part named comment.", article.text_content
  end

  def test_data_tables_are_kept_layout_lists_of_links_are_not
    rows = (1..12).map { |i| "<tr><td>Fox #{i}</td><td>#{i * 3} kg</td><td>Forest</td></tr>" }.join
    body = "<div class=\"content\"><p>#{PARAGRAPH}</p><table><tr><th>Name</th><th>Weight</th><th>Home</th></tr>#{rows}</table>" \
           "<p>#{PARAGRAPH}</p><ul class=\"related\"><li><a href=\"/1\">Related one</a></li><li><a href=\"/2\">Related two</a></li></ul></div>"

    article = HtmlDocument.parse(page("<title>Foxes by weight in a forest near us</title>", body)).article

    refute_nil article
    assert_includes article.content, "<th>Weight</th>"
    assert_includes article.markdown, "| Fox 12 | 36 kg | Forest |"
    refute_includes article.text_content, "Related one"
  end

  def test_probably_readable_for_an_article_not_for_a_list_of_links
    assert HtmlDocument.parse(page("", NEWS_BODY)).probably_readable?
    assert HtmlDocument.parse(page("", NEWS_BODY)).probably_readable?(min_content_length: 100, min_score: 5)

    links = (1..50).map { |i| "<li><a href=\"/#{i}\">Story number #{i}</a></li>" }.join
    refute HtmlDocument.parse(page("", "<ul>#{links}</ul>")).probably_readable?
    refute HtmlDocument.parse(page("", "<p hidden>#{PARAGRAPH}#{PARAGRAPH}#{PARAGRAPH}</p>")).probably_readable?
    refute Html.probably_readable?(nil)
    refute Html.probably_readable?("")
  end

  def test_the_fixture_pages_give_an_article_or_nothing_and_never_raise
    fixtures = Dir.glob(File.expand_path("../testdata/{books,quotes,webscraper}/**/*.html", __dir__))
    refute_empty fixtures
    fixtures.each do |path|
      article = HtmlDocument.parse(File.binread(path), "https://example.com/catalog/page.html").article
      next if article.nil?

      assert_operator article.length, :>, 0, path
      refute_nil article.markdown, path
    end
  end

  # The Article part of SanitizerAndReadabilityPackageTests: the string entry points are the article of the parsed
  # page.
  def test_html_article_is_the_article_of_the_parsed_page
    html = "<html><head><title>A title of the story about foxes</title></head><body><nav><a href=/>Home</a></nav>" \
           "<article><p>The quick brown fox jumps over the lazy dog, again and again, while the reporters watch, take notes, and ask.</p>" \
           "<p>A second paragraph, long enough to count as one, with <a href=\"/more\">a link</a> in it, as the rules say.</p></article></body></html>"

    article = Html.article(html, "https://example.com/news/1")
    expected = HtmlDocument.parse(html, "https://example.com/news/1").article

    refute_nil article
    refute_nil expected
    assert_equal expected.content, article.content
    assert_equal expected.title, article.title
    assert_includes article.markdown, "[a link](https://example.com/more)"

    refute Html.probably_readable?(html)
    assert Html.probably_readable?(html, min_content_length: 50, min_score: 5)
  end
end
