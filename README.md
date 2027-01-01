# fasthtmlparser for Ruby

[![CI](https://github.com/romanti3172/fasthtmlparser-rb/actions/workflows/ci.yml/badge.svg)](https://github.com/romanti3172/fasthtmlparser-rb/actions/workflows/ci.yml)
[![Gem](https://img.shields.io/gem/v/fasthtmlparser)](https://rubygems.org/gems/fasthtmlparser)

Ruby port of [z3l.FastHtmlParser](https://github.com/romanti3172/z3l.FastHtmlParser): a fast HTML / XML parser for
scraping, with **XPath 1.0** and **CSS selectors**. It is built for extracting data, not for building a DOM: a page
becomes a flat list of tags that hold only positions in the source. Text, attributes and entities are read when you
ask for them, and the values are substrings of the page.

**[fasthtmlparser.com](https://fasthtmlparser.com)** · [Documentation](https://fasthtmlparser.com/docs) · [Benchmarks](#benchmarks) · [License](#license)

## Features

- **CSS selectors and XPath 1.0**: `doc.css(...)`, `doc.xpath(...)`, compiled and cached.
- **Text as a reader sees it**, attributes decoded, links made absolute.
- **Forms** as a browser submits them: `form.fields(nil)`.
- **HTML to Markdown** with tables, lists and code blocks: `doc.markdown`.
- **Article extraction** by the method of Mozilla's Readability: `doc.article`.
- **HTML sanitizer** for untrusted markup: `doc.sanitize`.
- **JSON-LD**: the schema.org products, prices and articles of a page: `doc.json_ld`.
- **The same results** as the .NET original and the ports to [other languages](https://fasthtmlparser.com/#languages), checked on the same test pages.

## Install

```
gem install fasthtmlparser
```

Pure Ruby, no dependencies. Ruby 3.2 or later.

## Quick start

```ruby
require "fasthtmlparser"

html = '<article class="book"><h3><a href="b/1">A Light in the Attic</a></h3><p class="price">£51.77</p></article>'
doc = FastHtmlParser.parse(html, "https://example.com/")

doc.css("article.book").each do |book|
  link = book.css_first("h3 a")
  puts "#{link.text} #{link.href} #{book.css_first("p.price").text}"
end
puts doc.markdown
```

## Documentation

- [Documentation](https://fasthtmlparser.com/docs) and [guides](https://fasthtmlparser.com/guides): HTML to Markdown, article
  extraction, JSON-LD.
- Try it without installing: [the tag tree, CSS and XPath of any page](https://fasthtmlparser.com/#try), [a page as Markdown for RAG](https://fasthtmlparser.com/html-to-markdown-for-rag).
- Below: [the API in one page](#the-api-in-one-page), [forms](#forms), [markdown](#markdown), [sanitizing HTML](#sanitizing-html), [article extraction](#article-extraction), [structured data (JSON-LD)](#structured-data-json-ld),
  [benchmarks](#benchmarks).

## The API in one page

```ruby
require "fasthtmlparser"
include FastHtmlParser # Query, Tag, Attr, Html, CssQuery, XPathQuery

doc = FastHtmlParser.parse(page, "https://example.com/catalog/") # UTF-8; a byte order mark is skipped

# CSS selectors, as querySelectorAll / querySelector / matches
doc.css("article.product_pod").each do |pod|
  title = pod.css_first("h3 a").attr("title")
  price = pod.css_first("p.price_color").text
end
doc.css_first("ul#menu > li:last-child a").attr("href")
doc.css("tr:has(> td.price)")
card.css("> span") # the children of card

# XPath 1.0
doc.xpath("//div[@class='card']//span[@class='price']")
doc.xpath_values("//a[contains(@href, '/product/')]/@href")
doc.xpath_value("//dt[.='Price']/following-sibling::dd[1]")
doc.xpath_value("count(//table//tr)") # "12"

# compile once, reuse on any number of pages (and threads)
TITLES = XPathQuery.compile("//article//h3/a/@title")
TITLES.values(doc)

# search by name, class, id, attribute, text
doc.find_all(Query.by(:article).has_class("product_pod")).each do |pod|
  pod.find(Query.by(:p).has_class("price_color")).text
end

# one-call shortcuts (find_by_name_*, find_all_by_name_*, is_name_*?, parent_by_name, next_sibling_by_name,
# attribute_*, ...)
pod = doc.find_by_name_class(:article, "product_pod")
pod.find_by_name_itemprop(:span, "price").text
doc.find_by_name_text(:dt, "Price").next_sibling_by_name(:dd).text
doc.find_by_name_class("my-widget", "x") # any name works as a String or Symbol

# reading a tag
tag.text             # visible text, entities decoded
tag.text_line_breaks # <br> and block elements -> new line, <p> and headings -> paragraph
tag.attr(Attr::DATA_SRC) # decoded value; attr_raw: as written; has_attr?, has_class?, attrs
tag.attributes.each { |name, value| } # every attribute in source order: name in lower case, value decoded
tag.attributes.to_h  # {"href" => "/x?a=1&b=2", ...}; each TagAttribute also has body (as written) and has_value?
tag.href             # absolute URL, resolved against the page URL; src for src
tag.href_mail_to     # the address of a mailto: link; href_telephone for tel:
tag.source           # the opening tag without '<' and '>'
tag.name; tag.tag; tag.depth; tag.index; tag.start; tag.end

# navigation
tag.parent; tag.children; tag.next_sibling; tag.previous_sibling; tag.next; tag.previous
tag.parent_matching(Query.by(:table))
tag.text_after_until(Query.by(:br)) # the source between the tag and the next <br>

# Markdown: the page, or any part of it
doc.markdown                                  # headings, lists, links, tables, code, emphasis
doc.css_first("article").markdown(links: false, images: false)

# structured data: the products, offers, breadcrumbs... of the JSON-LD blocks
doc.json_ld.find("Product")&.item("offers")&.decimal("price")

# the article of the page, as the reader view of Firefox finds it
doc.article&.markdown if doc.probably_readable?
```

Queries: `Query.by(:div)`, `Query.by("custom-tag")` or `Query.any`, then `.has_class`, `.id`, `.attr`, `.text`,
`.id_starts_with`, `.text_starts_with`, `.body`, `.body_starts_with`, `.source`. Queries are immutable (frozen).
Tag names are symbols (`Tag::DIV` is `:div`, `Tag::COMMENT` is `:"!--"`) and `Attr` holds string constants
(`Attr::CLASS`, `Attr::DATA_SRC`); the two modules cover about 250 tag and 230 attribute names (HTML, SVG, MathML,
RSS, Atom, sitemap), and any other name works as a String or Symbol. Every method that takes a tag name takes a Symbol
or a String, case-insensitively.

The names are those of the other ports in Ruby style: `findByNameClass` is `find_by_name_class`, the predicates end
with `?` (`has_attr?`, `has_class?`, `has_children?`, `is?(query)`, `is_css?(selector)`, `is_name_class?(...)`).

A missing tag is `nil`; a missing value is `""`. The string methods (`css`, `xpath`, ...) compile and cache the query
and raise `CssSelectorError` / `XPathError` (both `ArgumentError`s) on an invalid one; `xpath` on an expression that
gives a number or string raises an `XPathError` (use `xpath_value`). `Html.to_text`, `Html.to_text_line_breaks` and
`Html.decode` and `Html.to_markdown` work on HTML fragments. A document is an `Enumerable` of its tags (`doc[i]`, `doc.size`, `doc.each`).

Documents are read-only, and documents and compiled queries can be shared between threads. The tags are kept as
arrays of positions; a tag object (`HtmlNode`) is made the first time a search, a selector or `node(i)` returns it.

CSS: type, `*`, `#id`, `.class`, attribute selectors with all operators and the `i` / `s` flags, the four combinators,
selector lists, `:first-child`, `:last-child`, `:only-child`, `:*-of-type`, `:nth-child(An+B [of S])` and its
relatives, `:not()`, `:is()`, `:where()`, `:has()`, `:empty`, `:root`, `:scope`, `:link`, `:checked`, `:disabled`,
`:enabled`, `:required`, `:optional`, `:contains("text")`. XPath: all axes except namespace, predicates, `|`, the
operators and all XPath 1.0 functions, plus `ends-with()`, `lower-case()`, `upper-case()`. HTML rules apply: names are
case-insensitive, the string-value of an element is its visible text, attribute values and text are decoded.

Parsing follows what a browser makes of the page where it matters for scraping: HTML5 optional end tags (`<li>`, `<p>`,
`<td>`, `<tr>`, `<option>` without end tags give the same elements as a browser), raw text in `<script>`, `<style>`,
`<textarea>`, `<title>`, comments as HTML5 reads them, void elements, nesting flattened past 512 levels, all 2125
named entities, CR LF read as LF. XML documents (RSS, Atom, sitemaps) are parsed by XML rules. Not done: full HTML5
tree construction (no implied `<tbody>` or `<html>`), and documents are read-only.

## Forms

`form` gives the form of a tag (an `HtmlForm`: the `<form>` itself or the form a control belongs to), `forms` all
forms of the page (or of the tags inside a tag). `fields(submitter = nil)` returns what a browser sends when the form
is submitted: `[name, value]` pairs in document order, ready for `URI.encode_www_form` and `Net::HTTP`.

```ruby
require "net/http"

form = doc.find(Query.by(:form).id("form1")).form

form.action  # absolute URL
form.method  # "get" / "post" / "dialog" (form.method(:sym) is still Object#method)
form.enctype # "application/x-www-form-urlencoded" / "multipart/form-data" / "text/plain"
form.fields  # [["__VIEWSTATE", "..."], ["__EVENTVALIDATION", "..."], ["txtSearch", "phone"]]

# an ASP.NET postback: send the clicked button too
button = doc.find(Query.by(:input).attr("name", "btnSearch"))
Net::HTTP.post(URI(form.action), URI.encode_www_form(form.fields(button)),
               "Content-Type" => "application/x-www-form-urlencoded")
```

As in a browser: controls without a name and disabled ones (also inside `<fieldset disabled>`) are left out, a checkbox
or radio button is sent only when checked (with its value or `on`), a `select` sends its selected option or the first
enabled one, an option without `value` sends its text, a `textarea` its text, controls outside the form with
`form="id"` belong to it, and submit buttons are sent only as the submitter (an image button sends `name.x=0` and
`name.y=0`). File inputs are left out; line breaks are sent as CR LF. `controls` lists the controls of the form.

## Markdown

`markdown` gives a page, or any part of it, as Markdown (CommonMark with the GitHub tables, strikethrough and task
lists): for a language model, a search index, a note to keep. The output is byte for byte that of `Markdown()` in the
.NET version.

```ruby
doc = FastHtmlParser.parse(html, "https://example.com/blog/post")

doc.markdown                                   # the whole page
doc.find_by_name(:article).markdown            # one part of it: the tag with its content
doc.css_first("table.specs").markdown          # "| Name | Value |\n| --- | --- |\n| ..."

# only the text and its structure: less to read for a language model
doc.find_by_name(:main).markdown(links: false, images: false)
doc.markdown(images: false)                    # links kept, images left out

FastHtmlParser::Html.to_markdown("<h2>Title</h2><p>Some <b>bold</b> text</p>") # "## Title\n\nSome **bold** text"
```

- Headings, paragraphs, line breaks, emphasis, strikethrough, quotes, rules, nested lists (numbered from their
  `start`, task lists with checkboxes), definition lists, code spans, code blocks with their language
  (`class="language-…"`), links and images with their titles.
- A table of data becomes a GitHub table: `colspan` and `rowspan` keep the columns in place, and a table without a
  heading row gets an empty one. A table that only lays out a page (a table inside it, a single column,
  `role="presentation"`) is written as the blocks in its cells.
- Only what a browser shows: `head`, `script`, `style`, `noscript`, `template`, comments, `svg` and form controls are
  left out.
- Links and images are absolute when the document has a page URL, the same addresses as `href` and `src` give. An
  image that a script loads on scroll is taken from `data-src`; a link without an address or with a script is written
  as its text. `Html.to_markdown` has no page URL: links stay as written.
- Text gets a backslash only where Markdown would read it as its own: `snake_case`, `2 * 3`, `[1]` and `AT&T` stay as
  they are; `*text*`, or a line that starts with `#`, `-` or `1.`, is escaped.
- The Markdown renders as the page reads. Emphasis that Markdown would not take for emphasis (`**Note:**text`,
  `文**「字」**文`) gets an empty comment next to it, two lists in a row get different markers, a link around several
  blocks becomes a link in each of them.
- One pass over the parsed tags, no object per tag, linear time on any markup (deep nesting, huge `colspan` and
  `rowspan`, thousands of unclosed tags: see `test/markdown_hardening_test.rb`). Lines end with LF; the result has no
  line break at its start or end, and is `""` when nothing is shown (`Html.to_markdown` gives `nil` for `nil` or
  `""`).

## Sanitizing HTML

`sanitize` makes untrusted HTML (comments, posts, e-mails, scraped pages) safe to put in a page. The output is byte for
byte that of `Sanitize()` in the .NET version.

```ruby
FastHtmlParser::Html.sanitize('<p onclick="steal()">Hi <script>alert(1)</script></p>')   # "<p>Hi </p>"

options = FastHtmlParser::SanitizeOptions.new(link_rel: "nofollow noopener")   # every link gets this rel
options.allowed_attributes.delete("style")
options.allowed_tags << "iframe"                                               # video embeds
options.removed_with_content.delete("iframe")
FastHtmlParser.parse(html, "https://example.com/post/1").sanitize(options)     # relative links made absolute

doc.sanitize(link_rel: "nofollow")                   # keywords change single options for one call
doc.css_first("article").sanitize                    # one part of the page
```

- Only the allowed tags, attributes, URL schemes (`http`, `https`, `mailto`, `tel`, relative) and CSS properties with
  plain values are kept. Every set of `SanitizeOptions` (`allowed_tags`, `allowed_attributes`, `url_attributes`,
  `allowed_schemes`, `allowed_css_properties`, `removed_with_content`; names compared ignoring case) can be changed,
  and so can `allow_data_attributes`, `allow_data_images`, `absolute_urls` and `link_rel`. A tag that is not allowed
  is left out and its text stays; `script`, `style`, form controls, frames and media go with their content.
- Never kept, whatever the options say: event handlers, `srcdoc`, `script`, `style`, `template`, `svg`, `math`. Hidden
  schemes (`JaVaScRiPt:`, entities, control characters) are found; CSS with `url(` or `expression` is dropped.
- The result is written anew: lower-case tags, attributes in double quotes, every text and value escaped, every element
  closed. Sanitizing it again changes nothing. Linear time on any markup (100,000 nested or unclosed tags: see
  `test/sanitize_hardening_test.rb`). `Html.sanitize` has no page URL and gives `nil` for `nil`, `""` for `""`.

## Article extraction

`article` finds the main content of a page, by the method of Mozilla's Readability (the reader view of Firefox): the
article without the menus, sidebars, comments, ads and footers around it. The result is that of `Article()` in the
.NET version, field for field.

```ruby
doc = FastHtmlParser.parse(html, "https://example.com/news/2026/11/foxes")

if doc.probably_readable? && (article = doc.article)   # the quick test passes over lists and search pages
  puts "#{article.title} by #{article.byline}, #{article.published_time}"
  markdown = article.markdown       # for a language model
  clean = article.content           # clean HTML, safe to show
end
FastHtmlParser::Html.article(html, url)               # the same from a string; nil for nil and ""
FastHtmlParser::Html.probably_readable?(html, min_content_length: 140, min_score: 20)
```

- `ReadableArticle`: `title`, `byline`, `excerpt`, `site_name`, `published_time`, `image` from JSON-LD, Open Graph,
  Twitter and Dublin Core metadata, or from the page itself (`<title>` without the site name, a byline, the first
  paragraph); `language` from `<html lang>`; `nil` when not found. `{"@id"}` references of the JSON-LD are not followed
  here (the publisher they lead to is often the company rather than the site): `og:site_name` and `og:image` come next.
  `image` is an `http` / `https` address only, absolute with the page URL.
- `content` is the article as clean HTML, written by `sanitize`: paragraphs, headings, lists, tables of data, links,
  images (lazy ones from `data-src`) and code, absolute with the page URL; `markdown` and `text_content` (its text with
  paragraphs and lines, `"\n"`) are made from it. `length` is the length of `text_content` in UTF-16 code units, as
  .NET counts.
- The page is not changed: what Readability removes is marked in the tag list and the text is counted in one pass;
  linear time on any markup (`test/article_hardening_test.rb`). `article` is `nil` for a page in which no text was
  found.
- `probably_readable?` is Readability's `isProbablyReaderable`: enough paragraphs of shown text outside the parts that
  look like sidebars or comments. Much faster than `article`.
- On the 130 test pages of Mozilla Readability the text of the article matches Readability's own at 0.99 (mean F1 by
  words; ruby-readability: 0.89).

## Structured data (JSON-LD)

`json_ld` reads the `<script type="application/ld+json">` blocks of a page: the products, offers, breadcrumbs, articles
and organizations it describes for search engines. The items, their values and what every getter gives are those of
`JsonLd()` in the .NET version.

```ruby
data = FastHtmlParser.parse(html, "https://shop.example.com/p/1").json_ld

if (product = data.find("Product"))               # at the top, in "@graph" or inside another item
  offer = product.item("offers")
  puts "#{product.string('name')}: #{offer&.decimal('price')} #{offer&.string('priceCurrency')}"
  puts product.url("image")                       # absolute with the page URL, from a string or an ImageObject
end
data.find("BreadcrumbList")&.items("itemListElement")&.each do |crumb|
  puts crumb.string("name") || crumb.item("item")&.string("name")
end
FastHtmlParser::Html.json_ld(html, url)           # the same from a string; StructuredData::EMPTY for nil and ""
```

- `StructuredData#items` are the items at the top of the blocks (arrays and `"@graph"` opened); `find` / `find_all`
  find a type at any depth (compared without the schema.org prefix and the case: `"product"` finds
  `"https://schema.org/Product"`, not `"ProductGroup"`), `find_by_id` and `items` follow `{"@id"}` references.
  `errors` names the blocks that could not be read (`position`: the byte offset of `<script`, `message`); nothing is
  raised.
- `StructuredItem`: `types` (schema.org prefixes stripped), `id`, `position`, `source` (`:json_ld`), `is?(type)`,
  `has?(name)`, and getters that take the different ways sites write one thing: `string` / `strings` (a string trimmed
  and with `&amp;` decoded, a number as written, the first of an array, the `"@value"` of a value object), `decimal`
  (`1990`, `"1990"`, `"1 990,50"` and `"1,990.50"` all give a `BigDecimal`; `decimal_text` gives it as .NET writes the
  decimal, `"1990.50"`), `url` / `urls` (absolute, from a string or the `url`, `contentUrl` or `@id` of an item),
  `item` / `items`.
- `value` is the item as the page wrote it, a `JsonObject`: the properties in order, a property given twice kept
  twice (`[]` gives the last one, as `.NET` does), numbers as `JsonNumber` with their text (`1.50` stays `1.50`),
  `to_json` and `to_h`. The library has its own JSON reader: it takes exactly what System.Text.Json takes with the
  options of the .NET version (trailing commas, comments, several values one after another, a depth of 64; no `NaN`,
  no single quotes), which Ruby's `JSON.parse` does not (it keeps only the last of repeated properties, and turns
  numbers into Float or Integer).
- A block that is not JSON is read again with the usual mistakes put right: raw line breaks, tabs and bad escapes
  (`\'`) in strings, trailing commas and semicolons, `<!-- -->` and CDATA around it, several objects with commas
  between them, the whole block escaped as HTML (`{&quot;@type&quot;:...}`).
- The items have the form of JSON-LD whatever the source: microdata and Open Graph will come as calls of their own.
- `decimal` loads the bigdecimal gem when it is first called (it comes with Ruby; under Bundler on Ruby 3.4 and later
  add `gem "bigdecimal"` to the Gemfile). The library itself still has no dependencies.

## Strings and positions

The page is read as UTF-8 bytes, whatever the encoding of the String you pass (the string itself is not changed), and
every string the library gives back is UTF-8. Positions (`start`, `end`) are **byte offsets** into the source, as in
the Go, Rust, Python and PHP ports: `doc.source.byteslice(tag.start, tag.end - tag.start + 1)` is the whole element.
(.NET, Java and JavaScript count UTF-16 units; the conformance data holds byte offsets, so every port is checked
against the same numbers.) XPath counts as .NET does: `string-length()` gives UTF-16 units (an emoji is 2),
`substring()` and `translate()` work on characters. Broken UTF-8 does not raise: the bytes are kept as they are.

Intended differences from .NET: `text_line_breaks` and `ReadableArticle#text_content` join lines with `"\n"` on every
OS (.NET uses `Environment.NewLine`; its `ReadableArticle.Length` counts `"\n"` on every OS, as here), and a missing value is `""` where .NET returns null. Links resolved against the page are
written as .NET's `System.Uri` writes them (host in lower case, no default port, readable escapes); absolute links are
returned as written.

## Same results as the .NET version

The conformance tests compare the port with z3l.FastHtmlParser 1.4.1 (.NET) on 121 pages: the test fixtures, the
broken-markup snippets of the .NET cross-check tests, extra edge cases (entities, raw text, comments, XML, custom
elements, 600-deep nesting, Unicode whitespace, links of every kind, line breaks), and every fixture with
`</li> </p> </td> </tr>` left out, plus three copies of each with random end tags dropped, names upper-cased and the
page cut off, and copies saved with CR LF and with a lone CR.

- `test_tags_texts_attributes_navigation_and_links_*`, every tag (over 15,000): names, parents, depths, positions,
  visible text, text with line breaks, 10 attribute values, the opening tag source, next / previous tag and sibling,
  children, the resolved href and src, mailto: and tel: values, and the text after the tag must be identical.
- `test_xpath_and_css_results_*`, 569 queries: every string of the .NET XPath and CSS tests plus extra ones for the
  axes, functions and selectors. Whether each one compiles must be the same (119 are invalid); the 228 XPath and 222
  CSS queries that compile are run on every page, on the document and from three tags of the page, and every CSS
  selector is also matched against every tag. Selected tags and values must be identical.

- `conformance_features_test.rb`: `attributes` of every tag, and every form (action, method, enctype, controls, the
  fields with no submitter and with each control as the submitter) and the form of every tag, on the 121 pages above
  and on 492 pages made from the HTML of the .NET feature tests (613 pages: 13,310 tags with attributes, 204 forms);
  compared with z3l.FastHtmlParser's current sources (`testdata/features`, which also holds the data of the features
  not ported yet).
- `test_markdown_*` in the same file: `markdown` of every page with the page URL, without links and images, without
  images, `Html.to_markdown` of the source (no page URL), and `markdown` of up to six blocks of each page (`article`,
  `main`, `table`, lists, quotes, `pre`, `form`, `p`) with and without links: all 613 pages byte for byte. The unit
  tests of the .NET Markdown (`test/markdown_test.rb`, 121 cases) and the Markdown that .NET saves next to the 14 test
  pages pass as well.
- `test_json_ld_*` in the same file: every item of `json_ld` (types, id, position, the value compared as JSON with the
  numbers as written and the properties in order) with what every getter gives for each of its properties, the
  positions of the blocks that could not be read, `find_all` for every type and `find_by_id` for every id on the page:
  all 613 pages identical. The unit tests of the .NET version (`JsonLdTests`) pass as well (`test/json_ld_test.rb`).
  Checked besides against the .NET library itself on random input: the JSON reader and the decimal of numbers on
  24,000 random texts (deep nesting, comments, broken numbers, 30-digit decimals rounded as .NET rounds them),
  `decimal` of 8,000 random strings, and 900 random pages of broken, escaped and nested blocks, with no difference.
  What may differ: a URL with both an invalid `%` escape and a character outside the BMP (.NET escapes it oddly), and
  a few other URLs that no page writes (`\\host` shares with odd characters, `#` inside a fragment with escapes); a
  string with a lone surrogate escape (`"\ud800"`), which .NET refuses with an exception, is read with U+FFFD.
- `test_sanitize_*` in the same file: `sanitize` of every page with the default options and with the two option sets of
  the .NET tool (every set and switch changed), `Html.sanitize` of the source, and `sanitize` of up to six blocks of
  each page: all 613 pages byte for byte. The XSS vectors and other unit tests of the .NET sanitizer pass as well
  (`test/sanitize_test.rb`), with random broken markup checked for allowed output and idempotence.
- `test_article_*` in the same file: `probably_readable?` and every field of `article` (title, byline, excerpt, site
  name, published time, image, language, content, text content, length) on all 613 pages byte for byte; and
  `test_mozilla_article_*` the same on the 130 test pages of Mozilla Readability (the pages stay in that repository:
  clone github.com/mozilla/readability and set `FHP_READABILITY_PAGES` to its `test/test-pages`; CI does). The unit
  tests of the .NET version (`ArticleTests`) pass as well (`test/article_test.rb`).

All pass on Ruby 3.2 and 4.0, with one documented exception: on the page nested 600 levels deep, where the .NET result
depends on the order of an unstable sort.

The expected output in `testdata/conformance` and `testdata/features` is produced by `tools/conformance`, a small .NET
program that references the z3l.FastHtmlParser package; it is shared with the other ports (see
`tools/conformance/README.md`).

## Benchmarks

`cd bench && bundle install && bundle exec ruby bench.rb` (Ruby 4.0.9, AMD Ryzen 7 3800X, Windows; median time per call
after a one-second warm-up). The RubyInstaller builds for Windows have no YJIT, so these numbers are for the plain
interpreter; with YJIT (Linux, macOS) the pure-Ruby parser gains more than the C parsers it is compared with. Nokogiri
1.19.7 parses with libxml2 2.13 (`Nokogiri::HTML4`) or with gumbo, the HTML5 parser (`Nokogiri::HTML5`); Oga 3.5 is a
pure-Ruby parser. Before timing, the benchmark checks that every library extracts exactly the same records.

Parse a page:

| Page | fasthtmlparser | Nokogiri HTML4 | Nokogiri HTML5 | Oga |
|---|---:|---:|---:|---:|
| quotes, 11 KB | **456 μs** | 526 μs | 802 μs | 3.14 ms |
| laptops, 38 KB | **1.40 ms** | 1.79 ms | 2.38 ms | 10.11 ms |
| books, 51 KB | 1.54 ms | **1.45 ms** | 3.23 ms | 10.28 ms |
| books x10, 510 KB | 15.47 ms | **14.44 ms** | 31.01 ms | 107.99 ms |
| books without `</li>` `</p>` | 1.97 ms | **1.56 ms** | 2.83 ms | 9.62 ms |

Scrape a page: parse and extract the records. Books: 20 × title, price, rating; quotes: 10 × text, author, tags.

| Task | fasthtmlparser `find` | CSS | XPath | Nokogiri HTML4 CSS | HTML4 XPath | HTML5 CSS | HTML5 XPath | Oga CSS | Oga XPath |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| books | **2.26 ms** | 2.48 ms | 3.05 ms | 3.13 ms | 2.74 ms | 4.57 ms | 3.88 ms | 13.86 ms | 14.28 ms |
| quotes | **834 μs** | 881 μs | 1.21 ms | 1.32 ms |  | 1.55 ms |  | 4.66 ms |  |

A pure-Ruby parser that keeps only positions parses about as fast as libxml2 and 2x faster than gumbo; extracting the
records is where it wins, because nothing is built that is not asked for. The full output is in `bench-results.md`.

Convert a page to Markdown (`bundle exec ruby bench.rb 2 markdown`): parse and convert, against
[reverse_markdown](https://github.com/xijo/reverse_markdown) 3.1 (`github_flavored: true`), which converts a Nokogiri
document; time per call, and memory allocated per call (Ruby objects and malloc, GC off).

| Page | fasthtmlparser | reverse_markdown |
|---|---:|---:|
| quotes, 11 KB | **1.89 ms**, 95 KB | 5.07 ms (2.7x), 721 KB (7.6x) |
| laptops, 38 KB | **3.85 ms**, 193 KB | 8.45 ms (2.2x), 1.5 MB (8x) |
| books, 51 KB | **5.35 ms**, 223 KB | 13.67 ms (2.6x), 2.1 MB (9.6x) |

With YJIT (the CI runner, Ubuntu, Ruby 4.0, short measurements): 1.0 / 2.4 / 2.8 ms against 2.9 / 5.9 / 9.4 ms.

Sanitize untrusted HTML (`bundle exec ruby bench.rb 2 sanitize`): parse and sanitize, against the
[sanitize](https://github.com/rgrove/sanitize) gem 7.0 (`Sanitize::Config::RELAXED`), Loofah 2.25 (`:prune`) and
rails-html-sanitizer 1.7 (`SafeListSanitizer`), each with its own default rules; time and memory allocated per call.

| Input | fasthtmlparser | sanitize (RELAXED) | Loofah (:prune) | rails-html-sanitizer |
|---|---:|---:|---:|---:|
| a comment, 555 B | **282 μs**, 18 KB | 1.28 ms (5x), 196 KB | 1.27 ms (4x), 178 KB | 1.15 ms (4x), 194 KB |
| quotes, 11 KB | **2.77 ms**, 129 KB | 10.09 ms (4x), 1015 KB | 13.19 ms (5x), 1.2 MB | 11.26 ms (4x), 1.2 MB |
| laptops, 38 KB | **6.19 ms**, 302 KB | 21.53 ms (3x), 2.3 MB | 29.75 ms (5x), 3.4 MB | 25.38 ms (4x), 3.3 MB |
| books, 51 KB | **7.87 ms**, 369 KB | 29.53 ms (4x), 2.9 MB | 37.22 ms (5x), 3.5 MB | 40.84 ms (5x), 4.0 MB |

Read the JSON-LD of a page (`bundle exec ruby bench.rb 2 jsonld`): parse, find the blocks and read them, against
Nokogiri (HTML4 and HTML5) + `JSON.parse` of the blocks' text. The pages are the bench pages with the JSON-LD a shop
writes (a `"@graph"` with the organization, the site and the breadcrumbs, and an `ItemList` of the page's products,
pretty-printed): 3.5 KB of JSON on laptops, 11 KB on books. Time and memory allocated per call; measured while other
work was running on the machine, so the times are rough.

| Page | fasthtmlparser | Nokogiri HTML4 + JSON.parse | Nokogiri HTML5 + JSON.parse |
|---|---:|---:|---:|
| laptops + JSON-LD, 41 KB | **2.66 ms**, 115 KB | 3.25 ms (1.2x), 398 KB | 4.53 ms (1.7x), 386 KB |
| books + JSON-LD, 63 KB | 3.86 ms, 167 KB | **3.10 ms** (0.8x), 383 KB | 5.66 ms (1.5x), 377 KB |

`json_ld` also repairs broken blocks, opens `"@graph"`, keeps the numbers as written and makes the items; its JSON
reader is pure Ruby (about 1 ms for the 11 KB of books, where the C extension of `JSON.parse` takes 0.05 ms), so the
more JSON a page has, the closer libxml2 + `JSON.parse` comes. It allocates less than half the memory of either.

`bundle exec ruby bench.rb 2 article` (Ruby 4.0.9, x64-mingw-ucrt, no JIT; Nokogiri 1.19.7, ruby-readability 0.7.3
with its default options; `FHP_READABILITY_PAGES` set to the test pages of a mozilla/readability clone):

Take the article of a page (parse + extract the article, its title and metadata; time, and memory allocated per call; the test pages of Mozilla Readability):

| Page | fasthtmlparser article | ruby-readability | fasthtmlparser probably_readable? |
|---|---:|---:|---:|
| Ars Technica, 54 KB | 9.85 ms, 576 KB | 9.49 ms (1.0x), 1.1 MB | 3.81 ms |
| Medium, 116 KB | 16.68 ms, 941 KB | 21.63 ms (1.3x), 3.9 MB | 7.69 ms |
| Wikipedia, 238 KB | 92.17 ms, 4.8 MB | 93.83 ms (1.0x), 13.1 MB | 10.33 ms |
| New York Times, 301 KB | 32.49 ms, 2.4 MB | 44.06 ms (1.4x), 5.0 MB | 11.35 ms |
| The Guardian, 1133 KB | 26.47 ms, 1.5 MB | 42.58 ms (1.6x), 5.4 MB | 10.91 ms |
| all 130 pages, 24 MB | 2897.86 ms, 153.5 MB | 3722.75 ms (1.3x), 524.3 MB | 663.81 ms |

How close the text of the article is to the one Readability itself gives (mean F1 of the words, 130 pages):

- fasthtmlparser article: 0.990
- ruby-readability: 0.889

ruby-readability keeps only `div` and `p` by default (no links, lists, tables or images), which is part of its lower F1.

## Development

```
bundle install
bundle exec rake test                                   # API and conformance tests
ruby tools/gen.rb ../z3l.FastHtmlParser/src/z3l.FastHtmlParser   # tag, attribute and entity tables, shortcuts
cd bench && bundle install && bundle exec ruby bench.rb # benchmarks (they load the library from ..)
```

Releases: bump `VERSION` in `lib/fasthtmlparser/version.rb`, commit, push a tag `v<version>`; `.github/workflows/publish.yml`
publishes the gem through rubygems.org trusted publishing (no API key stored).

- `lib/fasthtmlparser/parser.rb`: the scanner and the HTML5 optional-end-tag rules (port of `ParsingCore.cs`); it
  writes the tags into parallel arrays of the document
- `lib/fasthtmlparser/attrs.rb`, `decode.rb`, `text.rb`: attributes, character references, visible text and text with
  line breaks
- `lib/fasthtmlparser/html_document.rb`, `html_node.rb`, `query.rb`: search, navigation and the generated shortcuts;
  `links.rb`: href / src
- `lib/fasthtmlparser/forms.rb`: `TagAttribute`, `HtmlForm` and the fields a form submits
- `lib/fasthtmlparser/css.rb`: CSS selectors; `xpath.rb`, `xpath_compiler.rb`: XPath 1.0
- `lib/fasthtmlparser/tags.rb`, `attr.rb`, `entities.rb`: generated by `tools/gen.rb` from the C# sources
- `bench/`: benchmarks with their own Gemfile, so the library has no dependencies

## License

**Source-available.** Free for individuals and for companies with fewer than 100 people and under about USD 1 million
annual revenue, commercial use included. Larger organizations pay once: USD 1,000 for every z3l library, all versions
([commercial license](https://github.com/romanti3172/z3l.FastHtmlParser/blob/main/COMMERCIAL-LICENSE.md),
[pricing](https://fasthtmlparser.com/#pricing)).

The free part is the [PolyForm Small Business License 1.0.0](https://polyformproject.org/licenses/small-business/1.0.0)
(SPDX `PolyForm-Small-Business-1.0.0`) with additional permissions: see [LICENSE.md](LICENSE.md). It is not an
OSI open-source license.
