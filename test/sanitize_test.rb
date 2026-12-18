# frozen_string_literal: true

require_relative "test_helper"

# sanitize: the exact result for the usual cases and for known XSS vectors (the cases of SanitizerTests.cs in
# z3l.FastHtmlParser), and random broken markup: the result, parsed again, has only allowed tags and attributes and
# safe URLs, and sanitizing it again changes nothing.
class SanitizeTest < Minitest::Test
  Html = FastHtmlParser::Html
  HtmlDocument = FastHtmlParser::HtmlDocument
  SanitizeOptions = FastHtmlParser::SanitizeOptions

  def s(html, options = nil, **changes)
    Html.sanitize(html, options, **changes)
  end

  KNOWN_CASES = [
    ["<script>alert(1)</script>hello", "hello"],
    ["<img src=x onerror=alert(1)>", "<img src=\"x\">"],
    ["<a href=\"javascript:alert(1)\">x</a>", "<a>x</a>"],
    ["<a href=\"JaVaScRiPt:alert(1)\">x</a>", "<a>x</a>"],
    ["<a href=\"jav&#x09;ascript:alert(1)\">x</a>", "<a>x</a>"],
    ["<a href=\"jav&#x0A;ascript:alert(1)\">x</a>", "<a>x</a>"],
    ["<a href=\" &#14; javascript:alert(1)\">x</a>", "<a>x</a>"],
    ["<a href=\"java script:alert(1)\">x</a>", "<a>x</a>"],
    ["<a href=\"&#106;&#97;&#118;&#97;&#115;&#99;&#114;&#105;&#112;&#116;&#58;alert(1)\">x</a>", "<a>x</a>"],
    ["<a href=\"vbscript:msgbox(1)\">x</a>", "<a>x</a>"],
    ["<a href=\"data:text/html;base64,PHNjcmlwdD5hbGVydCgxKTwvc2NyaXB0Pg==\">x</a>", "<a>x</a>"],
    ["<svg><style><img src=x onerror=alert(1)></style></svg>", ""],
    ["<svg onload=alert(1)><circle r=1></circle></svg>after", "after"],
    ["<math><mtext><table><mglyph><style><img src=x onerror=alert(1)>", ""],
    ["<noscript><p title=\"</noscript><img src=x onerror=alert(1)>\"></noscript>", ""],
    ["<template><img src=x onerror=1></template>t", "t"],
    ["<title><img src=x onerror=alert(1)></title><style>*{}</style><xmp><script>alert(1)</script></xmp>", ""],
    ["<iframe src=\"https://evil\"></iframe><iframe srcdoc=\"<script>alert(1)</script>\"></iframe>x", "x"],
    ["<form action=\"x\"><input name=a><button>Go</button></form>after", "after"],
    ["<object data=\"x.swf\"></object><embed src=\"x.swf\">e", "e"],
    ["<base href=\"https://evil/\"><meta http-equiv=\"refresh\" content=\"0;url=javascript:alert(1)\">" \
     "<link rel=stylesheet href=x>", ""],
    ["<div onmouseover=\"alert(1)\" ONCLICK=x OnFocus=y>t</div>", "<div>t</div>"],
    ["<img src=1 alt=\"x`onerror=alert(1)`\">", "<img src=\"1\" alt=\"x`onerror=alert(1)`\">"],
    ["<img src=\"a\" alt='\"><script>alert(1)</script>'>",
     "<img src=\"a\" alt=\"&quot;&gt;&lt;script&gt;alert(1)&lt;/script&gt;\">"],
    ["<p title=\"a\nb\" title=\"second\">x</p>", "<p title=\"a\nb\">x</p>"],
    ["<!-- <img src=x onerror=alert(1)> -->c", "c"],
    # A browser reads "<![CDATA[<img ...>" as a bogus comment; the parser finds the img in it. What is kept of it is
    # checked as any other tag, so the result is still safe.
    ["<![CDATA[<img src=x onerror=alert(1)>]]>d", "<img src=\"x\">]]&gt;d"],
    ["a < b > c &amp; &lt;script&gt; &copy; &nbsp;x", "a &lt; b &gt; c &amp; &lt;script&gt; \u00A9 &nbsp;x"],
    ["<b>unclosed <i>tags", "<b>unclosed <i>tags</i></b>"],
    ["<b><i>bold italic</b> rest</i>", "<b><i>bold italic</i></b> rest"],
    ["<p>one<p>two", "<p>one</p><p>two</p>"],
    ["<ul><li>a<li>b</ul>", "<ul><li>a</li><li>b</li></ul>"],
    ["<table><tr><td>1<td>2</table>", "<table><tr><td>1</td><td>2</td></tr></table>"],
    ["<font color=red face=x size=1>red</font> <center>c</center>",
     "<font color=\"red\" face=\"x\" size=\"1\">red</font> <center>c</center>"],
    ["<x-widget>custom</x-widget>", "custom"],
    ["<img src=\"x\" <script>", ""],
    ["text <img src=x onerror=alert(1)", "text "],
    ["</p></div>stray end tags</b>", "stray end tags"],
    ["<br/><hr/><wbr>", "<br><hr><wbr>"],
    ["<div/>x", "<div></div>x"]
  ].freeze

  KNOWN_CASES.each_with_index do |(html, expected), n|
    define_method("test_known_case_#{n}") do
      assert_equal expected, s(html), html
    end
  end

  def test_urls_relative_and_allowed_schemes_stay
    assert_equal "<a href=\"/rel/path\">r</a><a href=\"#top\">h</a><a href=\"?q=1\">q</a><a href=\"mailto:a@b.c\">m</a>" \
                 "<a href=\"tel:+123\">t</a><a href=\"https://ok.com/a?b=1&amp;c=2\">ok</a>",
                 s("<a href=\"/rel/path\">r</a><a href=#top>h</a><a href=?q=1>q</a><a href=\"mailto:a@b.c\">m</a>" \
                   "<a href=\"tel:+123\">t</a><a href=\"https://ok.com/a?b=1&amp;c=2\">ok</a>")
  end

  def test_urls_are_made_absolute_with_the_page_url
    doc = HtmlDocument.parse("<a href=\"../x?a=1&amp;b=2\">x</a>" \
                             "<img src=\"i.png\" srcset=\"s.png 1x, //cdn.example.com/b.png 2x\">",
                             "https://example.com/blog/post/")

    assert_equal "<a href=\"https://example.com/blog/x?a=1&amp;b=2\">x</a>" \
                 "<img src=\"https://example.com/blog/post/i.png\" " \
                 "srcset=\"https://example.com/blog/post/s.png 1x, https://cdn.example.com/b.png 2x\">",
                 doc.sanitize
    assert_equal "<a href=\"../x?a=1&amp;b=2\">x</a><img src=\"i.png\" srcset=\"s.png 1x, //cdn.example.com/b.png 2x\">",
                 doc.sanitize(absolute_urls: false)
    assert_equal doc.sanitize(absolute_urls: false), doc.sanitize(SanitizeOptions.new(absolute_urls: false))
  end

  def test_srcset_loses_only_the_bad_candidates
    assert_equal "<img srcset=\"a.png 1x, b.png 3x\">", s("<img srcset=\"a.png 1x, javascript:alert(1) 2x, b.png 3x\">")
    assert_equal "<img>", s("<img srcset=\"javascript:alert(1) 2x\">")
  end

  def test_data_images_only_when_allowed
    html = "<img src=\"data:image/png;base64,iVBORw0KGgo=\"><img src=\"data:image/svg+xml;base64,PHN2Zz4=\">"

    assert_equal "<img><img>", s(html)
    assert_equal "<img src=\"data:image/png;base64,iVBORw0KGgo=\"><img>", s(html, allow_data_images: true)
  end

  def test_styles_keep_only_plain_allowed_declarations
    assert_equal "<p style=\"color: red; font-family: 'Times New Roman'\">s</p>",
                 s("<p style=\"color:red;background:url(javascript:alert(1));width:expression(alert(1));" \
                   "font-family: 'Times New Roman';position:fixed\">s</p>")
    assert_equal "<p>s</p>", s("<p style=\"color:\\72 ed; behavior:url(x.htc); -moz-binding:url(x)\">s</p>")
    assert_equal "<p>s</p>", s("<p style=\"color: red /* */\">s</p>")
    assert_equal "<p>s</p>", s("<p style=\"background-image: image-set('x.png' 1x)\">s</p>")
    options = SanitizeOptions.new
    options.allowed_attributes.delete("style")
    assert_equal "<p>s</p>", s("<p style=\"color:red\">s</p>", options)
  end

  def test_styles_compare_function_names_as_dotnet_ignores_case
    # OrdinalIgnoreCase: the long s is an S, the dotless i an I
    assert_equal "<p>s</p>", s("<p style=\"width:expre\u017F\u017Fion(alert(1))\">s</p>")
    assert_equal "<p>s</p>", s("<p style=\"font-family:javascr\u0131pt\">s</p>")
    assert_equal "<p style=\"font-family: \u00C9cole\">s</p>", s("<p style=\"font-family:\u00C9cole\">s</p>")
  end

  def test_attributes_first_of_the_same_name_is_kept_in_lower_case
    assert_equal "<div id=\"a\" class=\"c\">t</div>", s("<div ID=a id=b class=c CLASS=d>t</div>")
  end

  def test_options_change_what_is_kept
    options = SanitizeOptions.new(allow_data_attributes: true, link_rel: "nofollow noopener")
    options.allowed_tags << "iframe"
    options.allowed_attributes << "allowfullscreen"
    options.allowed_tags.delete("b")

    assert_equal "<iframe src=\"https://www.youtube.com/embed/x\" allowfullscreen></iframe>bold<span data-id=\"7\">s</span>" \
                 "<a href=\"/x\" rel=\"nofollow noopener\">l</a><a>no href</a>",
                 s("<iframe src=\"https://www.youtube.com/embed/x\" allowfullscreen srcdoc=\"<b>\"></iframe><b>bold</b>" \
                   "<span data-id=7 onclick=x>s</span><a href=/x rel=author>l</a><a rel=author>no href</a>", options)

    # what is removed with its content keeps its text when it is taken out of the set
    keep_text = SanitizeOptions.new
    keep_text.removed_with_content.delete("button")
    assert_equal "Go", s("<button>Go</button>", keep_text)

    # sets compare names ignoring case; keywords change one option of the given ones
    assert_equal "<iframe>x</iframe>", s("<iframe>x</iframe>", allowed_tags: %w[IFRAME])
    assert_equal "<a href=\"/x\" rel=\"nofollow\">l</a>", s("<a href=/x>l</a>", options, link_rel: " nofollow ")
    assert_equal "<a href=\"/x\">l</a>", s("<a href=/x>l</a>", link_rel: "  ")
    assert_raises(ArgumentError) { s("x", no_such_option: true) }
    assert_raises(ArgumentError) { s("x", "not options") }
  end

  def test_the_default_options_are_not_changed
    assert_raises(FrozenError) { SanitizeOptions::DEFAULT.allowed_tags << "script" }
    copy = SanitizeOptions::DEFAULT.dup
    copy.allowed_tags << "iframe"
    refute_includes SanitizeOptions::DEFAULT.allowed_tags, "iframe"
    assert_equal SanitizeOptions::DEFAULT_TAGS.size, SanitizeOptions.new.allowed_tags.size
  end

  def test_forbidden_tags_are_never_written_even_when_allowed
    options = SanitizeOptions.new
    %w[script style svg math template noscript xmp plaintext base meta link].each { |t| options.allowed_tags << t }
    options.allowed_attributes << "onclick"
    options.allowed_attributes << "srcdoc"

    assert_equal "<p>x</p>",
                 s("<script>alert(1)</script><style>p{}</style><svg><g></g></svg><p onclick=x srcdoc=y>x</p>", options)
  end

  def test_a_tag_gives_the_tag_with_its_content_a_document_all_of_it
    doc = HtmlDocument.parse("<html><body><div id=a onclick=x><p>one</p><script>x</script></div><p>two</p></body></html>")

    assert_equal "<div id=\"a\"><p>one</p></div>", doc.find_by_name("div").sanitize
    assert_equal "<div id=\"a\"><p>one</p></div><p>two</p>", doc.sanitize
    assert_equal "<div id=\"a\"><p>one</p></div><p>two</p>", doc.find_by_name("body").sanitize
    assert_nil Html.sanitize(nil)
    assert_equal "", Html.sanitize("")
    assert_equal Encoding::UTF_8, Html.sanitize("<b>\u00E9</b>").encoding
    assert_equal Encoding::UTF_8, Html.sanitize("<b></b>").encoding
  end

  def test_a_page_read_as_xml_is_sanitized_as_html
    assert_equal "<p>a</p><div>b</div>", s("<?xml version=\"1.0\"?><p>a<div>b</div>")
    # the text before it stays
    assert_equal " \uFEFF<p>a</p><div>b</div>", s(" \uFEFF<?XML version=\"1.0\"?><p>a<div>b</div>")
  end

  def test_the_examples_of_the_readme
    assert_equal "<p>Hi </p>", s("<p onclick=\"steal()\">Hi <script>alert(1)</script></p>")
    assert_equal "<p>Hi <a>me</a></p>",
                 s("<p onclick=\"steal()\">Hi <script>alert(1)</script><a href=\"javascript:x()\">me</a></p>")
    assert_equal "<b>bold</b>", s("<b onclick=\"x()\">bold</b>")
    assert_equal "<a href=\"https://example.com/x\" rel=\"nofollow\">x</a>",
                 HtmlDocument.parse("<a href=/x>x</a>", "https://example.com/post").sanitize(link_rel: "nofollow")
  end

  # ----- the test pages -----

  ROOT = File.expand_path("../testdata", __dir__)
  FIXTURES = %w[quotes/page1.html quotes/tableful.html quotes/login.html books/index.html
                books/product-light-in-the-attic.html webscraper/allinone.html webscraper/tables.html].freeze

  FIXTURES.each do |path|
    define_method("test_the_sanitized_page_keeps_its_text_#{path.tr('/.-', '___')}") do
      doc = HtmlDocument.parse(File.binread(File.join(ROOT, path)), "https://example.com/a/b.html")
      sanitized = doc.sanitize

      # what a browser shows of the page is still there; only the text of buttons and other forms controls is not
      before = doc.find_by_name("body").text
      after = Html.to_text(sanitized)
      assert_operator after.length, :>=, before.length * 0.8, path
      check(sanitized, path)
      assert_equal sanitized, Html.sanitize(sanitized), path
    end
  end

  # ----- random markup -----

  PIECES = [
    "<p>", "</p>", "<div class=\"a\">", "</div>", "<b>", "</b>", "<i>", "</i>", "<a href=\"/x\">",
    "<a href=\"javascript:alert(1)\">", "<a href=\"jav&#x09;ascript:1\">", "<a href=\"  JAVASCRIPT:1\">", "</a>",
    "<img src=x onerror=alert(1)>", "<img src=\"data:text/html,x\">", "<script>alert(1)</script>", "<script>",
    "</script>", "<style>b{}</style>", "<svg><a href=javascript:1>s</a></svg>",
    "<math><mi>x</mi><style><img src=x onerror=1></style></math>", "<table>", "<tr>", "<td>", "</td>", "</table>",
    "<ul>", "<li>", "</ul>", "<!--", "-->", "<!-- c -->", "<![CDATA[", "]]>", "<noscript>", "</noscript>",
    "<template>", "</template>", "<textarea>", "</textarea>", "<title>", "</title>", "<xmp>", "</xmp>",
    "<iframe src=x>", "</iframe>", "<form>", "<input value=\"x\">", "<select><option>o</select>", "<p title=\"",
    "\">", "'", "\"", "<", ">", "&", "&lt;", "&gt;", "&amp;", "&quot;", "&#60;", "&#x3c;", "text", " ", "\n",
    "<span style=\"color:red;background:url(x)\">", "<span style=\"x:expression(1)\">", "</span>", "<p onclick=\"x\">",
    "<div/>", "<br/>", "<x-y>", "</x-y>", "<!doctype html>", "<base href=x>", "<meta charset=x>", "<plaintext>",
    "<object data=x>", "</object>", "<a href=\"&#106;avascript:1\">", "<img srcset=\"a 1x, javascript:1 2x\">",
    "<p/onclick=1>", "<img/src=x/onerror=1>", "<a href=x id=a id=b ID=c>", "<IMG SRC=x ONERROR=1>", "</", "<!",
    "<?xml x?>", "<h1>", "</h1>", "<blockquote>", "</blockquote>", "<code>", "</code>"
  ].freeze

  def test_random_markup_keeps_only_what_is_allowed_and_a_second_pass_changes_nothing
    # FHP_FUZZ_CASES and FHP_FUZZ_SEED run a longer check locally: FHP_FUZZ_CASES=1000000 rake test
    cases = (ENV["FHP_FUZZ_CASES"] || 3000).to_i
    random = Random.new((ENV["FHP_FUZZ_SEED"] || 20_261_122).to_i)
    cases.times do
      input = Array.new(random.rand(1..24)) { PIECES[random.rand(PIECES.size)] }.join
      once = s(input)
      check(once, input)
      assert_equal once, s(once), "not stable: #{input.inspect}"
    end
  end

  ALLOWED_TAGS = SanitizeOptions::DEFAULT_TAGS.to_set
  ALLOWED_ATTRIBUTES = SanitizeOptions::DEFAULT_ATTRIBUTES.to_set

  # The sanitized markup, parsed again, has only allowed elements and attributes and safe URLs.
  def check(sanitized, input)
    doc = HtmlDocument.parse(sanitized)
    doc.each do |tag|
      assert_includes ALLOWED_TAGS, tag.name, "<#{tag.name}> from: #{input.inspect}\n=> #{sanitized}"
      tag.attributes.each do |a|
        assert_includes ALLOWED_ATTRIBUTES, a.name, "#{a.name} on <#{tag.name}> from: #{input.inspect}"
        if %w[href src cite srcset].include?(a.name)
          compact = a.value.delete("\x00-\x20").downcase
          refute compact.include?("javascript:") || compact.include?("vbscript:") || compact.start_with?("data:"),
                 "#{a.name}=#{a.value.inspect} from: #{input.inspect}"
        end
        next unless a.name == "style"

        value = a.value.downcase
        refute value.include?("url") || value.include?("expression") || value.include?("\\"),
               "style=#{a.value.inspect} from: #{input.inspect}"
      end
    end
  end
end
