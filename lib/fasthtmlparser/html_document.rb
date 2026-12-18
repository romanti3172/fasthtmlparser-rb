# frozen_string_literal: true

module FastHtmlParser
  # A parsed HTML or XML page: a flat list of tags in document order. Each tag holds only positions in the source;
  # text, attributes and entities are read lazily, when they are asked for, and the values are substrings of the page.
  # Documents are read-only and can be shared between threads.
  #
  #   doc = FastHtmlParser::HtmlDocument.parse(html, "https://example.com/catalog/")
  #   doc.css("article.product_pod").each do |pod|
  #     title = pod.css_first("h3 a").attr("title")
  #     price = pod.find_by_name_class(:p, "price_color").text
  #   end
  #   doc.xpath_value("//dt[.='Price']/following-sibling::dd[1]")
  class HtmlDocument
    include Enumerable

    BOM = "\xEF\xBB\xBF".b.freeze

    # @api private The tags as parallel arrays, by index in document order: Tag key (-1 for a name that is not in
    # Tag), custom lower-case name ("" for the others), parent index (-1 at the top level), depth, the opening '<',
    # the last '>' (of the end tag when there is one), right after the opening tag and the last byte before the end
    # tag (both 0 when the tag is not closed).
    attr_reader :keys, :customs, :parents, :depths, :starts, :ends, :inner_starts, :inner_ends

    # The number of tags (comments included).
    attr_reader :size

    # Parses an HTML or XML page given as a String (UTF-8 bytes in any String encoding; a leading byte order mark is
    # skipped). With the page URL, relative links (HtmlNode#href, HtmlNode#src) are resolved against it.
    def self.parse(html, url = "")
      src = html.b
      src = src.byteslice(3, src.bytesize - 3) if src.start_with?(BOM)
      new(src.freeze, url)
    end

    # @api private Use HtmlDocument.parse.
    def initialize(source, url)
      @source = source
      @url = Chars.b(url.to_s).dup.freeze
      @keys, @customs, @parents, @depths, @starts, @ends, @inner_starts, @inner_ends = Parser.parse_tags(source)
      @size = @keys.size
      @made = Array.new(@size) # the tag objects made so far
      @css_tree = nil
      @base = nil
      @base_parsed = false
      @source_utf8 = nil
      @has_pre = nil
      @page_prefixes = nil
    end

    # @api private Whether the page has a pre, listing or plaintext, looked up once: most pages have none, and then text
    # does not look for one around each tag.
    def has_pre?
      return @has_pre unless @has_pre.nil?

      @has_pre = HtmlNode::PRE_KEYS.any? { |k| @keys.include?(k) }
    end

    # @api private What a link that is a plain path is put after to make it absolute, looked up once:
    # [the address of the site (for "/path"), of the folder of the page (for "name")], each nil when the page URL does
    # not resolve such links that way. Only for a page with a URL (base).
    def page_prefixes
      @page_prefixes ||= [page_prefix("/x"), page_prefix("x")].freeze
    end

    # @api private The page source as binary bytes.
    def source_bytes
      @source
    end

    # @api private The page URL as binary bytes.
    def url_bytes
      @url
    end

    # @api private Sibling links and positions, built by the first selector that needs them.
    def css_tree
      @css_tree ||= CssTree.new(self)
    end

    # @api private The page URL parsed once, for resolving relative links.
    def base
      unless @base_parsed
        @base = Links.absolute_url(@url)
        @base_parsed = true
      end
      @base
    end

    # The page source (UTF-8, frozen). Positions (HtmlNode#start, HtmlNode#end) are byte offsets into it:
    # source.byteslice(tag.start, tag.end - tag.start + 1).
    def source
      @source_utf8 ||= @source.dup.force_encoding(Encoding::UTF_8).freeze
    end

    # The page URL given to parse, or "".
    def url
      Chars.u(@url)
    end

    # Every tag (comments included) in document order.
    def nodes
      Array.new(@size) { |i| @made[i] ||= HtmlNode.new(self, i) }
    end

    alias length size

    # The number of tags; with an argument or a block, as Enumerable#count.
    def count(*args, &block)
      args.empty? && block.nil? ? @size : super
    end

    def empty?
      @size.zero?
    end

    # The tag at index i in document order (negative: from the end), or nil when there is none.
    def node(i)
      i += @size if i.negative?
      return nil if i.negative? || i >= @size

      @made[i] ||= HtmlNode.new(self, i)
    end

    alias [] node

    # @api private The tag at an index that exists.
    def at(i)
      @made[i] ||= HtmlNode.new(self, i)
    end

    def each
      return enum_for(:each) { @size } unless block_given?

      i = 0
      while i < @size
        yield(@made[i] ||= HtmlNode.new(self, i))
        i += 1
      end
      self
    end

    def page_prefix(link)
      resolved = Links.correct_link(link, @url, base)
      resolved.end_with?(link) ? resolved.byteslice(0, resolved.bytesize - link.bytesize).freeze : nil
    end
    private :page_prefix

    def inspect
      "#<#{self.class.name} #{@size} tags, #{@source.bytesize} bytes>"
    end

    # ----- search -----

    # The first tag in the document that matches the query, or nil.
    def find(query)
      query.find_in(self, 0, Float::INFINITY)
    end

    # All tags in the document that match the query.
    def find_all(query)
      query.find_all_in(self, 0, Float::INFINITY)
    end

    # All forms of the document (HtmlForm), in document order.
    def forms
      find_all(Forms::FORM_QUERY).map { |f| HtmlForm.new(f) }
    end

    # The whole page as Markdown (CommonMark with the GitHub tables, strikethrough and task lists): headings, lists,
    # links, images, tables, code blocks, quotes and emphasis. With a page URL links and images are absolute.
    # links: false keeps only the text of links; images: false leaves images out. See README, "Markdown".
    def markdown(links: true, images: true)
      MarkdownConverter.convert_document(self, links, images)
    end

    # The whole page made safe to put in a page (comments, posts, e-mails, scraped content): only the allowed tags,
    # attributes, URL schemes and CSS properties are kept, written anew (see SanitizeOptions and README, "Sanitizing
    # HTML"). With a page URL relative links and images are made absolute. options: a SanitizeOptions (default: the
    # defaults); keywords change single options of it for this call (link_rel: "nofollow", absolute_urls: false, ...).
    def sanitize(options = nil, **changes)
      SanitizerWriter.sanitize_document(self, SanitizeOptions.resolve(options, changes))
    end

    # The structured data of the page written as JSON-LD (<script type="application/ld+json">): the products, offers,
    # breadcrumbs, articles and organizations it describes for search engines, as a StructuredData. Blocks that are not
    # JSON are read again with the usual mistakes put right; what still fails is in StructuredData#errors. With a page
    # URL, StructuredItem#url gives absolute addresses. See README, "Structured data (JSON-LD)".
    def json_ld
      JsonLdReader.read(self)
    end

    # The main content of the page by the method of Mozilla's Readability (the reader view of Firefox): the article
    # without the menus, sidebars, comments, ads and footers around it, with its title, author, date, excerpt, site
    # and image, as a ReadableArticle; nil for a page in which no text was found. The page is not changed: the parts
    # that are not the article are marked in the tag list, and the article is written as clean HTML by the sanitizer.
    # With a page URL its links and images are absolute. See README, "Article extraction".
    def article
      ArticleExtractor.extract(self)
    end

    # A quick test of whether the page has an article to take: enough paragraphs of text that are shown and are not
    # in parts that look like sidebars or comments (Readability's isProbablyReaderable). Much faster than article:
    # use it to pass over lists, search results and other pages without an article. A paragraph counts when it has at
    # least min_content_length chars of text; the page is readable when the paragraphs give more than min_score, each
    # one the square root of its length less min_content_length.
    def probably_readable?(min_content_length: 140, min_score: 20)
      ArticleExtractor.probably_readable?(self, min_content_length, min_score)
    end

    # The tags that match a CSS selector (as querySelectorAll). Raises CssSelectorError on an invalid selector.
    def css(selector)
      CssQuery.cached(selector).all(self)
    end

    # The first tag that matches a CSS selector, or nil.
    def css_first(selector)
      CssQuery.cached(selector).first(self)
    end

    # The tags an XPath expression selects. Raises XPathError on an invalid expression or one that gives a number,
    # string or boolean (use xpath_value).
    def xpath(expression)
      XPathQuery.cached(expression).nodes(self)
    end

    # The first tag an XPath expression selects, or nil.
    def xpath_first(expression)
      xpath(expression).first
    end

    # The values an XPath expression selects: decoded attributes, text(), visible text of tags, or the result of
    # count(), string(), ... as one value.
    def xpath_values(expression)
      XPathQuery.cached(expression).values(self)
    end

    # The first value an XPath expression selects, or "".
    def xpath_value(expression)
      XPathQuery.cached(expression).value(self) || +""
    end

    # <shortcuts document>
    # Generated by tools/gen.rb; do not edit by hand.

    # Returns the first tag with the id in the document, or nil.
    def find_by_id(id)
      return nil if id.empty?

      find(Query.any.id(id))
    end

    # Returns the first tag with the name in the document, or nil.
    def find_by_name(name)
      find(Query.by(name))
    end

    # Returns the first tag with the name and the inner HTML in the document, or nil.
    def find_by_name_body(name, body)
      find(Query.by(name).body(body))
    end

    # Returns the first tag with the name and the decoded attribute value in the document, or nil.
    def find_by_name_attribute(name, attribute, value)
      find(Query.by(name).attr(attribute, value))
    end

    # Returns the first tag with the name and the class in the document, or nil.
    def find_by_name_class(name, cls)
      find(Query.by(name).has_class(cls))
    end

    # Returns the first tag with the name, the class and the inner HTML in the document, or nil.
    def find_by_name_class_body(name, cls, body)
      find(Query.by(name).has_class(cls).body(body))
    end

    # Returns the first tag with the name, and the class and visible text when they are not empty in the document, or nil.
    def find_by_name_class_text(name, cls, text)
      find(Query.opt_text(Query.opt_class(Query.by(name), cls), text))
    end

    # Returns the first tag with the name, and the id and visible text when they are not empty in the document, or nil.
    def find_by_name_id_text(name, id, text)
      find(Query.opt_text(Query.opt_id(Query.by(name), id), text))
    end

    # Returns the first tag with the name and the visible text in the document, or nil.
    def find_by_name_text(name, text)
      find(Query.by(name).text(text))
    end

    # Returns the first tag with the name and the id in the document, or nil.
    def find_by_name_id(name, id)
      find(Query.by(name).id(id))
    end

    # Returns the first tag with the name whose id starts with the prefix in the document, or nil.
    def find_by_name_id_starts_with(name, id_prefix)
      find(Query.by(name).id_starts_with(id_prefix))
    end

    # Returns the first tag with the name whose inner HTML starts with the prefix in the document, or nil.
    def find_by_name_body_starts_with(name, body_prefix)
      find(Query.by(name).body_starts_with(body_prefix))
    end

    # Returns the first tag with the name whose visible text starts with the prefix in the document, or nil.
    def find_by_name_text_starts_with(name, text_prefix)
      return nil if text_prefix.empty?

      find(Query.by(name).text_starts_with(text_prefix))
    end

    # Returns the first tag with the name and the class whose visible text starts with the prefix in the document, or nil.
    def find_by_name_class_text_starts_with(name, cls, text_prefix)
      return nil if text_prefix.empty?

      find(Query.by(name).has_class(cls).text_starts_with(text_prefix))
    end

    # Returns the first tag with the name and the itemprop in the document, or nil.
    def find_by_name_itemprop(name, itemprop)
      find(Query.by(name).attr(Attr::ITEMPROP, itemprop))
    end

    # Returns all tags with the name in the document.
    def find_all_by_name(name)
      find_all(Query.by(name))
    end

    # Returns all tags with the name and the decoded attribute value in the document.
    def find_all_by_name_attribute(name, attribute, value)
      find_all(Query.by(name).attr(attribute, value))
    end

    # Returns all tags with the name and the class in the document.
    def find_all_by_name_class(name, cls)
      find_all(Query.by(name).has_class(cls))
    end

    # Returns all tags with the name and the id in the document.
    def find_all_by_name_id(name, id)
      find_all(Query.by(name).id(id))
    end

    # Returns all tags with the name whose id starts with the prefix in the document.
    def find_all_by_name_id_starts_with(name, id_prefix)
      find_all(Query.by(name).id_starts_with(id_prefix))
    end

    # Returns all tags with the name and the itemprop in the document.
    def find_all_by_name_itemprop(name, itemprop)
      find_all(Query.by(name).attr(Attr::ITEMPROP, itemprop))
    end

    # Returns all tags with the name whose inner HTML starts with the prefix in the document.
    def find_all_by_name_body_starts_with(name, body_prefix)
      find_all(Query.by(name).body_starts_with(body_prefix))
    end
    # </shortcuts document>
  end
end
