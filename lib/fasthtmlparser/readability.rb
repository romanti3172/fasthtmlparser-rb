# frozen_string_literal: true

module FastHtmlParser
  # The main content of a page, as HtmlDocument#article found it: the text of the article without the menus, sidebars,
  # comments, ads and footers around it, and what the page says about it (title, author, date, site, image).
  #
  #   article = FastHtmlParser.parse(html, url).article
  #   if article
  #     puts article.title
  #     puts article.markdown # the article for a language model
  #   end
  #
  # Port of ReadableArticle.cs from z3l.FastHtmlParser.
  class ReadableArticle
    # The title: from the page's metadata (JSON-LD, Open Graph, Twitter, Dublin Core), otherwise its <title> without
    # the site name, or its only <h1>. nil when the page has none.
    attr_reader :title
    # The author: from the metadata, otherwise from a byline in the page ("By John Smith"). nil when not found.
    attr_reader :byline
    # A short description: from the metadata, otherwise the first paragraph of the article.
    attr_reader :excerpt
    # The name of the site (og:site_name, the publisher in JSON-LD). nil when not found.
    attr_reader :site_name
    # The publication time as the page gives it (datePublished, article:published_time), usually ISO 8601
    # (Time.iso8601 reads it). nil when not found.
    attr_reader :published_time
    # The main image (og:image, twitter:image, the image in JSON-LD), absolute when the page has a URL. nil when not
    # found.
    attr_reader :image
    # The language of the page (<html lang>). nil when not given.
    attr_reader :language
    # The article as clean HTML: paragraphs, headings, lists, tables, links, images, quotes and code, without
    # scripts, styles, classes, ids, forms and the parts that are not the article. Links and images are absolute when
    # the page has a URL. It is safe to show: it is written by the sanitizer (HtmlDocument#sanitize).
    attr_reader :content

    # @api private
    def initialize(content, page_url, title: nil, byline: nil, excerpt: nil, site_name: nil, published_time: nil,
                   image: nil, language: nil)
      @content = content.freeze
      @page_url = page_url
      @title = title&.freeze
      @byline = byline&.freeze
      @excerpt = excerpt&.freeze
      @site_name = site_name&.freeze
      @published_time = published_time&.freeze
      @image = image&.freeze
      @language = language&.freeze
      @text_content = nil
      @markdown = nil
    end

    # The text of the article, with its paragraphs and lines (as HtmlNode#text_line_breaks).
    def text_content
      @text_content ||= Html.to_text_line_breaks(@content).freeze
    end

    # The article as Markdown: headings, lists, links, images, tables, code blocks and quotes.
    def markdown
      @markdown ||= (HtmlDocument.parse(@content, @page_url || "").markdown || +"").freeze
    end

    # The length of text_content in UTF-16 code units, as .NET counts (the same as text_content.length unless the
    # text has chars outside the Basic Multilingual Plane, such as emoji). Lines end with "\n" here; .NET on Windows
    # ends them with "\r\n" and counts two chars for each.
    def length
      Chars.utf16_length(text_content.b)
    end

    def to_s
      @content
    end

    def inspect
      "#<#{self.class.name} title=#{@title.inspect} length=#{length}>"
    end
  end

  # @api private Finds the main content of a page by the method of Mozilla's Readability (the reader view of
  # Firefox), on the tag list as the parser recorded it: nothing is removed or moved, what Readability removes is
  # marked. Port of ArticleExtractor.cs and ArticleExtractor.Metadata.cs from z3l.FastHtmlParser.
  #
  # 1. Scripts, styles, forms controls, menus, hidden elements and, by their class and id, the parts that are
  #    unlikely to be content (sidebars, comments, footers, ads) are marked as left out.
  # 2. The text of every element is counted once, in one pass: its length, commas and the text of its links.
  # 3. Each paragraph (p, pre, td, a div with no blocks in it, the loose text of a div) of 25 chars and more gives
  #    points to its parent, half of them to the grandparent and less to the next three ancestors; an ancestor starts
  #    with points for its tag and its class and id. The points of an element are lowered by the share of link text.
  # 4. The element with most points, moved up the tree where its ancestors are as good, is the article, together
  #    with those of its siblings that are good enough.
  # 5. In the article, the parts that look like lists of links, forms, share buttons or ads are left out, and the
  #    rest is written by the sanitizer with the attributes of content only.
  # 6. When the article has less than 500 chars of text, it is looked for again with fewer rules, and the longest one
  #    is taken.
  #
  # Inside, strings are binary UTF-8 and positions byte offsets; lengths are counted in UTF-16 code units, as .NET
  # counts them, so that every threshold falls where it falls there.
  class ArticleExtractor
    K = TagNames::KEYS
    NAMES = TagNames::NAMES
    FLAGS = Parser::FLAGS
    F_VOID = Parser::F_VOID

    FLAG_STRIP_UNLIKELYS = 1
    FLAG_WEIGHT_CLASSES = 2
    FLAG_CLEAN_CONDITIONALLY = 4
    CHAR_THRESHOLD = 500
    TOP_CANDIDATES = 5

    # A byline, a title heading, an ad label are short: an element with more markup than this is none of them, and
    # its text is not read (on deeply nested markup reading it for every element would take quadratic time).
    SHORT_ELEMENT_CHARS = 4096

    # _attributes
    HIDDEN = 1
    UNLIKELY_ROLE = 2
    AUTHOR_MARK = 4
    HASH_LINK = 8
    PRESENTATION = 16
    ITEMPROP_NAME = 32
    MODAL_DIALOG = 64
    # _table_hints
    NOT_DATA_TABLE = 1
    HAS_SUMMARY = 2
    # _ancestors
    IN_TABLE = 1
    IN_CODE = 2
    IN_FIGURE = 4

    HTML = K["html"]
    HEAD = K["head"]
    BODY = K["body"]
    TITLE = K["title"]
    META = K["meta"]
    P = K["p"]
    PRE = K["pre"]
    ARTICLE = K["article"]
    DIV = K["div"]
    BR = K["br"]
    LI = K["li"]
    A = K["a"]
    TABLE = K["table"]
    CODE = K["code"]
    FIGURE = K["figure"]
    H1 = K["h1"]
    H2 = K["h2"]
    H6 = K["h6"]
    TD = K["td"]
    TH = K["th"]
    TR = K["tr"]
    IMG = K["img"]
    UL = K["ul"]
    OL = K["ol"]
    SECTION = K["section"]
    INPUT = K["input"]
    SELECT = K["select"]
    TEXTAREA = K["textarea"]
    BUTTON = K["button"]
    IFRAME = K["iframe"]
    OBJECT = K["object"]
    EMBED = K["embed"]
    CAPTION = K["caption"]
    ASIDE = K["aside"]
    FOOTER = K["footer"]
    FORM = K["form"]
    FIELDSET = K["fieldset"]
    SCRIPT = K["script"]
    STYLE = K["style"]
    NOSCRIPT = K["noscript"]
    TEMPLATE = K["template"]
    COMMENT = K["!--"]
    DOCTYPE = K["!doctype"]
    XML_DECLARATION = K["?xml"]

    def self.flags(*names)
      f = Array.new(NAMES.size, false)
      names.each { |n| f[K.fetch(n)] = true }
      f.freeze
    end
    private_class_method :flags

    REMOVED_TAGS = flags(*%w[script style noscript template title meta link base svg iframe object embed applet canvas
                             audio video button select textarea input option optgroup datalist dialog frameset frame
                             noembed noframes param source track map area])

    # The tags whose presence makes a div a container rather than a paragraph (Readability's DIV_TO_P_ELEMS).
    DIV_TO_P_TAGS = flags(*%w[blockquote dl div img ol p pre table ul])

    # The tags that end a run of loose text in a div.
    BLOCK_TAGS = flags(*%w[address article aside blockquote details dialog dd div dl dt fieldset figcaption figure
                           footer form h1 h2 h3 h4 h5 h6 header hgroup hr li main nav ol p pre section table ul tr td th
                           tbody thead tfoot caption img body html])

    # Readability's "textish" tags of _getTextDensity: span, li, td and DIV_TO_P_ELEMS.
    TEXTISH_TAGS = flags(*%w[span li td blockquote dl div img ol p pre table ul])

    DATA_HINT_TAGS = flags(*%w[thead tfoot colgroup col th])

    # The tags of an article that keep their name; another one taken whole (a td, a form, a span) is written as a div.
    COMMON_TAGS = flags(*%w[div article section p ol ul pre blockquote table figure main h1 h2 h3 h4 h5 h6 body html])

    INITIAL_SCORES = Array.new(NAMES.size, 0)
    INITIAL_SCORES[DIV] = 5
    %w[pre td blockquote].each { |n| INITIAL_SCORES[K[n]] = 3 }
    %w[address ol ul dl dd dt li form].each { |n| INITIAL_SCORES[K[n]] = -3 }
    %w[h1 h2 h3 h4 h5 h6 th].each { |n| INITIAL_SCORES[K[n]] = -5 }
    INITIAL_SCORES.freeze

    # the attributes read_attributes reads, by the length of the name: the first letters (in lower case)
    NAME_STARTS = Array.new(12)
    %w[class style id hidden aria-hidden role href aria-modal summary datatable rel itemprop].each do |n|
      (NAME_STARTS[n.size] ||= []) << n.getbyte(0)
    end
    NAME_STARTS.freeze

    UNLIKELY_ROLES = %w[menu menubar complementary navigation alert alertdialog dialog].freeze

    # What the article keeps: the tags and attributes of content, no classes, ids or styles.
    CONTENT_OPTIONS = SanitizeOptions.new(
      # the text of a formula stays, as text
      removed_with_content: SanitizeOptions::DEFAULT_REMOVED_WITH_CONTENT - ["math"],
      allowed_tags: %w[a abbr address article b bdi bdo big blockquote br caption center cite code col colgroup data dd
                       del details dfn div dl dt em figcaption figure h1 h2 h3 h4 h5 h6 header hr i img ins kbd li main
                       mark ol p picture pre q rp rt ruby s samp section small source span strike strong sub summary
                       sup table tbody td tfoot th thead time tr tt u ul var wbr],
      allowed_attributes: %w[abbr alt cite colspan datetime dir headers height href lang open reversed rowspan scope
                             sizes span src srcset start title type value width]
    ).freeze

    # ----- Readability's patterns -----

    WS = "[\\t-\\r \\u0085\\u00A0\\u1680\\u2000-\\u200A\\u2028\\u2029\\u202F\\u205F\\u3000]" # .NET \s
    WORD = "[\\p{L}\\p{Mn}\\p{Nd}\\p{Pc}]" # .NET \w
    BOUNDARY_WORD = "[\\p{L}\\p{Mn}\\p{Nd}\\p{Pc}\\u200C\\u200D]" # what .NET's \b sees as a word char

    UNLIKELY = /-ad-|ai2html|banner|breadcrumbs|combx|comment|community|cover-wrap|disqus|extra|footer|gdpr|header|legends|menu|related|remark|replies|rss|shoutbox|sidebar|skyscraper|social|sponsor|supplemental|ad-break|agegate|pagination|pager|popup|yom-remote/in
    MAYBE_CANDIDATE = /and|article|body|column|content|main|mathjax|shadow/in
    POSITIVE = /article|body|content|entry|hentry|h-entry|main|page|pagination|post|text|blog|story/in
    NEGATIVE = /-ad-|hidden|\Ahid\Z| hid\Z| hid |\Ahid |banner|combx|comment|com-|contact|footer|gdpr|masthead|media|meta|outbrain|promo|related|scroll|share|shoutbox|sidebar|skyscraper|sponsor|shopping|tags|widget/in
    BYLINE = /byline|author|dateline|writtenby|p-author/in
    SHARE = Regexp.new("(?:(?<!#{BOUNDARY_WORD})|_)(?:share|sharedaddy)(?:(?!#{BOUNDARY_WORD})|_)", Regexp::IGNORECASE)
    HIDDEN_STYLE = Regexp.new("display#{Chars::UNICODE_SPACE}*:#{Chars::UNICODE_SPACE}*none|" \
                              "visibility#{Chars::UNICODE_SPACE}*:#{Chars::UNICODE_SPACE}*hidden".b,
                              Regexp::IGNORECASE | Regexp::NOENCODING)
    VIDEOS = %r{//(www\.)?((dailymotion|youtube|youtube-nocookie|player\.vimeo|v\.qq|bilibili|live.bilibili)\.com|(archive|upload\.wikimedia)\.org|player\.twitch\.tv)}in
    AD_WORDS = /\A(ad(vertising|vertisement)?|pub(licité)?|werb(ung)?|广告|Реклама|Anuncio)\z/i
    LOADING_WORDS = /\A((loading|正在加载|Загрузка|chargement|cargando)(…|\.\.\.)?)\z/i
    NOT_WORDS = Regexp.new("[^#{WORD[1..]}+")

    OTHER_COMMAS = /\xD8\x8C|\xEF\xB9\x90|\xEF\xB8[\x90\x91]|\xE2\xB9\x81|\xE2\xB8[\xB4\xB2]|\xEF\xBC\x8C/n
    COMMA_POINTS = [0x2c, 0x60c, 0xfe50, 0xfe10, 0xfe11, 0x2e41, 0x2e34, 0x2e32, 0xff0c].freeze
    MARKUP_OR_REF = /[<&]/n
    ASCII_SPACES = /[\t-\r ]*/n
    SPACE_RUNS = Chars::SPACE_RUNS
    SPACE_BYTE = Chars::SPACE_BYTE
    LEADING_SPACE = Regexp.new("\\A#{Chars::UNICODE_SPACE}+".b, Regexp::NOENCODING)
    TRAILING_SPACE = Regexp.new("#{Chars::UNICODE_SPACE}+\\z".b, Regexp::NOENCODING)
    CONTINUATION = Chars::CONTINUATION_BYTES
    UNICODE_SPACE_CODES = [0x85, 0xa0, 0x1680, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000].freeze

    # What is counted of an element: its text, commas, links, the tags in it.
    class Stats
      attr_accessor :own, :text, :commas, :link, :inline_text, :inline_commas, :p, :img, :li, :input, :embed, :tr,
                    :td, :th, :tables, :heading_text, :list_text, :textish_text, :words, :all_words, :elements,
                    :max_cells, :block_inside, :any_block, :data_hints, :video, :data_table_inside

      def initialize
        @own = @text = @commas = @link = @inline_text = @inline_commas = 0
        @p = @img = @li = @input = @embed = @tr = @td = @th = @tables = 0
        @heading_text = @list_text = @textish_text = @words = @all_words = @elements = @max_cells = 0
        @block_inside = @any_block = @data_hints = @video = @data_table_inside = false
      end

      # the counts of a gap of text owned by this element
      def add_gap(length, words, commas)
        @own += length
        @words += words
        @commas += commas
        @inline_commas += commas
      end
    end

    Attempt = Struct.new(:content, :text_length, :byline)

    def self.extract(doc)
      return nil if doc.size.zero?

      new(doc).run
    end

    # Readability's isProbablyReaderable: enough shown paragraphs of text outside the parts that look like sidebars.
    def self.probably_readable?(doc, min_content_length, min_score)
      keys = doc.keys
      parents = doc.parents
      count = doc.size
      with_br = {}
      count.times do |i|
        next unless keys[i] == BR

        parent = parents[i]
        with_br[parent] = true if parent >= 0 && keys[parent] == DIV
      end

      src = doc.source_bytes
      score = 0.0
      # The text of each candidate is read from its own markup: paragraphs nested in each other would read the same
      # text again and again. Past this many chars read the page counts as not readable.
      budget = 4 * Chars.utf16_length(src) + 65_536
      counter = TextCounter.new(doc)
      count.times do |i|
        key = keys[i]
        next unless key == P || key == PRE || key == ARTICLE || with_br[i]

        tag = doc.at(i)
        next if attribute?(src, doc, i, "hidden")
        if Chars.trim_space(Attrs.attr_value(tag, "aria-hidden")).casecmp?("true") &&
           !Attrs.attr_value(tag, "class").include?("fallback-image")
          next
        end
        next if HIDDEN_STYLE.match?(Attrs.attr_value(tag, "style"))

        match = Attrs.attr_value(tag, "class") + " " + Attrs.attr_value(tag, "id")
        next if UNLIKELY.match?(match) && !MAYBE_CANDIDATE.match?(match)

        if key == P
          in_item = false
          a = parents[i]
          while a >= 0 && !in_item
            in_item = keys[a] == LI
            a = parents[a]
          end
          next if in_item
        end

        # textContent.trim(): the whitespace inside counts
        budget -= counter.span_chars(i)
        return false if budget.negative?

        length = counter.raw_text_length(i)
        next if length < min_content_length

        score += Math.sqrt(length - min_content_length)
        return true if score > min_score
      end
      false
    end

    def self.open_end(doc, i)
      inner_start = doc.inner_starts[i]
      inner_start > 0 && doc.inner_ends[i] > 0 ? inner_start - 1 : doc.ends[i]
    end

    def self.attribute?(src, doc, i, name)
      return false if doc.keys[i] == COMMENT

      scanner = AttrScanner.at(src, doc.starts[i], open_end(doc, i))
      while scanner.next?
        return true if scanner.name.casecmp?(name)
      end
      false
    end

    def self.decode(raw)
      Decode.needs_decoding?(raw) ? Decode.decode(raw, true) : raw
    end

    # UTF-8 for the Unicode patterns: invalid bytes become U+FFFD, as .NET reads them.
    def self.u8(s)
      s = Chars.scrub(s)
      s.encoding == Encoding::UTF_8 ? s : s.dup.force_encoding(Encoding::UTF_8)
    end

    # Counts text as the DOM's textContent gives it: every char, whitespace too, a character reference as one.
    class TextCounter
      def initialize(doc)
        @doc = doc
        @src = doc.source_bytes
        @keys = doc.keys
        @starts = doc.starts
        @ends = doc.ends
        @inner_starts = doc.inner_starts
        @inner_ends = doc.inner_ends
        @count = doc.size
        @customs = doc.customs
      end

      # The length of the markup of an element less one, in UTF-16 code units (.NET's node.End - node.Start).
      def span_chars(i)
        s = @starts[i]
        e = @ends[i]
        e = @src.bytesize - 1 if e >= @src.bytesize
        return e - s if e - s < 0

        part = @src.byteslice(s, e - s + 1)
        Chars.utf16_length(part) - 1
      end

      # Whether the markup of the element is at most `limit` chars (UTF-16 code units) long, as End - Start.
      def short?(i, limit)
        bytes = @ends[i] - @starts[i]
        return true if bytes <= limit
        return false if bytes > 3 * (limit + 1)

        span_chars(i) <= limit
      end

      def element?(i)
        key = @keys[i]
        if key >= 0
          key != COMMENT && key != DOCTYPE && key != XML_DECLARATION
        else
          custom = @customs[i]
          !custom.nil? && !custom.empty? && custom.getbyte(0) != 33 && custom.getbyte(0) != 63
        end
      end

      # The length of the text of an element as the DOM's textContent.trim() gives it: every char counts, whitespace
      # too, a character reference as one; scripts, styles and comments give nothing.
      def raw_text_length(index)
        inner_start = @inner_starts[index]
        inner_end = @inner_ends[index]
        return 0 if inner_start <= 0 || inner_end <= 0

        src = @src
        end_ = [inner_end + 1, src.bytesize].min
        @n = 0
        @first = -1
        @last = 0
        pos = inner_start
        count = @count
        k = index + 1
        while k < count
          child_start = @starts[k]
          break if child_start >= end_

          raw_count(src.byteslice(pos, child_start - pos)) if child_start > pos
          key = @keys[k]
          hidden = !element?(k) || key == SCRIPT || key == STYLE || key == NOSCRIPT || key == TEMPLATE
          if hidden
            child_end = @ends[k]
            pos = child_end + 1 if pos < child_end + 1
            k += 1 while k + 1 < count && @starts[k + 1] <= child_end
          else
            is = @inner_starts[k]
            next_pos = is > 0 && @inner_ends[k] > 0 ? is : @ends[k] + 1
            pos = next_pos if pos < next_pos
          end
          k += 1
        end
        raw_count(src.byteslice(pos, end_ - pos)) if end_ > pos
        @first.negative? ? 0 : @last - @first
      end

      private

      def raw_count(text)
        size = text.bytesize
        i = 0
        while i < size
          j = text.index(MARKUP_OR_REF, i) || size
          raw_plain(text.byteslice(i, j - i)) if j > i
          break if j >= size

          if text.getbyte(j) == 60
            nxt = text.getbyte(j + 1)
            if nxt && (Chars.alpha_byte?(nxt) || nxt == 47 || nxt == 33 || nxt == 63)
              close = text.index(">", j + 1)
              return if close.nil?

              i = close + 1
              next
            end
            raw_char(false)
            i = j + 1
          else
            decoded, consumed = Decode.decode_reference(text, j + 1)
            if decoded.nil?
              raw_char(false)
              i = j + 1
            else
              raw_char(ArticleExtractor.space_code?(Chars.code_point(decoded)))
              i = j + 1 + consumed
            end
          end
        end
      end

      def raw_char(space)
        unless space
          @first = @n if @first.negative?
          @last = @n + 1
        end
        @n += 1
      end

      def raw_plain(seg)
        ascii = seg.ascii_only?
        units = ascii ? seg.bytesize : Chars.utf16_length(seg)
        lead = (m = LEADING_SPACE.match(seg)) ? ArticleExtractor.chars_of(m[0]) : 0
        if lead < units
          trail = (m = TRAILING_SPACE.match(seg)) ? ArticleExtractor.chars_of(m[0]) : 0
          @first = @n + lead if @first.negative?
          @last = @n + units - trail
        end
        @n += units
      end
    end

    # The number of chars of whitespace (each one UTF-16 code unit).
    def self.chars_of(ws)
      ws.ascii_only? ? ws.bytesize : ws.bytesize - ws.count(CONTINUATION)
    end

    def self.space_code?(cp)
      (cp >= 9 && cp <= 13) || cp == 32 || (cp >= 0x2000 && cp <= 0x200a) || UNICODE_SPACE_CODES.include?(cp)
    end

    def initialize(doc)
      @doc = doc
      @src = doc.source_bytes
      @keys = doc.keys
      @parents = doc.parents
      @starts = doc.starts
      @ends = doc.ends
      @inner_starts = doc.inner_starts
      @inner_ends = doc.inner_ends
      @count = doc.size
      @counter = TextCounter.new(doc)
      @class = Array.new(@count)
      @id = Array.new(@count)
      @attributes = Array.new(@count, 0)
      @ancestors = Array.new(@count, 0)
      @table_hints = Array.new(@count, 0)
      @metadata = nil
      @data_tables = nil
      @page_byline = nil # the byline found in the page by the first attempt that found one
      @article_title = :unknown
      read_attributes
    end

    def run
      @metadata = read_metadata
      title = @metadata[:title] || article_title

      best = nil
      flags = FLAG_STRIP_UNLIKELYS | FLAG_WEIGHT_CLASSES | FLAG_CLEAN_CONDITIONALLY
      loop do
        attempt = grab(flags, title)
        best = attempt if best.nil? || attempt.text_length > best.text_length
        break if attempt.text_length >= CHAR_THRESHOLD

        if flags & FLAG_STRIP_UNLIKELYS != 0
          flags &= ~FLAG_STRIP_UNLIKELYS
        elsif flags & FLAG_WEIGHT_CLASSES != 0
          flags &= ~FLAG_WEIGHT_CLASSES
        elsif flags & FLAG_CLEAN_CONDITIONALLY != 0
          flags &= ~FLAG_CLEAN_CONDITIONALLY
        else
          break
        end
      end

      return nil if best.text_length.zero?

      excerpt = @metadata[:excerpt]
      if excerpt.nil? || Chars.trim_space(excerpt).empty?
        content_doc = HtmlDocument.parse(best.content)
        first_p = content_doc.keys.index(P)
        excerpt = first_p ? content_doc.at(first_p).text_bytes : nil
      end

      url = @doc.url_bytes
      ReadableArticle.new(
        best.content, url.empty? ? nil : Chars.u(url.dup),
        title: null_if_empty(title),
        byline: null_if_empty(@metadata[:byline] || @page_byline),
        excerpt: null_if_empty(excerpt),
        site_name: null_if_empty(@metadata[:site_name]),
        published_time: null_if_empty(@metadata[:published_time]),
        image: null_if_empty(@metadata[:image]),
        language: null_if_empty(language)
      )
    end

    private

    def grab(flags, title)
      excluded, byline = exclude(flags, title)
      stats = count_text(excluded)

      top, score, initialized = top_candidate(flags, stats)
      siblings = top >= 0 ? siblings(top, stats, score, initialized) : fallback(stats)

      clean = clean(flags, excluded, stats)

      @policy ||= SanitizerPolicy.new(CONTENT_OPTIONS).tap { |p| p.lazy_images = true }
      capacity = 0
      siblings.each { |s| capacity += @ends[s] - @starts[s] + 1 }

      # Readability's renames: a div with no blocks in it is a paragraph, an h1 in the article an h2, and a part of the
      # article that is not a common block (a td, a form, a span) a div.
      renames = Array.new(@count)
      @count.times do |i|
        s = stats[i]
        next if s.nil?

        key = @keys[i]
        if key == DIV && !s.any_block
          renames[i] = "p"
        elsif key == H1
          renames[i] = "h2"
        end
      end
      siblings.each do |s|
        key = @keys[s]
        renames[s] = "div" unless key >= 0 && COMMON_TAGS[key]
      end

      writer = SanitizerWriter.new(@doc, @policy, capacity / 2)
      siblings.each do |s|
        next if clean[s]

        writer.write(s, @starts[s], @ends[s], clean, renames)
      end
      content = writer.result
      text_length = content.empty? ? 0 : Chars.utf16_length(Text.clear_tags(content.b))
      Attempt.new(content, text_length, byline)
    end

    # ----- the attributes -----

    def read_attributes
      src = @src
      keys = @keys
      ss = StringScanner.new(src)
      @count.times do |i|
        parent = @parents[i]
        inherited = parent >= 0 ? @ancestors[parent] : 0
        pk = parent >= 0 ? keys[parent] : -1
        inherited |= IN_TABLE if pk == TABLE
        inherited |= IN_CODE if pk == CODE || pk == PRE
        inherited |= IN_FIGURE if pk == FIGURE
        @ancestors[i] = inherited

        next unless @counter.element?(i)

        scanner = AttrScanner.at(src, @starts[i], ArticleExtractor.open_end(@doc, i), ss)
        flags = 0
        modal = false
        dialog = false
        while scanner.next?
          # only the names read here are taken from the source: by length and first letter
          length = scanner.name_length
          next unless length < 12 && NAME_STARTS[length]&.include?(src.getbyte(scanner.name_start) | 0x20)

          name = scanner.name
          value = scanner.raw_value
          case length
          when 5
            if name.casecmp?("class")
              @class[i] ||= ArticleExtractor.decode(value)
            elsif name.casecmp?("style")
              flags |= HIDDEN if HIDDEN_STYLE.match?(ArticleExtractor.decode(value))
            end
          when 2
            @id[i] ||= ArticleExtractor.decode(value) if name.casecmp?("id")
          when 6
            flags |= HIDDEN if name.casecmp?("hidden")
          when 11
            flags |= HIDDEN if name.casecmp?("aria-hidden") && Chars.trim_space(value).casecmp?("true")
          when 4
            if name.casecmp?("role")
              role = Chars.trim_space(value)
              flags |= UNLIKELY_ROLE if UNLIKELY_ROLES.any? { |r| role.casecmp?(r) }
              flags |= PRESENTATION if role.casecmp?("presentation")
              dialog = true if role.casecmp?("dialog")
            elsif name.casecmp?("href")
              flags |= HASH_LINK if Chars.trim_space(value).start_with?("#")
            end
          when 10
            modal = Chars.trim_space(value).casecmp?("true") if name.casecmp?("aria-modal")
          when 7
            if name.casecmp?("summary")
              @table_hints[i] |= HAS_SUMMARY unless Chars.trim_space(value).empty?
            end
          when 9
            if name.casecmp?("datatable")
              @table_hints[i] |= NOT_DATA_TABLE if Chars.trim_space(value) == "0"
            end
          when 3
            flags |= AUTHOR_MARK if name.casecmp?("rel") && Chars.trim_space(value).casecmp?("author")
          when 8
            if name.casecmp?("itemprop")
              flags |= AUTHOR_MARK if Chars.index_fold(value, "author", 0, value.bytesize) >= 0
              flags |= ITEMPROP_NAME if Chars.index_fold(value, "name", 0, value.bytesize) >= 0
            end
          end
        end
        flags |= MODAL_DIALOG if modal && dialog
        @attributes[i] = flags
      end
    end

    def match_string(i)
      c = @class[i]
      id = @id[i]
      if c.nil?
        id || "".b
      else
        id.nil? ? c : "#{c} #{id}".b
      end
    end

    def class_weight(i, flags)
      return 0 if flags & FLAG_WEIGHT_CLASSES == 0

      weight = 0
      c = @class[i]
      if c && !c.empty?
        weight -= 25 if NEGATIVE.match?(c)
        weight += 25 if POSITIVE.match?(c)
      end
      id = @id[i]
      if id && !id.empty?
        weight -= 25 if NEGATIVE.match?(id)
        weight += 25 if POSITIVE.match?(id)
      end
      weight
    end

    # ----- what is left out -----

    # [the tags left out of this attempt, with what is inside them; the byline found in the page, if it is used]
    def exclude(flags, title)
      excluded = Array.new(@count, false)
      strip = flags & FLAG_STRIP_UNLIKELYS != 0
      look_for_byline = @metadata[:byline].nil? && @page_byline.nil?
      look_for_title = !title.nil? && !title.empty?
      byline = nil
      keys = @keys
      parents = @parents
      attributes = @attributes

      i = 0
      count = @count
      while i < count
        parent = parents[i]
        if (parent >= 0 && excluded[parent]) || !@counter.element?(i)
          excluded[i] = true
          i += 1
          next
        end

        key = keys[i]
        if (key >= 0 && REMOVED_TAGS[key]) || attributes[i] & HIDDEN != 0 || attributes[i] & MODAL_DIALOG != 0
          excluded[i] = true
          i += 1
          next
        end
        if key == HTML || key == HEAD
          i += 1
          next
        end

        if look_for_byline && @counter.short?(i, SHORT_ELEMENT_CHARS) &&
           (attributes[i] & AUTHOR_MARK != 0 || ((@class[i] || @id[i]) && BYLINE.match?(match_string(i))))
          # Readability measures textContent with its whitespace, only trimmed: a block laid out over many indented
          # lines is no byline
          raw_length = @counter.raw_text_length(i)
          text = raw_length > 0 && raw_length < 100 ? @doc.at(i).text_bytes : nil
          if text && !text.empty?
            # a part of it marked as the name is the more exact byline
            end_ = @ends[i]
            k = i + 1
            while k < count && @starts[k] <= end_
              if attributes[k] & ITEMPROP_NAME != 0
                item_name = @doc.at(k).text_bytes
                unless item_name.empty?
                  text = item_name
                  break
                end
              end
              k += 1
            end
            byline = text
            @page_byline = text # found once: Readability keeps it for the next attempts
            look_for_byline = false
            excluded[i] = true
            i += 1
            next
          end
        end

        if look_for_title && (key == H1 || key == H2) && @counter.short?(i, SHORT_ELEMENT_CHARS)
          heading = @doc.at(i).text_bytes
          if !heading.empty? && ArticleExtractor.text_similarity(title, heading) > 0.75
            look_for_title = false
            excluded[i] = true
            i += 1
            next
          end
        end

        if strip && key != BODY
          if attributes[i] & UNLIKELY_ROLE != 0
            excluded[i] = true
            i += 1
            next
          end

          if key != A && @ancestors[i] & (IN_TABLE | IN_CODE) == 0 && (@class[i] || @id[i])
            match = match_string(i)
            if UNLIKELY.match?(match) && !MAYBE_CANDIDATE.match?(match)
              excluded[i] = true
              i += 1
              next
            end
          end
        end
        i += 1
      end
      [excluded, byline]
    end

    # ----- the text -----

    # The text of every element that is not left out, counted in one pass: each piece of text between two tags
    # belongs to the innermost element open there, and then to all its ancestors. nil for the elements the pass does
    # not reach (left out, or inside a left-out one).
    def count_text(excluded)
      stats = Array.new(@count)
      stack = []
      pos = 0
      keys = @keys
      starts = @starts
      ends = @ends
      inner_starts = @inner_starts
      inner_ends = @inner_ends
      count = @count

      i = 0
      while i < count
        tag_start = starts[i]

        while !stack.empty? && ends[stack[-1]] < tag_start
          open = stack.pop
          gap(pos, inner_ends[open] + 1, stats[open])
          pos = ends[open] + 1 if pos < ends[open] + 1
        end
        gap(pos, tag_start, stats[stack[-1]]) unless stack.empty?

        container = inner_starts[i] > 0 && inner_ends[i] > 0
        pos = container ? inner_starts[i] : ends[i] + 1
        key = keys[i]

        if excluded[i]
          if !stack.empty? && key >= 0 && @counter.element?(i)
            owner = stats[stack[-1]]
            if key == INPUT || key == SELECT || key == TEXTAREA || key == BUTTON
              owner.input += 1
            elsif key == IFRAME || key == OBJECT || key == EMBED
              if video?(i)
                owner.video = true
              else
                owner.embed += 1
              end
            end
          end

          node_end = ends[i]
          pos = node_end + 1 if pos < node_end + 1
          i += 1 while i + 1 < count && starts[i + 1] <= node_end
          i += 1
          next
        end

        stats[i] = Stats.new
        stack.push(i) if container && !(key >= 0 && FLAGS[key] & F_VOID != 0)
        i += 1
      end

      until stack.empty?
        open = stack.pop
        gap(pos, inner_ends[open] + 1, stats[open])
        pos = ends[open] + 1 if pos < ends[open] + 1
      end

      # From the last tag to the first: every element is done before its parent.
      (count - 1).downto(0) do |j|
        s = stats[j]
        next if s.nil?

        key = keys[j]
        s.text += s.own
        s.inline_text += s.own
        s.all_words += s.words
        s.link = @attributes[j] & HASH_LINK != 0 ? (s.text * 0.3).to_i : s.text if key == A

        parent = @parents[j]
        next if parent.negative?

        p = stats[parent]
        next if p.nil?

        known = key >= 0
        p.text += s.text
        p.all_words += s.all_words
        p.commas += s.commas
        p.link += s.link
        p.p += s.p + (key == P ? 1 : 0)
        p.img += s.img + (key == IMG ? 1 : 0)
        p.li += s.li + (key == LI ? 1 : 0)
        p.input += s.input
        p.embed += s.embed
        p.tr += s.tr + (key == TR ? 1 : 0)
        p.td += s.td + (key == TD ? 1 : 0)
        p.th += s.th + (key == TH ? 1 : 0)
        p.tables += s.tables + (key == TABLE ? 1 : 0)
        p.data_hints = true if s.data_hints || (known && DATA_HINT_TAGS[key]) || (key == CAPTION && s.text > 0)
        p.heading_text += s.heading_text + (key >= H1 && key <= H6 ? s.text : 0)
        p.list_text += key == UL || key == OL ? s.text : s.list_text
        p.textish_text += s.textish_text + (known && TEXTISH_TAGS[key] ? s.text : 0)
        p.video = true if s.video
        p.elements += 1
        cells = key == TR ? s.td + s.th : s.max_cells
        p.max_cells = cells if cells > p.max_cells
        p.data_table_inside = true if s.data_table_inside || (key == TABLE && data_table?(j, s))

        block = known && BLOCK_TAGS[key]
        p.block_inside = true if s.block_inside || (known && DIV_TO_P_TAGS[key])
        p.any_block = true if s.any_block || (known && (BLOCK_TAGS[key] || DIV_TO_P_TAGS[key]))
        unless block
          p.inline_text += s.inline_text
          p.inline_commas += s.inline_commas
        end
      end
      stats
    end

    # Counts the text of source[from, to): whitespace runs as one char, a character reference as one.
    def gap(from, to, owner)
      size = @src.bytesize
      to = size if to > size
      return if to <= from

      # most gaps are the whitespace between two tags: one char
      ss = (@gap_scanner ||= StringScanner.new(@src))
      ss.pos = from
      if from + ss.skip(ASCII_SPACES) >= to
        owner.own += 1
        return
      end

      text = @src.byteslice(from, to - from)
      n = text.bytesize
      length = 0
      commas = 0
      words = 0
      space = false
      i = 0
      while i < n
        j = text.index(MARKUP_OR_REF, i) || n
        if j > i
          seg = i.zero? && j == n ? text : text.byteslice(i, j - i)
          ascii = seg.ascii_only?
          units = ascii ? seg.bytesize : Chars.utf16_length(seg)
          if SPACE_BYTE.match?(seg)
            ws = 0
            runs = 0
            seg.scan(SPACE_RUNS) do |m|
              runs += 1
              ws += ascii || m.ascii_only? ? m.bytesize : m.bytesize - m.count(CONTINUATION)
            end
            if runs.zero?
              length += units
              space = false
            else
              length += units - ws + runs
              length -= 1 if space && Chars.space_at(seg, 0, seg.bytesize) > 0
              space = Chars.space_before(seg, seg.bytesize, 0) > 0
            end
            words += units - ws
          else
            length += units
            words += units
            space = false
          end
          commas += seg.count(",")
          commas += seg.scan(OTHER_COMMAS).size unless ascii
        end
        break if j >= n

        if text.getbyte(j) == 60
          nxt = text.getbyte(j + 1)
          if nxt && (Chars.alpha_byte?(nxt) || nxt == 47 || nxt == 33 || nxt == 63)
            close = text.index(">", j + 1)
            break if close.nil?

            i = close + 1
            next
          end
          length += 1
          words += 1
          space = false
          i = j + 1
        else
          decoded, consumed = Decode.decode_reference(text, j + 1)
          if decoded.nil?
            cp = 38
            i = j + 1
          else
            cp = Chars.code_point(decoded)
            i = j + 1 + consumed
          end
          if ArticleExtractor.space_code?(cp)
            length += 1 unless space
            space = true
          else
            space = false
            length += 1
            words += 1
            commas += 1 if COMMA_POINTS.include?(cp)
          end
        end
      end
      owner.add_gap(length, words, commas)
    end

    def video?(i)
      src = @src
      scanner = AttrScanner.at(src, @starts[i], ArticleExtractor.open_end(@doc, i))
      while scanner.next?
        return true if scanner.value_start >= 0 && VIDEOS.match?(scanner.raw_value)
      end
      is = @inner_starts[i]
      ie = @inner_ends[i]
      if @keys[i] == OBJECT && is > 0 && ie >= is
        return VIDEOS.match?(src.byteslice(is, ie - is + 1))
      end
      false
    end

    def link_density(s)
      s.text.zero? ? 0.0 : s.link.to_f / s.text
    end

    # ----- the candidates -----

    # [the top candidate (-1: none), the scores, which elements have one]
    def top_candidate(flags, stats)
      score = Array.new(@count, 0.0)
      initialized = Array.new(@count, false)
      merged = Array.new(@count, false)
      keys = @keys

      @count.times do |i|
        s = stats[i]
        next if s.nil? || merged[i]

        key = keys[i]
        paragraph = key == P || key == PRE || key == TD || key == SECTION || (key > H1 && key <= H6) ||
                    (key == DIV && !s.block_inside)

        # A div with only a <p> in it and no text of its own is that paragraph (Readability puts the p in its place).
        if key == DIV && s.elements == 1 && s.words.zero? && link_density(s) < 0.25
          only = only_child(i, stats)
          if only >= 0 && keys[only] == P
            merged[only] = true
            paragraph = true
          end
        end

        if paragraph
          parent = @parents[i]
          if s.text >= 25 && parent >= 0
            score(parent, 1 + s.commas + 1 + [s.text / 100, 3].min, flags, score, initialized)
          end
        elsif key == DIV && s.inline_text >= 25
          # the loose text of a div with blocks in it: Readability puts it in a <p> of its own
          score(i, 1 + s.inline_commas + 1 + [s.inline_text / 100, 3].min, flags, score, initialized)
        end
      end

      # the points of an element are lowered by the share of the text of its links
      candidates = []
      @count.times do |i|
        next unless initialized[i]

        score[i] *= 1 - link_density(stats[i])
        candidates << i
      end
      return [-1, score, initialized] if candidates.empty?

      candidates.sort! do |a, b|
        c = score[b] <=> score[a]
        c.zero? ? a <=> b : c
      end
      top = candidates[0]
      return [-1, score, initialized] if keys[top] == BODY || keys[top] == HTML

      # When three of the other good candidates are inside one ancestor of the best one, that ancestor is the article.
      alternatives = []
      (1...[TOP_CANDIDATES, candidates.size].min).each do |k|
        alternatives << candidates[k] if score[candidates[k]] / score[top] >= 0.75
      end
      if alternatives.size >= 3
        ancestor = @parents[top]
        while ancestor >= 0 && !body?(ancestor)
          inside = alternatives.count { |a| ancestor?(ancestor, a) }
          if inside >= 3
            top = ancestor
            break
          end
          ancestor = @parents[ancestor]
        end
      end
      initialize_score(top, flags, score, initialized) unless initialized[top]

      # Up the tree while the parent has more points; an ancestor with much less ends the search.
      parent_of_top = @parents[top]
      last_score = score[top]
      threshold = last_score / 3
      while parent_of_top >= 0 && !body?(parent_of_top)
        unless initialized[parent_of_top]
          parent_of_top = @parents[parent_of_top]
          next
        end
        parent_score = score[parent_of_top]
        break if parent_score < threshold

        if parent_score > last_score
          top = parent_of_top
          break
        end
        last_score = parent_score
        parent_of_top = @parents[parent_of_top]
      end

      # An only child is its parent's content.
      parent = @parents[top]
      while parent >= 0 && !body?(parent) && stats[parent] && stats[parent].elements == 1
        top = parent
        parent = @parents[top]
      end
      initialize_score(top, flags, score, initialized) unless initialized[top]
      [top, score, initialized]
    end

    def score(start, points, flags, score, initialized)
      ancestor = start
      level = 0
      while level < 5 && ancestor >= 0
        # Readability skips the root element: its parent is the document
        unless @keys[ancestor] == HTML
          initialize_score(ancestor, flags, score, initialized) unless initialized[ancestor]
          divider = level.zero? ? 1.0 : level == 1 ? 2.0 : level * 3.0
          score[ancestor] += points / divider
        end
        level += 1
        ancestor = @parents[ancestor]
      end
    end

    def initialize_score(i, flags, score, initialized)
      initialized[i] = true
      key = @keys[i]
      score[i] = (key >= 0 ? INITIAL_SCORES[key] : 0).to_f + class_weight(i, flags)
    end

    def body?(i)
      @keys[i] == BODY || @keys[i] == HTML
    end

    def ancestor?(ancestor, i)
      p = @parents[i]
      while p >= 0
        return true if p == ancestor

        p = @parents[p]
      end
      false
    end

    def only_child(parent, stats)
      end_ = @ends[parent]
      i = parent + 1
      while i < @count && @starts[i] <= end_
        return i if @parents[i] == parent && stats[i]

        i += 1
      end
      -1
    end

    # The elements of an element, in order, that are not left out.
    def children(parent, stats)
      children = []
      end_ = parent >= 0 ? @ends[parent] : Float::INFINITY
      i = parent + 1
      while i < @count
        break if @starts[i] > end_

        children << i if @parents[i] == parent && stats[i]
        i += 1
      end
      children
    end

    # The best one and those of its siblings that are good enough.
    def siblings(top, stats, score, initialized)
      parent = @parents[top]
      return [top] if parent.negative?

      result = []
      threshold = [10.0, score[top] * 0.2].max
      top_class = @class[top]

      children(parent, stats).each do |sibling|
        if sibling == top
          result << sibling
          next
        end

        bonus = 0.0
        bonus += score[top] * 0.2 if top_class && !top_class.empty? && top_class == @class[sibling]

        if initialized[sibling] && score[sibling] + bonus >= threshold
          result << sibling
        elsif @keys[sibling] == P
          s = stats[sibling]
          density = link_density(s)
          if s.text > 80 && density < 0.25
            result << sibling
          elsif s.text < 80 && s.text > 0 && density.zero?
            text = @doc.at(sibling).text_bytes
            result << sibling if text.include?(". ") || text.end_with?(".")
          end
        end
      end
      result
    end

    # No candidate: the body is the article (or the whole page, when it has no body).
    def fallback(stats)
      @count.times do |i|
        return [i] if @keys[i] == BODY && stats[i]
      end
      children(-1, stats)
    end

    # ----- cleaning the article -----

    # The parts of the article that are left out of it: lists of links, forms, share buttons and the like.
    def clean(flags, excluded, stats)
      clean = excluded.dup
      conditionally = flags & FLAG_CLEAN_CONDITIONALLY != 0
      keys = @keys

      @data_tables = Array.new(@count, false)
      @count.times do |i|
        @data_tables[i] = data_table?(i, stats[i]) if stats[i] && keys[i] == TABLE
      end

      @count.times do |i|
        s = stats[i]
        next if s.nil? || clean[i]

        parent = @parents[i]
        if parent >= 0 && clean[parent]
          clean[i] = true
          next
        end

        key = keys[i]

        # headings that look like the parts of a page around the article
        if (key == H1 || key == H2) && class_weight(i, flags).negative?
          clean[i] = true
          next
        end

        if (@class[i] || @id[i]) && s.text < 500 && SHARE.match?(ArticleExtractor.u8(match_string(i)))
          clean[i] = true
          next
        end

        # what Readability's _clean removes from the article
        if key == ASIDE || key == FOOTER
          clean[i] = true
          next
        end

        # an empty paragraph
        if (key == P || (key == DIV && !s.any_block)) && s.all_words.zero? && s.img.zero? && s.embed.zero? && !s.video
          clean[i] = true
          next
        end

        if conditionally && (key == FORM || key == FIELDSET || key == TABLE || key == UL || key == DIV)
          clean[i] = should_clean?(i, key, flags, s)
        end
      end
      clean
    end

    # Readability's _cleanConditionally: whether an element of the article is more likely not a part of it.
    def should_clean?(i, key, flags, s)
      is_list = key == UL || key == OL || (s.text > 0 && s.list_text.to_f / s.text > 0.9)

      return false if key == TABLE && @data_tables[i]
      return false if @ancestors[i] & IN_TABLE != 0 && in_data_table?(i)
      return false if @ancestors[i] & IN_CODE != 0
      return false if s.data_table_inside

      weight = class_weight(i, flags)
      return true if weight.negative?
      return false if s.commas >= 10
      return false if s.video

      if s.text < 40 && @counter.short?(i, SHORT_ELEMENT_CHARS)
        text = ArticleExtractor.u8(@doc.at(i).text_bytes)
        return true if AD_WORDS.match?(text) || LOADING_WORDS.match?(text)
      end

      p = s.p
      img = s.img
      li = s.li - 100
      input = s.input
      embed = s.embed
      link_density = link_density(s)
      heading_density = s.text.zero? ? 0.0 : s.heading_text.to_f / s.text
      text_density = s.text.zero? ? 0.0 : s.textish_text.to_f / s.text
      in_figure = @ancestors[i] & IN_FIGURE != 0

      remove = (!in_figure && img > 1 && p.to_f / img < 0.5) ||
               (!is_list && li > p) ||
               (input > p / 3) ||
               (!is_list && !in_figure && heading_density < 0.9 && s.text < 25 && (img.zero? || img > 2) &&
                 link_density > 0) ||
               (!is_list && weight < 25 && link_density > 0.2) ||
               (weight >= 25 && link_density > 0.5) ||
               ((embed == 1 && s.text < 75) || embed > 1) ||
               (img.zero? && text_density.zero?)

      # a list of images stays: every item holds one image
      return false if remove && is_list && s.li == img && img > 0

      remove
    end

    # Readability's _markDataTables: a table of data, not of the layout of the page.
    def data_table?(i, s)
      return false if @attributes[i] & PRESENTATION != 0 || @table_hints[i] & NOT_DATA_TABLE != 0
      return true if @table_hints[i] & HAS_SUMMARY != 0 || s.data_hints
      return false if s.tables > 0 # a table with tables in it is the layout of a page

      rows = s.tr
      columns = s.max_cells
      return false if rows == 1 || columns == 1
      return true if rows >= 10 || columns > 4

      rows * columns > 10
    end

    def in_data_table?(i)
      p = @parents[i]
      while p >= 0
        return true if @data_tables[p]

        p = @parents[p]
      end
      false
    end

    def language
      @count.times do |i|
        return Chars.trim_space(Attrs.attr_value(@doc.at(i), "lang")) if @keys[i] == HTML
      end
      nil
    end

    def null_if_empty(value)
      return nil if value.nil?

      value = Chars.trim_space(Chars.scrub(value.b))
      value.empty? ? nil : Chars.u(value.dup)
    end

    public

    # How much of b is in a, by words: 1 when every word of b is in a.
    def self.text_similarity(a, b)
      tokens_a = {}
      u8(a).downcase.split(NOT_WORDS).each { |t| tokens_a[t] = true unless t.empty? }
      tokens_b = u8(b).downcase.split(NOT_WORDS).reject(&:empty?)
      return 0.0 if tokens_a.empty? || tokens_b.empty?

      unique = tokens_b.reject { |t| tokens_a.key?(t) }
      distance = Chars.utf16_length(unique.join(" ").b).to_f / Chars.utf16_length(tokens_b.join(" ").b)
      1 - distance
    end
  end
end
