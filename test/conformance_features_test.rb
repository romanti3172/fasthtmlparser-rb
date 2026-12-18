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
