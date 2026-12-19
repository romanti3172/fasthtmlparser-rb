# frozen_string_literal: true

require_relative "test_helper"
require "json"

# The features built on the parser (attributes, forms, Markdown, Sanitize), compared with what z3l.FastHtmlParser (.NET) makes of the same pages
# (tools/conformance/Features.cs; the format is described in tools/conformance/README.md). Tags are named by their
# index in document order. Two sets of pages: the parser's conformance pages (testdata/conformance/input, expected in
# testdata/features/expected-conformance) and the pages made from the .NET feature tests (testdata/features/input,
# expected in testdata/features/expected).
class ConformanceFeaturesTest < Minitest::Test
  ROOT = File.expand_path("../testdata", __dir__)
  PAGE_URL = "https://Example.com:443/catalog/page-1.html?sort=asc#top" # as in tools/conformance/Program.cs
  SETS = {
    "conformance" => %w[conformance/input features/expected-conformance],
    "features" => %w[features/input features/expected]
  }.freeze

  PAGES = SETS.flat_map do |set, (input, expected)|
    Dir.glob(File.join(ROOT, expected, "*.json")).sort.map do |file|
      [set, File.basename(file, ".json"), File.join(ROOT, input, "#{File.basename(file, '.json')}.html"), file]
    end
  end.freeze

  def test_pages_present
    assert_operator PAGES.count { |p| p[0] == "conformance" }, :>=, 100
    assert_operator PAGES.count { |p| p[0] == "features" }, :>=, 400
  end

  PAGES.each do |set, name, input, expected|
    define_method("test_attributes_and_forms_#{set}_#{name}") do
      check(input, expected)
    end
    define_method("test_markdown_#{set}_#{name}") do
      check_markdown(input, expected)
    end
    define_method("test_sanitize_#{set}_#{name}") do
      check_sanitize(input, expected)
    end
    define_method("test_json_ld_#{set}_#{name}") do
      check_json_ld(input, expected)
    end
    define_method("test_article_#{set}_#{name}") do
      check_article(File.binread(input), PAGE_URL, expected)
    end
  end

  # Article() on the 130 test pages of Mozilla Readability (github.com/mozilla/readability, test/test-pages; Apache
  # License 2.0), which are not in this repository: clone it and set FHP_READABILITY_PAGES to its test/test-pages
  # folder (CI does). The expected results are in testdata/features/expected-articles.
  ARTICLE_URL = "http://fakehost/test/page.html" # as in tools/conformance/Features.cs
  READABILITY_PAGES = ENV.fetch("FHP_READABILITY_PAGES", "")

  if READABILITY_PAGES.empty? || !Dir.exist?(READABILITY_PAGES)
    def test_mozilla_pages
      flunk "FHP_READABILITY_PAGES: no folder #{READABILITY_PAGES}" unless READABILITY_PAGES.empty?
      skip "FHP_READABILITY_PAGES is not set: see the comment of this test"
    end
  else
    EXPECTED_ARTICLES = Dir.glob(File.join(ROOT, "features/expected-articles", "*.json")).sort.freeze

    def test_mozilla_pages_present
      assert_equal 130, EXPECTED_ARTICLES.size
      missing = EXPECTED_ARTICLES.reject do |f|
        File.exist?(File.join(READABILITY_PAGES, File.basename(f, ".json"), "source.html"))
      end
      assert_empty missing, "pages not in #{READABILITY_PAGES}"
    end

    EXPECTED_ARTICLES.each do |expected|
      name = File.basename(expected, ".json")
      define_method("test_mozilla_article_#{name}") do
        source = File.join(READABILITY_PAGES, name, "source.html")
        skip "#{source} is missing" unless File.exist?(source)

        check_article(File.binread(source), ARTICLE_URL, expected)
      end
    end
  end

  # The scopes of the Markdown data: the first few blocks of each kind (Features.cs).
  SCOPES = "article, main, table, ul, ol, blockquote, pre, dl, form, p"

  def check_markdown(input, expected)
    want = JSON.parse(File.read(expected, encoding: "UTF-8"))["markdown"]
    html = File.binread(input)
    doc = FastHtmlParser::HtmlDocument.parse(html, PAGE_URL)
    got = {
      "page" => doc.markdown,
      "pageNoLinksNoImages" => doc.markdown(links: false, images: false),
      "pageLinksOnly" => doc.markdown(images: false),
      "text" => FastHtmlParser::Html.to_markdown(html), # no page URL: links stay as written
      "scopes" => doc.css(SCOPES).first(6).map { |t| [t.index, t.markdown, t.markdown(links: false, images: false)] }
    }
    problems = got.filter_map do |field, value|
      next if value == want[field]

      "#{field}:\n  ruby: #{clip(value)}\n  .net: #{clip(want[field])}"
    end
    assert_empty problems, "#{expected}:\n#{problems.join("\n")}"
  end

  # The two option sets of Features.cs besides the default one, so that every switch of SanitizeOptions is used.
  def self.sanitize_a
    options = FastHtmlParser::SanitizeOptions.new(link_rel: "nofollow noopener")
    options.allowed_attributes.delete("style")
    options.allowed_tags << "iframe"
    options.removed_with_content.delete("iframe")
    options.allowed_schemes << "ftp"
    options.allowed_css_properties.delete("color")
    options
  end

  def self.sanitize_b
    FastHtmlParser::SanitizeOptions.new(allow_data_attributes: true, allow_data_images: true, absolute_urls: false)
  end

  def check_sanitize(input, expected)
    want = JSON.parse(File.read(expected, encoding: "UTF-8"))["sanitize"]
    html = File.binread(input)
    doc = FastHtmlParser::HtmlDocument.parse(html, PAGE_URL)
    got = {
      "page" => doc.sanitize,
      "pageA" => doc.sanitize(self.class.sanitize_a),
      "pageB" => doc.sanitize(self.class.sanitize_b),
      "text" => FastHtmlParser::Html.sanitize(html), # no page URL
      "scopes" => doc.css(SCOPES).first(6).map { |t| [t.index, t.sanitize] }
    }
    problems = got.filter_map do |field, value|
      next if value == want[field]

      "#{field}:\n  ruby: #{clip(value)}\n  .net: #{clip(want[field])}"
    end
    assert_empty problems, "#{expected}:\n#{problems.join("\n")}"
  end

  # JSON-LD: every field of Features.cs, compared as JSON (numbers as their text, the properties of the values in
  # order, repeated ones included; the other objects by key).
  def check_json_ld(input, expected)
    want = self.class.json_tree(File.binread(expected))["jsonLd"]
    doc = FastHtmlParser::HtmlDocument.parse(File.binread(input), PAGE_URL)
    got = self.class.json_tree(FastHtmlParser::Json.write(self.class.dump_json_ld(doc.json_ld)))
    problems = %w[items errors findAll findById].filter_map do |field|
      next if got[field] == want[field]

      "#{field}:\n  ruby: #{clip(got[field])}\n  .net: #{clip(want[field])}"
    end
    assert_empty problems, "#{expected}:\n#{problems.join("\n")}"
  end

  # JSON read with the library's own reader (numbers keep their text), objects made comparable: [:object, pairs] in
  # order under "value", Hashes elsewhere.
  def self.json_tree(text)
    values = []
    FastHtmlParser::Json.read_all(text, values, 10_000)
    canon(values[0], false)
  end

  def self.canon(v, ordered)
    case v
    when FastHtmlParser::JsonObject
      if ordered
        [:object, v.pairs.map { |k, x| [k, canon(x, true)] }]
      else
        v.pairs.to_h { |k, x| [k, canon(x, k == "value")] }
      end
    when Array then v.map { |x| canon(x, ordered) }
    when FastHtmlParser::JsonNumber then [:number, v.text]
    else v
    end
  end

  # What Features.cs writes for JSON-LD.
  def self.dump_json_ld(data)
    items = data.items.map do |item|
      getters = {}
      item.value.each do |name, _|
        next if getters.key?(name) # a repeated property: the getters read the last one

        getters[name] = {
          "string" => item.string(name),
          "strings" => item.strings(name),
          "decimal" => item.decimal_text(name),
          "url" => item.url(name),
          "urls" => item.urls(name),
          "items" => item.items(name).map { |i| short_item(i) }
        }
      end
      { "types" => item.types, "id" => item.id, "position" => item.position, "value" => item.value, "getters" => getters }
    end
    types = {}
    ids = {}
    data.items.each { |item| collect(item.value, types, ids, 0) }
    {
      "items" => items,
      "errors" => data.errors.map(&:position),
      "findAll" => types.keys.to_h { |t| [t, data.find_all(t).map { |i| short_item(i) }] },
      "findById" => ids.keys.to_h { |id| [id, (found = data.find_by_id(id)) && short_item(found)] }
    }
  end

  def self.short_item(item)
    { "types" => item.types, "id" => item.id, "value" => item.value }
  end

  def self.collect(value, types, ids, depth)
    return if depth > 64

    if value.is_a?(Array)
      value.each { |v| collect(v, types, ids, depth + 1) }
      return
    end
    return unless value.is_a?(FastHtmlParser::JsonObject)

    value.each do |name, v|
      if name == "@type"
        if v.is_a?(String)
          types[v] = true
        elsif v.is_a?(Array)
          v.each { |t| types[t] = true if t.is_a?(String) }
        end
      elsif name == "@id" && v.is_a?(String)
        ids[v] = true
      else
        collect(v, types, ids, depth + 1)
      end
    end
  end

  # Article() and IsProbablyReadable(): every field, byte for byte; length in UTF-16 code units, as .NET counts.
  def check_article(html, url, expected)
    want = JSON.parse(File.read(expected, encoding: "UTF-8"))
    doc = FastHtmlParser::HtmlDocument.parse(html, url)
    got = { "probablyReadable" => doc.probably_readable?, "article" => self.class.dump_article(doc.article) }
    problems = []
    problems << "probablyReadable: ruby #{got['probablyReadable']}, .net #{want['probablyReadable']}" if got["probablyReadable"] != want["probablyReadable"]
    if got["article"].nil? || want["article"].nil?
      problems << "article:\n  ruby: #{clip(got['article'])}\n  .net: #{clip(want['article'])}" if got["article"] != want["article"]
    else
      want["article"].each do |field, value|
        next if got["article"][field] == value
        # .NET's Length counts Environment.NewLine: "\r\n" on Windows, where the data was made, "\n" here
        next if field == "length" && value == got["article"][field] + want["article"]["textContent"].count("\n")

        problems << "#{field}:\n  ruby: #{clip(got['article'][field])}\n  .net: #{clip(value)}"
      end
    end
    assert_empty problems, "#{expected}:\n#{problems.join("\n")}"
  end

  # What Features.cs writes for Article().
  def self.dump_article(article)
    return nil if article.nil?

    {
      "title" => article.title, "byline" => article.byline, "excerpt" => article.excerpt,
      "siteName" => article.site_name, "publishedTime" => article.published_time, "image" => article.image,
      "language" => article.language, "content" => article.content, "textContent" => article.text_content,
      "length" => article.length
    }
  end

  def check(input, expected)
    want = JSON.parse(File.read(expected, encoding: "UTF-8"))
    doc = FastHtmlParser::HtmlDocument.parse(File.binread(input), PAGE_URL)
    got = self.class.dump(doc)
    problems = %w[attributes forms formOf].filter_map do |field|
      next if got[field] == want[field]

      "#{field}:\n  ruby: #{clip(got[field])}\n  .net: #{clip(want[field])}"
    end
    assert_empty problems, "#{expected}:\n#{problems.join("\n")}"
  end

  # What Features.cs writes, in the same shape.
  def self.dump(doc)
    attributes = []
    doc.each do |tag|
      list = tag.attributes
      next if list.empty?

      attributes << [tag.index, list.map { |a| [a.name, a.value, a.body, a.has_value?] }]
    end

    forms = doc.forms.map do |form|
      controls = form.controls
      {
        "tag" => form.node.index,
        "action" => form.action,
        "method" => form.method,
        "enctype" => form.enctype,
        "controls" => controls.map(&:index),
        "fields" => form.fields,
        "fieldsBySubmitter" => controls.map { |c| [c.index, form.fields(c)] }
      }
    end

    form_of = doc.filter_map do |tag|
      f = tag.form
      f && [tag.index, f.node.index]
    end

    { "attributes" => attributes, "forms" => forms, "formOf" => form_of }
  end

  def clip(v)
    s = v.inspect
    s.size > 2000 ? "#{s[0, 2000]}..." : s
  end
end
