# Changelog

Releases before this file are described in the GitHub releases and tags of the repository.

## Unreleased

Bringing the port up to z3l.FastHtmlParser 1.9 (to be released as 1.10.0 with the .NET version and the other ports).

### Added

- `HtmlNode#attributes`: every attribute of a tag in source order, as a browser reads them: names in lower case,
  values decoded, of duplicate names only the first. Each `TagAttribute` has `name`, `value`, `body` (as written) and
  `has_value?`, and works as a `[name, value]` pair (`attributes.each { |name, value| }`, `attributes.to_h`). `attrs`
  (raw names and values) stays as it was.
- Forms: `HtmlNode#form`, `HtmlDocument#forms`, `HtmlNode#forms`; `HtmlForm` has `action`, `method`, `enctype`,
  `controls` and `fields(submitter = nil)`: the `[name, value]` pairs a browser submits, by the HTML form-submission
  rules (disabled controls and fieldsets, checkboxes and radio buttons, selects, textareas, `form="id"`, the
  submitter, image buttons, CR LF line breaks), ready for `URI.encode_www_form`.
- Conformance with the .NET version for these features (`test/conformance_features_test.rb`) on 613 pages. The
  conformance tool is now in `tools/conformance` (the canonical copy from z3l.FastHtmlParser), and
  `testdata/features` holds the .NET data of all features (Markdown, Sanitize, JSON-LD and Article too, for the next
  stages).
- HTML to Markdown: `HtmlDocument#markdown`, `HtmlNode#markdown` (the tag with its content) and
  `Html.to_markdown(html)`, each with `links:` and `images:` (both true by default). CommonMark with the GitHub tables,
  strikethrough and task lists: headings, lists (nested, numbered from `start`, task lists), definition lists, quotes,
  code spans and fenced code blocks with their language, tables with `colspan` and `rowspan` (layout tables as their
  blocks), links and images (absolute with a page URL, lazy images from `data-src`), emphasis, escaping only where
  Markdown would read the text as its own. One pass over the parsed tags, linear time on any markup. Byte for byte the
  output of the .NET version on the 613 conformance pages (`test_markdown_*`), its 121 unit cases and the 14 test pages
  (`test/markdown_test.rb`); hostile markup in `test/markdown_hardening_test.rb`.
- Sanitizing untrusted HTML: `HtmlDocument#sanitize`, `HtmlNode#sanitize` and `Html.sanitize(html)`, with
  `SanitizeOptions` (the allowed tags, attributes, URL attributes, schemes and CSS properties, the tags removed with
  their content, `allow_data_attributes`, `allow_data_images`, `absolute_urls`, `link_rel`) and keywords that change
  single options for one call. Event handlers, `srcdoc`, `script`, `style`, `template`, `svg` and `math` are never
  kept; hidden schemes are found; the output is written anew and sanitizing it again changes nothing; linear time on
  any markup. Byte for byte the output of the .NET version on the 613 conformance pages with three option sets
  (`test_sanitize_*`), its unit tests and XSS vectors (`test/sanitize_test.rb`), hostile markup in
  `test/sanitize_hardening_test.rb`. The benchmark has a Sanitize section against the sanitize gem, Loofah and
  rails-html-sanitizer.
- Structured data (JSON-LD): `HtmlDocument#json_ld` and `Html.json_ld(html, url)` give a `StructuredData` with the
  items of the page's `<script type="application/ld+json">` blocks (arrays and `"@graph"` opened), `errors` for the
  blocks that cannot be read, `find`, `find_all` (any depth, without the schema.org prefix and the case) and
  `find_by_id`. `StructuredItem` has `types`, `id`, `position`, `source`, `value` (a `JsonObject`: properties in order,
  repeated ones kept, numbers as `JsonNumber` with their text), `is?`, `has?` and the getters `string`, `strings`,
  `decimal` (`BigDecimal`), `decimal_text`, `url`, `urls`, `item`, `items`, which follow `{"@id"}` references. Broken
  blocks are read again with the usual mistakes put right (raw line breaks and bad escapes in strings, trailing commas,
  comments, CDATA, several objects in one block, a block escaped as HTML). A JSON reader of the library's own takes
  exactly what System.Text.Json takes with the options of the .NET version; numbers are read as the .NET `decimal`.
  Identical to the .NET version on the 613 conformance pages (`test_json_ld_*`) and its unit tests
  (`test/json_ld_test.rb`); the benchmark has a JSON-LD section against Nokogiri + `JSON.parse`.
- Links resolved against the page: a DEL character in a link is kept (it came out as U+F77F), and escaped bytes of
  U+FFFD, C1 controls and private-use characters stay escaped, as `System.Uri` writes them; the other escaped
  characters of a run are decoded one by one.
- The benchmark has a Markdown section against reverse_markdown (`bench.rb [seconds] [sections]`; Oga is loaded only
  for the parse and scrape sections).

### Fixed

- `href` and `src` resolve links as .NET's `System.Uri` does in three more cases: the chars of a path are kept as
  written when one of them needs escaping (`"a b(c)"` gave `"a b%28c%29"`), a link with a control char (a tab, a line
  break written as `&#10;`) is resolved instead of returned as written, and so is a relative link whose first segment
  has a `:` (`"1a:b"`, `"a b:c"`).
- `href` and `src` of a link with an empty fragment (`"#"`, `"a#"`) keep the empty `#`, as `System.Uri` does; the
  fragment of the page was put in its place.
