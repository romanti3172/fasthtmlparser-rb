# frozen_string_literal: true

module FastHtmlParser
  # @api private What a tag is in Markdown (MarkdownKinds.cs).
  module MdKind
    INLINE = 0        # span, font, label, custom tags, ...: only its content counts
    SKIP = 1          # script, style, head, svg, select, ...: nothing of it is text of the page
    BLOCK = 2         # div, p, section, ...: a paragraph of its own
    HEADING = 3       # h1-h6

    # inline pairs, in this order (see MarkdownConverter#open_wrappers)
    STRONG = 4
    EM = 5
    DEL = 6
    SUB = 7
    SUP = 8
    QUOTE = 9
    LINK = 10

    IMAGE = 11
    CODE = 12         # code, kbd, samp, tt
    PRE = 13          # pre, listing, xmp, plaintext
    BR = 14
    HR = 15
    LIST = 16         # ul, menu, dir
    ORDERED_LIST = 17
    LIST_ITEM = 18
    BLOCKQUOTE = 19
    TERM = 20         # dt
    DEFINITION = 21   # dd
    TABLE = 22
    TABLE_ROW = 23
    TABLE_CELL = 24   # td, th
    TABLE_PART = 25   # thead, tbody, tfoot
    CAPTION = 26
    INPUT = 27

    # The kind of every known tag, by its key.
    OF = begin
      kinds = Array.new(TagNames::NAMES.size, INLINE)
      set = lambda do |kind, names|
        names.split.each { |n| kinds[TagNames::KEYS.fetch(n)] = kind }
      end

      set.call(SKIP, "head title script style noscript template noframes noembed !-- !doctype ?xml meta link base " \
                     "basefont bgsound param source track col colgroup datalist wbr area map frame frameset nextid " \
                     "spacer svg canvas iframe embed object applet audio video select option optgroup textarea " \
                     "keygen isindex progress meter")
      set.call(BLOCK, "html body p div section article aside nav header footer main address figure figcaption form " \
                      "fieldset legend details summary dialog dl hgroup search center marquee multicol")
      set.call(HEADING, "h1 h2 h3 h4 h5 h6")
      set.call(STRONG, "strong b")
      set.call(EM, "em i cite dfn var")
      set.call(DEL, "del s strike")
      set.call(SUB, "sub")
      set.call(SUP, "sup")
      set.call(QUOTE, "q")
      set.call(LINK, "a")
      set.call(IMAGE, "img")
      set.call(CODE, "code kbd samp tt")
      set.call(PRE, "pre listing xmp plaintext")
      set.call(BR, "br")
      set.call(HR, "hr")
      set.call(LIST, "ul menu dir")
      set.call(ORDERED_LIST, "ol")
      set.call(LIST_ITEM, "li")
      set.call(BLOCKQUOTE, "blockquote")
      set.call(TERM, "dt")
      set.call(DEFINITION, "dd")
      set.call(TABLE, "table")
      set.call(TABLE_ROW, "tr")
      set.call(TABLE_CELL, "td th")
      set.call(TABLE_PART, "thead tbody tfoot")
      set.call(CAPTION, "caption")
      set.call(INPUT, "input")
      kinds.freeze
    end
  end

  # @api private HTML -> Markdown (CommonMark with the GitHub tables, strikethrough and task lists) in one pass over the
  # tag list. Port of MarkdownConverter*.cs from z3l.FastHtmlParser.
  #
  # The tags are read as the parser recorded them, in document order; the text is what the source has between them.
  # Elements that end with something (a block, a list item, "**") are kept on a stack of frames, by their position in
  # the source; all others (span, font, custom tags) need nothing: their end tags are skipped as markup in the text.
  # What is written before a piece of content (a line break, a blank line, the indent of a list, its marker, "**") is
  # only noted and written when the content comes, so empty elements give nothing and no line ends with a space.
  # The time and the size of the result grow linearly with the page on any markup.
  #
  # Everything here is binary UTF-8 and positions are byte offsets; where .NET looks at a char (UTF-16 code unit), the
  # char is decoded, and a char outside the BMP counts as the surrogate .NET sees there.
  class MarkdownConverter
    K = MdKind
    KINDS = MdKind::OF
    H1 = TagNames::KEYS["h1"]
    CODE_KEY = TagNames::KEYS["code"]
    TH_KEY = TagNames::KEYS["th"]
    THEAD_KEY = TagNames::KEYS["thead"]

    # What separates the next content from what is written, in rising order.
    NONE = 0
    HARD = 1   # <br>: a line break inside a paragraph
    LINE = 2   # the next line: a list item, a table row
    BLANK = 3  # a blank line: the next block

    MAX_LIST_NUMBER = 999_999_999 # CommonMark: at most nine digits

    # Deeper lists and quotes are not indented any more: every line of a page starts with at most this much.
    MAX_PREFIX_DEPTH = 32
    MAX_PREFIX_WIDTH = 64

    MARKER_BULLET = 1
    MARKER_DEFINITION = 2
    MARKER_NUMBER = 3 # + the number

    INT_MAX = 2_147_483_647

    # What makes "**" before or after it count as emphasis where the text alone would not; nothing of it is shown.
    EMPTY_COMMENT = "<!---->"

    # The chars that may need a backslash wherever they stand. '#', '-', '+', '>', '=' and digits only start something
    # at the start of a block: see block_start.
    SPECIAL = Array.new(128, false)
    "\\`*_[]<&|~".each_byte { |c| SPECIAL[c] = true }
    SPECIAL.freeze

    # A run of whitespace (c <= ' ' or char.IsWhiteSpace).
    WS_RUN = Regexp.new("(?:[\\x00-\\x20]++|\\xC2[\\x85\\xA0]|\\xE1\\x9A\\x80|\\xE2\\x80[\\x80-\\x8A\\xA8\\xA9\\xAF]|" \
                        "\\xE2\\x81\\x9F|\\xE3\\x80\\x80)++".b, Regexp::NOENCODING)
    # A run of chars that are written as they are, wherever they stand (but at the start of a block and after "]").
    PLAIN_RUN = Regexp.new("(?:[^\\x00-\\x20\\\\`*_\\[\\]<&|~\\xC2\\xE1-\\xE3]|" \
                           "\\xC2(?![\\x85\\xA0])|\\xE1(?!\\x9A\\x80)|" \
                           "\\xE2(?!\\x80[\\x80-\\x8A\\xA8\\xA9\\xAF]|\\x81\\x9F)|\\xE3(?!\\x80\\x80))++".b,
                           Regexp::NOENCODING)
    # Plain words with whitespace between them, from a plain char to a plain char.
    PLAIN_TEXT = Regexp.new("(?:#{PLAIN_RUN.source})(?:(?:#{WS_RUN.source})(?:#{PLAIN_RUN.source}))*+".b, Regexp::NOENCODING)
    # Whitespace other than a single space.
    OTHER_SPACE = Regexp.new("[\x00-\x1F]|\x20(?=[\x00-\x20])|\xC2[\x85\xA0]|\xE1\x9A\x80|" \
                             "\xE2\x80[\x80-\x8A\xA8\xA9\xAF]|\xE2\x81\x9F|\xE3\x80\x80".b, Regexp::NOENCODING)
    MARKUP_OR_REF = /[<&]/n
    LINE_BREAKS = /\r\n?/n
    URL_ESCAPES = /[\x00-\x20<>\\]/n
    URL_ESCAPES_PARENS = /[\x00-\x20<>\\()]/n
    URL_ESCAPE = { " " => "%20", "<" => "%3C", ">" => "%3E", "\\" => "%5C", "(" => "%28", ")" => "%29" }.freeze
    PLAIN_PATH = %r{\A[A-Za-z0-9\-._~/?=&\#+,;]+\z}n
    # a name that is or ends with a dot, an empty name, an empty query or fragment (or "//" at the start)
    NOT_PLAIN = %r{/\.|\./|//|\.\?|\.\#}n
    HTTP = %r{\Ahttps?://}i
    LANGUAGE = /\A[A-Za-z0-9+\-#._]+\z/n
    TITLE_ESCAPES = /["\\\x00-\x1f]/n
    CODE_PIPE = "|"
    BACKTICKS = /`+/n

    PUNCT = /\p{P}/
    SYMBOL = /\p{S}/
    LETTER_OR_DIGIT = /[\p{L}\p{Nd}]/
    # per char of the BMP, looked up once: 1 punctuation, 2 symbol, 4 letter or digit
    CATEGORIES = {} # rubocop:disable Style/MutableConstant
    128.times do |c|
      s = c.chr(Encoding::UTF_8)
      CATEGORIES[c] = (s.match?(PUNCT) ? 1 : 0) | (s.match?(SYMBOL) ? 2 : 0) | (s.match?(LETTER_OR_DIGIT) ? 4 : 0)
    end

    def self.category(cp)
      CATEGORIES[cp] ||= begin
        s = cp.chr(Encoding::UTF_8)
        (s.match?(PUNCT) ? 1 : 0) | (s.match?(SYMBOL) ? 2 : 0) | (s.match?(LETTER_OR_DIGIT) ? 4 : 0)
      rescue RangeError
        0
      end
    end

    # c <= ' ' or char.IsWhiteSpace
    def self.space?(cp)
      return true if cp <= 32
      return false if cp < 0x85

      cp == 0x85 || cp == 0xa0 || cp == 0x1680 || (cp >= 0x2000 && cp <= 0x200a) || cp == 0x2028 || cp == 0x2029 ||
        cp == 0x202f || cp == 0x205f || cp == 0x3000
    end

    # char.IsPunctuation || char.IsSymbol || char.IsSurrogate: punctuation for the rules of emphasis.
    def self.punctuation?(cp)
      return true if cp > 0xffff

      category(cp) & 3 != 0
    end

    # char.IsPunctuation || char.IsSymbol
    def self.punctuation_or_symbol?(cp)
      cp <= 0xffff && category(cp) & 3 != 0
    end

    def self.letter_or_digit?(cp)
      cp <= 0xffff && category(cp) & 4 != 0
    end

    # The code point of the char at i (0 at the end), as .NET sees its first UTF-16 unit there: a char outside the BMP
    # is a surrogate (any value above 0xFFFF).
    def self.cp_at(s, i)
      return 0 if i >= s.bytesize

      c = s.getbyte(i)
      return c if c < 0x80
      return 0xfffd if c < 0xc2 || i + 1 >= s.bytesize
      return ((c & 0x1f) << 6) | (s.getbyte(i + 1) & 0x3f) if c < 0xe0
      return 0xfffd if i + 2 >= s.bytesize
      return ((c & 0x0f) << 12) | ((s.getbyte(i + 1) & 0x3f) << 6) | (s.getbyte(i + 2) & 0x3f) if c < 0xf0

      0x10000
    end

    # The byte length of the char that starts with byte c.
    def self.char_len(c)
      return 1 if c < 0xc2
      return 2 if c < 0xe0
      return 3 if c < 0xf0

      4
    end

    # Whether an attribute name (binary) is the ASCII name, as .NET compares with OrdinalIgnoreCase.
    def self.name_is?(name, target)
      return true if name.bytesize == target.bytesize && name.casecmp?(target)
      return false if name.ascii_only?

      # the only chars whose simple upper case is an ASCII letter: U+017F (S) and U+0131 (I)
      folded = name.gsub("\xC5\xBF".b, "s").gsub("\xC4\xB1".b, "i")
      folded.ascii_only? && folded.bytesize == target.bytesize && folded.casecmp?(target)
    end

    # The whole document as Markdown.
    def self.convert_document(doc, links, images)
      convert(doc, 0, -1, 0, INT_MAX, links, images)
    end

    # A tag as Markdown: the tag itself with its content.
    def self.convert_node(node, links, images)
      convert(node.doc, node.index, node.index, node.start, node.end, links, images)
    end

    # The Markdown of source[start..end]; first is the first tag that starts in it, root the tag that was asked for,
    # or -1.
    def self.convert(doc, first, root, start, end_, links, images)
      source = doc.source_bytes
      end_ = source.bytesize - 1 if end_ >= source.bytesize
      return +"" if start > end_

      converter = new(doc, links, images, start, end_)
      converter.run(first, root, start, end_)
      converter.result
    end

    def initialize(doc, links, images, start, end_)
      @doc = doc
      @src = doc.source_bytes
      @keys = doc.keys
      @starts = doc.starts
      @ends = doc.ends
      @inner_starts = doc.inner_starts
      @inner_ends = doc.inner_ends
      @parents = doc.parents
      @count = doc.size
      @links = links
      @images = images
      @range_start = start
      @range_end = end_
      @page_read = false
      @page_url = nil
      @page_base = nil
      @page_site = nil
      @page_folder = nil
      @scanner = nil # for write_text
      @src_scanner = nil # for text
      @attr_ss = nil # for scanner

      @buf = String.new(capacity: [256, (end_ - start + 1) / 2].max, encoding: Encoding::BINARY)

      # the open elements
      @f_end = []
      @f_inner_end = []
      @f_kind = []
      @f_a = []
      @f_b = []
      @f_c = []
      @frame_count = 0
      @list_frame = -1
      @last_list_end = -1
      @last_list_depth = 0
      @last_list_ordered = false
      @last_list_other = false

      # what is written before the next content
      @break = NONE
      @break_depth = INT_MAX
      @pending_space = false
      @line_empty = true
      @block_start = true
      @heading_pending = 0
      @heading_start = 0
      @in_heading = false

      # the prefixes of the lines: lists and quotes
      @p_width = []
      @p_marker = []
      @p_other = []
      @prefix_count = 0
      @prefix_width = 0
      @marker_pending = 0
      @cell_prefix_base = 0

      # the open inline pairs, outermost first
      @w_kind = []
      @w_opened = []
      @wrap_count = 0
      @wraps_opened = 0
      @wraps_to_open = 0
      @active = 0
      @last_close = K::INLINE
      @last_close_position = 0
      @link_depth = 0
      @bracket = -2
      @close_risk = 0
      @close_position = 0
      @close_marker = 0
      @link_url = nil
      @link_prefix = nil
      @title_start = 0
      @title_length = 0

      # one table at a time
      @in_table = false
      @gap = false
      @cell_depth = 0
      @covered = []
      @covered_count = 0
      @t_end = 0
      @t_columns = 0
      @t_rows = 0
      @t_column = 0
      @t_row_end = 0
      @t_row_open = false
      @t_header_row = false
      @t_spans = false

      # The cells that may still be written without content, to make the rows of a table even; set with the first
      # table (4 per char of the page, in UTF-16 chars as .NET counts).
      @pad_budget = nil
    end

    def result
      return +"" if @buf.empty?

      Chars.u(Chars.scrub(@buf))
    end

    # ----- the open elements -----

    def push(i, kind, a = 0, b = 0, c = 0)
      n = @frame_count
      @f_end[n] = @ends[i]
      @f_inner_end[n] = @inner_ends[i]
      @f_kind[n] = kind
      @f_a[n] = a
      @f_b[n] = b
      @f_c[n] = c
      @frame_count = n + 1
    end

    def run(first, root, start, end_)
      count = @count
      starts = @starts
      keys = @keys
      pos = start # the source is written up to here

      i = first
      while i < count
        tag_start = starts[i]
        break if tag_start > end_

        pos = close_frame(pos) while @frame_count > 0 && @f_end[@frame_count - 1] < tag_start
        text(pos, tag_start)

        # a tag without an end (<br>, <img>, a comment) has no content
        container = @inner_starts[i] > 0 && @inner_ends[i] > 0
        pos = container ? @inner_starts[i] : @ends[i] + 1

        key = keys[i]
        if key < 0 # a custom tag: only its content counts
          i += 1
          next
        end

        kind = KINDS[key]
        if kind == K::INLINE
          i += 1
          next
        end

        end_row if @in_table && @t_row_open && @cell_depth == 0 && tag_start > @t_row_end

        if open_tag(i, kind, container, i == root)
          # written as a whole, or left out: the tags inside it are passed over
          node_end = @ends[i]
          pos = node_end + 1
          i += 1 while i + 1 < count && starts[i + 1] <= node_end
        end
        i += 1
      end

      pos = close_frame(pos) while @frame_count > 0
      text(pos, end_ + 1)
    end

    # Returns true when the element is done with: its content is not to be read as tags and text.
    def open_tag(i, kind, container, is_root)
      if @gap
        # Between the cells of a table only the parts of the table count, and what is wrapped around them (<b>, <a>).
        case kind
        when K::TABLE, K::TABLE_ROW, K::TABLE_CELL, K::TABLE_PART, K::CAPTION, K::STRONG, K::EM, K::DEL, K::SUB,
             K::SUP, K::QUOTE, K::LINK
          nil
        when K::SKIP, K::CODE, K::PRE
          return true
        else
          return false
        end
      end

      case kind
      when K::SKIP
        !is_root # asked for directly (title.markdown), it still gives its text

      when K::BLOCK
        brk(BLANK)
        push(i, K::BLOCK) if container
        false

      when K::HEADING
        brk(BLANK)
        return false unless container

        if @in_heading || @cell_depth > 0
          push(i, K::BLOCK)
          return false
        end
        @in_heading = true
        @heading_pending = @keys[i] - H1 + 1
        push(i, K::HEADING)
        false

      when K::STRONG, K::EM, K::DEL, K::SUB, K::SUP, K::QUOTE
        push(i, kind) if container && activate(kind)
        false

      when K::LINK
        # a link inside a link is its text
        if container && @links && (@active & bit(K::LINK)) == 0 && read_link(i) && activate(K::LINK)
          push(i, K::LINK)
        end
        false

      when K::IMAGE
        write_image(i) if @images
        false

      when K::CODE
        return false unless container

        write_code(i)
        true

      when K::PRE
        return false unless container

        if @in_heading || @cell_depth > 0
          # one line there: a code span, set apart as a block is
          brk(BLANK)
          write_code(i)
          brk(BLANK)
        else
          write_pre(i)
        end
        true

      when K::BR
        brk(HARD)
        false

      when K::HR
        brk(BLANK)
        return false if @in_heading || @cell_depth > 0 # no rule in one line: what it separates is set apart

        start_line
        @buf << "---"
        @line_empty = false
        @block_start = false
        brk(BLANK)
        false

      when K::LIST, K::ORDERED_LIST
        # a list in a list item follows its text on the next line; any other list is a block of its own
        brk(@prefix_count > 0 && @p_width[@prefix_count - 1] != 0 ? LINE : BLANK)
        return false unless container

        # Two lists of one kind with nothing between them would be read as one list:
        # the second one gets the other marker ("*" for "-", "1)" for "1.").
        ordered = kind == K::ORDERED_LIST
        other = @last_list_end == @buf.bytesize && @last_list_ordered == ordered &&
                @last_list_depth == @prefix_count && !@last_list_other

        push(i, K::LIST, ordered ? read_start(i) : -1, @list_frame, other ? 1 : 0)
        @list_frame = @frame_count - 1
        false

      when K::LIST_ITEM
        brk(LINE)
        @last_list_end = -1
        return false unless container

        marker = MARKER_BULLET
        width = 2
        other = false
        if @list_frame >= 0
          lf = @list_frame
          other = @f_c[lf] != 0
          number = @f_a[lf]
          if number >= 0
            marker = MARKER_NUMBER + number
            width = number.to_s.bytesize + 2
            @f_a[lf] = number + 1 if number < MAX_LIST_NUMBER
          end
        end

        unless can_indent?(width)
          push(i, K::LIST_ITEM)
          return false
        end

        push_prefix(width, marker, other)
        push(i, K::LIST_ITEM, 1)
        false

      when K::BLOCKQUOTE
        brk(BLANK)
        return false unless container

        if !can_indent?(2) || @in_heading || @cell_depth > 0
          push(i, K::BLOCK)
          return false
        end
        push_prefix(0, 0, false)
        push(i, K::BLOCKQUOTE)
        false

      when K::TERM
        brk(BLANK)
        push(i, K::TERM) if container
        false

      when K::DEFINITION
        brk(LINE)
        return false unless container

        unless can_indent?(2)
          push(i, K::LIST_ITEM)
          return false
        end
        push_prefix(2, MARKER_DEFINITION, false)
        push(i, K::LIST_ITEM, 1)
        false

      when K::INPUT
        write_checkbox(i)
        false

      when K::TABLE
        open_table(i, container)
        false

      when K::TABLE_ROW
        open_row(i, container)
        false

      when K::TABLE_CELL
        open_cell(i, container)
        false

      when K::CAPTION
        open_caption(i, container)

      else # thead, tbody, tfoot
        false
      end
    end

    # Ends the innermost open element; returns the position after it.
    def close_frame(pos)
      @frame_count -= 1
      f = @frame_count
      kind = @f_kind[f]
      text(pos, @f_inner_end[f] + 1)

      case kind
      when K::BLOCK
        brk(BLANK)

      when K::HEADING
        written = @heading_pending == 0
        @in_heading = false
        @heading_pending = 0
        @pending_space = false
        brk(BLANK)
        escape_heading_end if written

      when K::STRONG, K::EM, K::DEL, K::SUB, K::SUP, K::QUOTE, K::LINK
        deactivate(kind)

      when K::LIST
        @list_frame = @f_b[f]
        @last_list_end = @buf.bytesize
        @last_list_ordered = @f_a[f] >= 0
        @last_list_other = @f_c[f] != 0
        @last_list_depth = @prefix_count
        brk(BLANK)

      when K::LIST_ITEM
        # A blank line asked for at the end of an item (</p></li>, </ul></li>) is not one between the items.
        @break = LINE if @f_a[f] != 0 && pop_prefix && @break > LINE
        @last_list_end = -1 # a list in the next item is not a neighbour of the one that ended in this item
        brk(LINE)

      when K::BLOCKQUOTE
        pop_prefix
        brk(BLANK)

      when K::TERM
        brk(LINE)

      when K::TABLE
        close_table

      when K::TABLE_CELL
        close_cell(@f_a[f], @f_b[f])

      when K::CAPTION
        brk(BLANK)
        @gap = true
      end

      @f_end[f] + 1
    end

    # ----- text -----

    # Writes the source text [from, to): what is between two tags.
    def text(from, to)
      return if to <= from || @gap

      # most text between tags is the indent of the source
      ss = (@src_scanner ||= StringScanner.new(@src))
      ss.pos = from
      if (ss.skip(WS_RUN) || 0) >= to - from
        @pending_space = true
        return
      end

      s = @src.byteslice(from, to - from)
      s = clean(s) if s.match?(MARKUP_OR_REF)
      write_text(s)
    end

    # The text without what is left of the markup in it (end tags, a tag cut off by the next one) and with its
    # character references decoded.
    def clean(text)
      out = String.new(capacity: text.bytesize, encoding: Encoding::BINARY)
      n = text.bytesize
      pos = 0
      while (i = text.index(MARKUP_OR_REF, pos))
        out << text.byteslice(pos, i - pos) if i > pos
        if text.getbyte(i) == 60 # '<'
          if Parser.markup_start?(text, i, n)
            close = text.index(">", i + 1)
            return out if close.nil? # an unfinished tag: the rest is markup

            pos = close + 1
          else
            out << "<"
            pos = i + 1
          end
        else
          decoded, consumed = Decode.decode_reference(text, i + 1)
          if consumed > 0
            out << decoded
            pos = i + 1 + consumed
          else
            out << "&"
            pos = i + 1
          end
        end
      end
      out << text.byteslice(pos, n - pos) if pos < n
      out
    end

    # The text of source[from, to): tags, comments and invisible content removed, character references decoded.
    # Whitespace is collapsed and trimmed, or with preserve kept as written (line breaks as LF, <br> as a line break).
    # raw: the content is text only, nothing in it is a tag or a character reference.
    def collect_text(from, to, preserve, raw = false)
      return +"".b if to <= from

      text = @src.byteslice(from, to - from)
      if raw
        return preserve ? text.gsub(LINE_BREAKS, "\n") : collapse(+"".b, text, false)
      end

      out = String.new(capacity: text.bytesize, encoding: Encoding::BINARY)
      n = text.bytesize
      space = false
      pos = 0
      while (i = text.index(MARKUP_OR_REF, pos))
        if i > pos
          seg = text.byteslice(pos, i - pos)
          if preserve
            out << seg.gsub(LINE_BREAKS, "\n")
          else
            space = collapse(out, seg, space)
          end
        end

        if text.getbyte(i) == 60 # '<'
          if Parser.markup_start?(text, i, n)
            out << "\n" if preserve && line_break_tag?(text, i)
            last = Text.skip_markup(text, i)
            return out if last < 0

            pos = last + 1
            next
          end
          decoded = "<"
          pos = i + 1
        else
          decoded, consumed = Decode.decode_reference(text, i + 1)
          if consumed > 0
            pos = i + 1 + consumed
          else
            decoded = "&"
            pos = i + 1
          end
        end

        if preserve
          if decoded == "\r"
            # CR LF and a lone CR are line breaks, as a browser reads the page
            next if text.getbyte(pos) == 10

            decoded = "\n"
          end
          out << decoded
        elsif self.class.space?(self.class.cp_at(decoded, 0))
          space = !out.empty? # the second char of the reference, if any, is left out with it
        else
          if space
            out << " "
            space = false
          end
          out << decoded
        end
      end

      if pos < n
        seg = text.byteslice(pos, n - pos)
        if preserve
          out << seg.gsub(LINE_BREAKS, "\n")
        else
          collapse(out, seg, space)
        end
      end
      out
    end

    # Appends seg to out with its whitespace collapsed; space: a space is due before the next char. Returns it.
    def collapse(out, seg, space)
      pos = 0
      n = seg.bytesize
      while pos < n
        if (run = seg.match(WS_RUN, pos)) && run.begin(0) == pos
          space = !out.empty?
          pos = run.end(0)
          next
        end

        stop = run ? run.begin(0) : n
        if space
          out << " "
          space = false
        end
        out << seg.byteslice(pos, stop - pos)
        pos = stop
      end
      space
    end

    # Whether the tag at i is a <br>.
    def line_break_tag?(text, i)
      return false unless i + 3 < text.bytesize && (text.getbyte(i + 1) | 0x20) == 98 && (text.getbyte(i + 2) | 0x20) == 114

      c = text.getbyte(i + 3)
      c == 62 || c == 47 || Chars.space_at(text, i + 3, text.bytesize) > 0
    end

    # ----- attributes -----

    # The position of the '>' that ends the opening tag.
    def open_tag_end(i)
      @inner_starts[i] > 0 && @inner_ends[i] > 0 ? @inner_starts[i] - 1 : @ends[i]
    end

    def scanner(i)
      AttrScanner.at(@src, @starts[i], open_tag_end(i), @attr_ss ||= StringScanner.new(@src))
    end

    # The value of the first attribute with that name as written, or nil.
    def attribute(i, name)
      s = scanner(i)
      while s.next?
        if self.class.name_is?(s.name, name)
          return s.value_start < 0 ? nil : @src.byteslice(s.value_start, s.value_length)
        end
      end
      nil
    end

    def decoded(raw)
      Decode.needs_decoding?(raw) ? Decode.decode(raw, true) : raw
    end

    # The number an ordered list starts with.
    def read_start(i)
      value = attribute(i, "start")
      return 1 if value.nil?

      value = Chars.trim_space(value)
      return 1 if value.empty? || value.bytesize > 9 || !value.match?(/\A[0-9]+\z/n)

      value.to_i
    end

    # ----- links and images -----

    # Reads href and title of an <a>; false when it is not a link to write (no address, a script).
    def read_link(i)
      href = nil
      has_href = false
      has_title = false
      title_start = 0
      title_length = 0

      s = scanner(i)
      while s.next?
        name = s.name
        if !has_href && self.class.name_is?(name, "href")
          has_href = true
          href = @src.byteslice(s.value_start, s.value_length) if s.value_start >= 0
        elsif !has_title && self.class.name_is?(name, "title")
          has_title = true
          if s.value_start >= 0
            title_start = s.value_start
            title_length = s.value_length
          end
        end
      end

      return false unless has_href

      url, prefix = resolve_url(href)
      return false unless usable_url?(url)

      @link_url = url
      @link_prefix = prefix
      @title_start = title_start
      @title_length = title_length
      true
    end

    # The address as HtmlNode#href gives it: character references decoded and, when the page has a URL, made absolute:
    # [url, prefix], the address being the prefix, if there is one, followed by the url. nil for an empty address and
    # for "#".
    def resolve_url(raw)
      return [nil, nil] if raw.nil?

      raw = Chars.trim_space(raw)
      return [nil, nil] if raw.empty? || raw == "#"

      decode = Decode.needs_decoding?(raw)
      if !decode && raw.match?(HTTP)
        return [raw, nil] # already what it would be resolved to
      end

      read_page unless @page_read
      return [decode ? Decode.decode(raw, true) : raw, nil] if @page_base.nil?

      # Most links of a page are plain paths ("/catalogue/page-2.html", "item.html?id=5"): resolved, they are the
      # address of the site or of the folder of the page followed by the link as it is written.
      if !decode && plain_path?(raw)
        prefix = raw.getbyte(0) == 47 ? @page_site : @page_folder
        return [raw, prefix] if prefix
      end

      [Links.correct_link(raw, @page_url, @page_base), nil]
    end

    def read_page
      @page_read = true
      @page_url = @doc.url_bytes
      @page_base = @doc.base
      @page_site, @page_folder = @doc.page_prefixes if @page_base
    end

    # A link that is made absolute by putting it after the address of the site or of the folder of the page: a path
    # of plain chars with nothing to resolve in it (no "." or ".." names, no "//", no percent-escapes), that starts
    # with "/" or with a name.
    def plain_path?(link)
      first = link.getbyte(0)
      return false unless first == 47 || (first >= 48 && first <= 57) || ((first | 0x20) >= 97 && (first | 0x20) <= 122)

      last = link.getbyte(-1)
      last != 46 && last != 63 && last != 35 && link.match?(PLAIN_PATH) && !link.match?(NOT_PLAIN)
    end

    # An address worth writing: not a script and not a file packed into the page.
    def usable_url?(url)
      return false if url.nil? || url.empty?

      # every scheme left out has a ':' among its first chars
      colon = url.index(":")
      # .NET looks at the first 12 chars (UTF-16)
      return true if colon.nil? || colon > 48 || Chars.utf16_length(url.byteslice(0, colon)) >= 12

      scheme = url.byteslice(0, colon)
      !self.class.name_is?(scheme, "javascript") && !self.class.name_is?(scheme, "vbscript") &&
        !self.class.name_is?(scheme, "data")
    end

    def write_image(i)
      src = lazy = alt = title = nil
      lazy_rank = 0

      s = scanner(i)
      while s.next?
        next if s.value_start < 0 || s.value_length == 0

        name = s.name
        value = @src.byteslice(s.value_start, s.value_length)
        if src.nil? && self.class.name_is?(name, "src")
          src = value
        elsif alt.nil? && self.class.name_is?(name, "alt")
          alt = value
        elsif title.nil? && self.class.name_is?(name, "title")
          title = value
        # Images loaded by a script when they scroll into view: the real address is in one of these, and src, if
        # there is one, is a placeholder.
        elsif lazy_rank < 3 && self.class.name_is?(name, "data-src")
          lazy = value
          lazy_rank = 3
        elsif lazy_rank < 2 && self.class.name_is?(name, "data-lazy-src")
          lazy = value
          lazy_rank = 2
        elsif lazy_rank < 1 && self.class.name_is?(name, "data-original")
          lazy = value
          lazy_rank = 1
        end
      end

      url, prefix = resolve_url(lazy)
      unless usable_url?(url)
        url, prefix = resolve_url(src)
        return unless usable_url?(url)
      end

      begin_content(33) # '!'
      @buf << "!["
      @line_empty = false
      @block_start = false

      if alt
        text = Chars.trim_space(decoded(alt))
        unless text.empty?
          @link_depth += 1
          write_text(text)
          @link_depth -= 1
          @pending_space = false
        end
      end

      @buf << "]("
      write_url(prefix, url)
      write_title(title) if title
      @buf << ")"
    end

    # A checkbox that starts a list item makes it a task: "- [x] done".
    def write_checkbox(i)
      return if @prefix_count == 0

      marker = @p_marker[@prefix_count - 1]
      return if marker == 0 || marker == MARKER_DEFINITION

      checkbox = false
      checked = false
      s = scanner(i)
      while s.next?
        name = s.name
        if s.value_start >= 0 && self.class.name_is?(name, "type")
          value = Chars.trim_space(@src.byteslice(s.value_start, s.value_length))
          checkbox = self.class.name_is?(value, "checkbox")
        elsif self.class.name_is?(name, "checked")
          checked = true
        end
      end

      return unless checkbox

      begin_content(91) # '[': the marker of the item
      @buf << (checked ? "[x]" : "[ ]")
      @line_empty = false
      @block_start = false
      @pending_space = true
    end

    # ----- code -----

    # <code>, <kbd>, <samp>, <tt>: a code span.
    def write_code(i)
      code = collect_text(@inner_starts[i], @inner_ends[i] + 1, false)
      return if code.empty?

      # the fence is one backtick longer than the longest run of them in the code
      fence = "`" * (longest_run(code, BACKTICKS) + 1)
      pad = code.getbyte(0) == 96 || code.getbyte(-1) == 96

      begin_content(96)
      @buf << fence
      @buf << " " if pad

      # a table is split into cells before its code spans are read
      @buf << (@cell_depth > 0 && code.include?(CODE_PIPE) ? code.gsub(CODE_PIPE, "\\|") : code)

      @buf << " " if pad
      @buf << fence
      @line_empty = false
      @block_start = false
    end

    # <pre>: a fenced code block, with the language of class="language-...".
    def write_pre(i)
      # the content of <xmp> is text as written, with its tags and character references
      code = collect_text(@inner_starts[i], @inner_ends[i] + 1, true, Parser.raw_text?(@keys[i]))

      # a line break right after <pre> is not part of its text
      from = code.getbyte(0) == 10 ? 1 : 0
      to = code.bytesize
      while to > from
        c = code.getbyte(to - 1)
        if c < 0x80
          break unless c == 32 || (c >= 9 && c <= 13)

          to -= 1
        else
          n = Chars.space_before(code, to, from)
          break if n == 0

          to -= n
        end
      end
      return if to <= from

      code = code.byteslice(from, to - from)
      language = read_language(i)

      brk(BLANK)
      start_line

      fence = "`" * [3, longest_run(code, BACKTICKS) + 1].max
      @buf << fence
      @buf << language if language

      code.split("\n", -1).each do |line|
        new_line(line.empty?)
        @buf << line
      end

      new_line(false)
      @buf << fence
      @line_empty = false
      @block_start = false
      brk(BLANK)
    end

    # The language of a code block: class="language-x" or "lang-x" on the <pre> or on its <code>.
    def read_language(i)
      language = language_of(attribute(i, "class"))
      return language if language || i + 1 >= @count

      j = i + 1
      @starts[j] < @ends[i] && @keys[j] == CODE_KEY ? language_of(attribute(j, "class")) : nil
    end

    def language_of(classes)
      return nil if classes.nil?

      pos = 0
      n = classes.bytesize
      while pos < n
        # names are split at char.IsWhiteSpace
        len = Chars.space_at(classes, pos, n)
        if len > 0
          pos += len
          next
        end

        stop = pos
        stop += 1 while stop < n && Chars.space_at(classes, stop, n) == 0
        name = classes.byteslice(pos, stop - pos)
        pos = stop

        prefix = if Chars.starts_with_fold?(name, 0, "language-") then 9
                 elsif Chars.starts_with_fold?(name, 0, "lang-") then 5
                 else 0
                 end
        next if prefix == 0 || name.bytesize == prefix

        name = name.byteslice(prefix, name.bytesize - prefix)
        next if name.bytesize > 32 || !name.match?(LANGUAGE)

        return name
      end
      nil
    end

    def longest_run(text, c)
      longest = 0
      text.scan(c) { |run| longest = run.bytesize if run.bytesize > longest }
      longest
    end

    # ----- breaks -----

    # Asks for a break before the next content. Nothing is written until that content comes.
    def brk(level)
      # Not between the cells of a table, and not before the first content of a list item: "- " and its text are one
      # line.
      return if @gap || @marker_pending > 0

      if @in_heading
        # a heading is one line
        @pending_space = true if @heading_pending == 0
        return
      end

      # "**" and "[...](...)" do not reach over blocks: they end here and start again with the next text
      close_wrappers if level >= LINE && @wraps_opened > 0

      # <br><br> is a paragraph; where a block starts or ends anyway, a <br> adds nothing
      level = @break == HARD ? BLANK : @break if level == HARD && @break != NONE

      @break = level if level > @break
      @break_depth = @prefix_count if @prefix_count < @break_depth
      @pending_space = false
    end

    # Before any content that is not text; nxt is its first char.
    def begin_content(nxt)
      if @break != NONE || @marker_pending != 0 || @heading_pending != 0 || @wraps_to_open != 0 ||
         @close_risk != 0 || @pending_space
        begin_content_slow(nxt)
      end
    end

    # Writes what was put off until some content comes: the break, the prefixes, a space, the inline pairs.
    # nxt is the first char of that content (a code point; above 0xFFFF: a surrogate).
    def begin_content_slow(nxt)
      if @break != NONE || @marker_pending != 0 || @heading_pending != 0
        flush_block_start
      elsif @pending_space
        @buf << " " unless @line_empty
        @pending_space = false
      end

      if @close_risk != 0
        # "**" after a punctuation char ends the emphasis only before whitespace or punctuation ("right-flanking"):
        # in "**Note:**text" it would stay two asterisks. An empty comment after it is such punctuation.
        if @close_position == @buf.bytesize && !self.class.space?(nxt) && !self.class.punctuation?(nxt)
          @buf << EMPTY_COMMENT
        end
        @close_risk = 0
      end

      open_wrappers(nxt) if @wraps_to_open != 0
    end

    # The same for what is not inline: a rule, a code block, a table row.
    def start_line
      flush_block_start if @break != NONE || @marker_pending != 0 || @heading_pending != 0
      @pending_space = false
    end

    def flush_block_start
      level = @break
      @break = NONE
      @pending_space = false

      if @cell_depth > 0
        # A table cell is one line: a break in it is <br>, and of a list only the markers are left.
        @buf << "<br>" if level != NONE && !@line_empty
        write_markers(@cell_prefix_base)
        @line_empty = true
        @break_depth = INT_MAX
        return
      end

      unless @buf.empty?
        case level
        when HARD
          @buf << "  \n"
        when LINE
          @buf << "\n"
        when BLANK
          @buf << "\n"
          write_blank_line
          @buf << "\n"
        end
      end

      if @buf.empty? || level != NONE
        write_prefix
        @line_empty = true
        @block_start = true
      else
        write_markers(0) # no new line (a list in a heading)
      end

      if @heading_pending != 0
        @buf << ("#" * @heading_pending) << " "
        @heading_pending = 0
        @heading_start = @buf.bytesize
        @block_start = false
      end

      @break_depth = INT_MAX
    end

    # A line break inside a block that is written as a whole (a code block, a table).
    def new_line(blank)
      @buf << "\n"
      start = @buf.bytesize
      write_prefix
      trim_spaces(start) if blank
    end

    # Removes the spaces at the end of the result, down to start.
    def trim_spaces(start)
      len = @buf.bytesize
      len -= 1 while len > start && @buf.getbyte(len - 1) == 32
      truncate(len)
    end

    def truncate(len)
      @buf.bytesplice(len, @buf.bytesize - len, "") if len < @buf.bytesize
    end

    # "## C #" would lose its "#": a run of '#' at the end, after a space, closes the heading.
    def escape_heading_end
      last = @buf.bytesize - 1
      return if last < @heading_start || @buf.getbyte(last) != 35

      run = last
      run -= 1 while run > @heading_start && @buf.getbyte(run - 1) == 35
      return if run > @heading_start && @buf.getbyte(run - 1) != 32

      @buf.bytesplice(run, 0, "\\")
    end

    # ----- prefixes: what every line of a list item or of a quote starts with -----

    # Whether one more prefix of that width (2 for a quote) may be put before the lines.
    def can_indent?(width)
      @prefix_count < MAX_PREFIX_DEPTH && @prefix_width + width <= MAX_PREFIX_WIDTH
    end

    def push_prefix(width, marker, other)
      p = @prefix_count
      @p_width[p] = width
      @p_marker[p] = marker
      @p_other[p] = other
      @prefix_count = p + 1
      @prefix_width += width == 0 ? 2 : width
      @marker_pending += 1 if marker != 0
    end

    # Returns false when the marker was never written: the item had no content.
    def pop_prefix
      @prefix_count -= 1
      p = @prefix_count
      @prefix_width -= @p_width[p] == 0 ? 2 : @p_width[p]
      return true if @p_marker[p] == 0

      @marker_pending -= 1
      false
    end

    def write_prefix
      p = 0
      while p < @prefix_count
        if @p_marker[p] != 0
          write_marker(p)
        elsif @p_width[p] == 0
          @buf << "> "
        else
          @buf << (" " * @p_width[p])
        end
        p += 1
      end
    end

    def write_markers(from)
      p = from
      while p < @prefix_count
        write_marker(p) if @p_marker[p] != 0
        p += 1
      end
    end

    def write_marker(p)
      case @p_marker[p]
      when MARKER_BULLET
        @buf << (@p_other[p] ? "* " : "- ")
      when MARKER_DEFINITION
        @buf << ": "
      else
        @buf << (@p_marker[p] - MARKER_NUMBER).to_s << (@p_other[p] ? ") " : ". ")
      end

      @p_marker[p] = 0
      @marker_pending -= 1
    end

    # The blank line between two blocks: a quote goes on over it (">"), an indent is not needed.
    def write_blank_line
      depth = [@break_depth, @prefix_count].min
      start = @buf.bytesize
      p = 0
      while p < depth
        @buf << (@p_width[p] == 0 ? "> " : " " * @p_width[p])
        p += 1
      end
      trim_spaces(start)
    end

    # ----- inline pairs: ** * ~~ <sub> <sup> " and links -----

    def bit(kind)
      1 << (kind - K::STRONG)
    end

    def activate(kind)
      b = bit(kind)
      return false if (@active & b) != 0

      @active |= b
      @w_kind[@wrap_count] = kind
      @w_opened[@wrap_count] = false
      @wrap_count += 1
      @wraps_to_open += 1
      true
    end

    def deactivate(kind)
      @wrap_count -= 1
      opened = @w_opened[@wrap_count]
      @active &= ~bit(kind)

      if opened
        @wraps_opened -= 1
        write_close(kind) # right after the last text: a space seen since then goes after it
      else
        @wraps_to_open -= 1
      end
    end

    # Starts the pairs that are not written yet; nxt is the first char of the content after them.
    def open_wrappers(nxt)
      in_run = false # the last thing written is "*" or "**" of this call: the next one goes on the same run

      w = 0
      while w < @wrap_count
        if @w_opened[w]
          w += 1
          next
        end

        @w_opened[w] = true
        @wraps_opened += 1

        kind = @w_kind[w]
        unless kind == K::STRONG || kind == K::EM || kind == K::DEL
          write_open(kind)
          in_run = false
          w += 1
          next
        end

        marker = kind == K::STRONG ? "**" : kind == K::EM ? "*" : "~~"
        star = kind != K::DEL
        if star && in_run
          @buf << marker
          w += 1
          next
        end

        # the char after the run of markers that starts here: "**" and "*" in a row are one run
        after = w + 1
        after += 1 while star && after < @wrap_count && (@w_kind[after] == K::STRONG || @w_kind[after] == K::EM)

        in_run = open_pair(kind, marker, after < @wrap_count ? first_char(@w_kind[after]) : nxt) && star
        w += 1
      end

      @wraps_to_open = 0
    end

    # The first char of what starts a pair.
    def first_char(kind)
      case kind
      when K::STRONG, K::EM then 42 # '*'
      when K::DEL then 126          # '~'
      when K::QUOTE then 34         # '"'
      when K::LINK then 91          # '['
      else 60                       # '<'
      end
    end

    def close_wrappers
      w = @wrap_count - 1
      while w >= 0
        if @w_opened[w]
          @w_opened[w] = false
          @wraps_to_open += 1
          write_close(@w_kind[w])
        end
        w -= 1
      end
      @wraps_opened = 0
    end

    def write_open(kind)
      case kind
      when K::SUB
        @buf << "<sub>"
      when K::SUP
        @buf << "<sup>"
      when K::QUOTE
        @buf << '"'
      else # a link
        # "Look!" right before a link would make an image of it
        if !@buf.empty? && @buf.getbyte(-1) == 33
          @buf.setbyte(-1, 92)
          @buf << "!"
        end
        @buf << "["
        @link_depth += 1
      end
    end

    def write_close(kind)
      case kind
      when K::STRONG
        close_pair(kind, "**")
      when K::EM
        close_pair(kind, "*")
      when K::DEL
        close_pair(kind, "~~")
      when K::SUB
        @buf << "</sub>"
      when K::SUP
        @buf << "</sup>"
      when K::QUOTE
        @buf << '"'
      else # a link
        @link_depth -= 1
        @buf << "]("
        write_url(@link_prefix, @link_url)
        write_title(@src.byteslice(@title_start, @title_length)) if @title_length > 0
        @buf << ")"
      end
    end

    # Starts "**", "*" or "~~"; after is the char that follows the run of markers it starts. Returns false when nothing
    # is written: the pair goes on from the same one that has just ended.
    def open_pair(kind, marker, after)
      len = @buf.bytesize
      # <b>a</b><b>b</b>: "**a****b**" is not read as two bold words; the two are written as one, "**ab**"
      if @last_close == kind && @last_close_position == len - marker.bytesize
        truncate(len - marker.bytesize)
        @last_close = K::INLINE
        return false
      end

      # "**" before a punctuation char starts emphasis only after whitespace or punctuation ("left-flanking"):
      # in "text**(x)**" it would stay two asterisks. An empty comment before it is such punctuation.
      if !@line_empty && len > 0 && self.class.punctuation?(after)
        before = last_cp
        @buf << EMPTY_COMMENT if !self.class.space?(before) && !self.class.punctuation_or_symbol?(before)
      end

      @buf << marker
      true
    end

    def close_pair(kind, marker)
      len = @buf.bytesize
      # What decides whether the run of markers this one is part of ends the emphasis is the char before the run.
      same_run = @close_position == len && @close_marker == marker.getbyte(0)
      risk = same_run ? @close_risk != 0 : len > 0 && self.class.punctuation?(last_cp)

      @last_close = kind
      @last_close_position = len
      @buf << marker

      @close_position = @buf.bytesize
      @close_marker = marker.getbyte(0)
      @close_risk = risk ? 1 : 0
    end

    # The last char of the result (its last UTF-16 unit as .NET sees it: above 0xFFFF for a surrogate), "\n" when
    # there is none.
    def last_cp
      len = @buf.bytesize
      return 10 if len == 0

      c = @buf.getbyte(len - 1)
      return c if c < 0x80

      start = len - 1
      start -= 1 while start > 0 && len - start < 4 && (@buf.getbyte(start) & 0xc0) == 0x80
      self.class.cp_at(@buf, start)
    end

    # The address of a link, prefix and url in a row: without spaces, and with parentheses only when they pair up.
    def write_url(prefix, url)
      # the parentheses of the whole address
      open = 0
      open = count_parentheses(prefix, open) if prefix && (prefix.include?("(") || prefix.include?(")"))
      open = count_parentheses(url, open) if open >= 0
      re = open == 0 ? URL_ESCAPES : URL_ESCAPES_PARENS

      @buf << (prefix.match?(re) ? prefix.gsub(re, URL_ESCAPE) : prefix) if prefix
      # tabs and line breaks are not part of an address (no entry: removed)
      @buf << (url.match?(re) ? url.gsub(re, URL_ESCAPE) : url)
    end

    # How many "(" are open after url; -1 when a ")" has none.
    def count_parentheses(url, open)
      return open unless url.include?("(") || url.include?(")")

      url.each_byte do |c|
        if c == 40
          open += 1
        elsif c == 41
          open -= 1
          return -1 if open < 0
        end
      end
      open
    end

    # The title of a link or of an image: ' "title"' after its address.
    def write_title(raw)
      title = Chars.trim_space(decoded(raw))
      return if title.empty?

      @buf << ' "'
      @buf << title.gsub(TITLE_ESCAPES) { |c| c.getbyte(0) < 32 ? " " : "\\#{c}" } # one line
      @buf << '"'
    end

    # ----- text -----

    # Writes text (no markup, references decoded): whitespace collapsed to single spaces, and a backslash before
    # every char that Markdown would read as its own where it stands. Chars that are safe there are left alone:
    # "snake_case", "a * b", "2 < 3", "AT&T", "[1]".
    def write_text(text)
      n = text.bytesize
      ss = (@scanner ||= StringScanner.new(+""))
      ss.string = text
      # most text between tags is the indent of the source
      if ss.skip(WS_RUN) == n
        @pending_space = true
        return
      end

      i = 0
      buf = @buf
      while i < n
        c = text.getbyte(i)

        if c <= 32 || c == 0xc2 || (c >= 0xe1 && c <= 0xe3)
          ss.pos = i
          if (len = ss.skip(WS_RUN))
            @pending_space = true
            i += len
            next
          end
        end

        if @break != NONE || @marker_pending != 0 || @heading_pending != 0 || @wraps_to_open != 0 || @close_risk != 0
          begin_content_slow(c < 0x80 ? c : self.class.cp_at(text, i))
        elsif @pending_space
          buf << " " unless @line_empty
          @pending_space = false
        end

        if !@block_start && @bracket != buf.bytesize - 1 && @break == NONE && @marker_pending == 0 &&
           @heading_pending == 0 && @wraps_to_open == 0 && @close_risk == 0
          # Nothing is due: the plain words from here on are written as they are, with one space between them
          # (what a space before a word written right after another one gives).
          ss.pos = i
          if (len = ss.skip(PLAIN_TEXT))
            words = text.byteslice(i, len)
            words = words.gsub(WS_RUN, " ") if words.match?(OTHER_SPACE)
            buf << words
            i += len
            @line_empty = false
            next
          end
        end

        if c < 128
          if @block_start
            last = block_start(text, i)
            if last >= 0
              i = last + 1
              @line_empty = false
              @block_start = false
              next
            end
          end

          # "[text]" is plain text until "(", "[" or ":" comes right after it
          if @bracket == buf.bytesize - 1 && (c == 40 || c == 91 || c == 58)
            buf.setbyte(-1, 92)
            buf << "]"
          end

          if SPECIAL[c]
            escape(text, i, c)
            @line_empty = false
            @block_start = false
            i += 1
            next
          end
        end

        len = self.class.char_len(c)
        buf << text.byteslice(i, len)
        i += len
        @line_empty = false
        @block_start = false
      end
    end

    # Writes one of the SPECIAL chars, with a backslash where it would not be plain text.
    def escape(text, i, c)
      nxt = self.class.cp_at(text, i + 1) # 0: not known, the text goes on in another tag
      buf = @buf

      escape = case c
               when 92 # '\\'
                 # a backslash is plain text unless it stands before something it could escape
                 nxt == 0 || (nxt < 128 && self.class.punctuation_or_symbol?(nxt))
               when 42 # '*'
                 # emphasis needs a "*" that touches a word: "2 * 3" is plain text
                 @line_empty || (buf.empty? ? 10 : buf.getbyte(-1)) != 32 || nxt == 0 || !self.class.space?(nxt)
               when 95 # '_'
                 # inside a word "_" is plain text: snake_case
                 !self.class.letter_or_digit?(last_cp) || !self.class.letter_or_digit?(nxt)
               when 91 # '['
                 # in a list item "[ ]" and "[x]" would be read as the checkbox of a task
                 @link_depth > 0 || (@prefix_count > 0 && task_box?(text, i))
               when 93 # ']'
                 @bracket = buf.bytesize if @link_depth == 0
                 @link_depth > 0
               when 60 # '<'
                 # a tag or an autolink: "2 < 3" is plain text
                 nxt == 0 || (nxt < 128 && ((nxt | 0x20) >= 97 && (nxt | 0x20) <= 122)) || nxt == 47 || nxt == 33 ||
                   nxt == 63
               when 38 # '&'
                 reference?(text, i)
               when 124 # '|'
                 @cell_depth > 0
               when 126 # '~'
                 # strikethrough is "~~": "~5 minutes" is plain text
                 nxt == 126 || (!buf.empty? && buf.getbyte(-1) == 126)
               else # '`'
                 true
               end

      buf << "\\" if escape
      buf << c
    end

    # The first char of a block: what would start a heading, a list, a quote, a rule or a table there gets a
    # backslash. Returns the index of the last char written when more than the backslash was written, otherwise -1.
    def block_start(text, i)
      c = text.getbyte(i)
      n = text.bytesize
      nxt = self.class.cp_at(text, i + 1)

      case c
      when 35 # '#': "# heading": up to six '#' and a space
        e = i + 1
        e += 1 while e < n && text.getbyte(e) == 35
        @buf << "\\" if e - i <= 6 && (e == n || self.class.space?(self.class.cp_at(text, e)))
      when 62 # '>'
        @buf << "\\"
      when 43 # '+'
        @buf << "\\" if nxt == 0 || self.class.space?(nxt)
      when 45 # '-'
        @buf << "\\" if nxt == 0 || self.class.space?(nxt) || rule_line?(text, i)
      when 61, 124, 58 # '=', '|', ':'
        @buf << "\\" if rule_line?(text, i)
      when 48..57
        # "1. item", "1) item": up to nine digits
        e = i + 1
        e += 1 while e < n && e - i < 9 && text.getbyte(e) >= 48 && text.getbyte(e) <= 57
        d = e < n ? text.getbyte(e) : 0
        if (d == 46 || d == 41) && (e + 1 == n || self.class.space?(self.class.cp_at(text, e + 1)))
          @buf << text.byteslice(i, e - i) << "\\" << d
          return e
        end
      end

      -1
    end

    # Whether the text from i on has only what a rule ("---"), a heading underline ("===") or the second line of a
    # table ("--- | ---") is made of.
    def rule_line?(text, i)
      text.byteslice(i, text.bytesize - i).match?(/\A[\-=_*|: \t]*\z/n)
    end

    # Whether the '[' at i starts "[ ]" or "[x]".
    def task_box?(text, i)
      n = text.bytesize
      e = i + 1
      c = e < n ? text.getbyte(e) : 0
      if c == 120 || c == 88
        e += 1
      else
        while e < n
          cp = self.class.cp_at(text, e)
          break unless self.class.space?(cp) && cp != 0

          e += self.class.char_len(text.getbyte(e)) # written as one space
        end
        return false if e == i + 1
      end
      e < n && text.getbyte(e) == 93
    end

    # Whether the '&' at i starts what looks like a character reference: "&copy;", "&#169;".
    def reference?(text, i)
      n = text.bytesize
      start = i + 1
      start += 1 if start < n && text.getbyte(start) == 35

      e = start
      while e < n && e - start < 32
        c = text.getbyte(e)
        break unless (c >= 48 && c <= 57) || ((c | 0x20) >= 97 && (c | 0x20) <= 122)

        e += 1
      end
      e > start && e < n && text.getbyte(e) == 59
    end

    # ----- tables: a table of data is written as a GitHub table, any other one as the blocks in its cells -----

    def open_table(i, container)
      return if @in_table

      brk(BLANK)
      return unless container

      if @in_heading || @cell_depth > 0 || !scan_table(i)
        push(i, K::BLOCK)
        return
      end

      @in_table = true
      @gap = true
      push(i, K::TABLE)
    end

    def close_table
      end_row if @t_row_open

      @in_table = false
      @gap = false
      clear_covered
      brk(BLANK)
    end

    def open_row(i, container)
      unless @in_table
        brk(BLANK)
        push(i, K::BLOCK) if container
        return
      end

      return if @cell_depth > 0

      end_row if @t_row_open
      begin_row(container ? @ends[i] : @t_end)
    end

    def open_cell(i, container)
      unless @in_table
        brk(BLANK)
        push(i, K::BLOCK) if container
        return
      end

      if @cell_depth > 0
        @pending_space = true
        return
      end

      begin_row(@t_end) unless @t_row_open # a cell outside any <tr>

      colspan = 1
      rowspan = 1
      colspan, rowspan = read_spans(i) if @t_spans

      # the columns a cell of a row above reaches down to
      free = first_free(@t_column)
      while @t_column < free
        @buf << "  |"
        @t_column += 1
      end

      @buf << " "
      @cell_depth = 1
      @gap = false
      @cell_prefix_base = @prefix_count
      @line_empty = true
      @block_start = false
      @pending_space = false
      @break = NONE

      if container
        push(i, K::TABLE_CELL, colspan, rowspan)
      else
        close_cell(colspan, rowspan)
      end
    end

    def close_cell(colspan, rowspan)
      close_wrappers if @wraps_opened > 0
      @pending_space = false
      @break = NONE
      @break_depth = INT_MAX

      @buf << " |"
      @buf << ("  |" * (colspan - 1)) if colspan > 1

      cover(@t_column, colspan, rowspan) if rowspan > 1
      @t_column += colspan

      @cell_depth = 0
      @gap = true
      @line_empty = false
    end

    # <caption>: a paragraph before the table.
    def open_caption(i, container)
      unless @in_table
        brk(BLANK)
        push(i, K::BLOCK) if container
        return false
      end

      return false unless container
      return true if @cell_depth > 0 || @t_row_open || @t_rows > 0 # no place for it after the rows

      @gap = false
      push(i, K::CAPTION)
      false
    end

    def begin_row(row_end)
      if @t_rows == 0 && !@t_header_row
        # a Markdown table starts with a heading row: an empty one when the table has none
        start_line
        write_cells(@t_columns, "  |")
        new_line(false)
        write_cells(@t_columns, " --- |")
        @break = LINE
      end

      start_line
      @buf << "|"
      @t_row_open = true
      @t_row_end = row_end
      @t_column = 0
      @line_empty = false
      @block_start = false
    end

    def end_row
      # every row has all the columns
      if @t_column < @t_columns
        @buf << ("  |" * (@t_columns - @t_column))
        @t_column = @t_columns
      end

      @t_row_open = false
      uncover_row(0)

      if @t_rows == 0 && @t_header_row
        new_line(false)
        write_cells(@t_columns, " --- |")
      end

      @t_rows += 1
      @break = LINE
    end

    def write_cells(count, cell)
      @buf << "|" << (cell * count)
    end

    # ----- rowspan -----

    # The first column from column on that no cell of a row above covers.
    def first_free(column)
      column += 1 while column < @covered_count && @covered[column] > 0
      column
    end

    # A cell at column also takes the place of cells in the rows below.
    def cover(column, colspan, rowspan)
      e = column + colspan
      if e > @covered_count
        @covered.fill(0, @covered_count, e - @covered_count)
        @covered_count = e
      end
      @covered.fill(rowspan, column, colspan)
    end

    # Ends a row for the cells that reach down from it and from the rows above. Returns the width of the row: width,
    # or more if a cell from above covers a column further to the right.
    def uncover_row(width)
      covered = @covered
      c = 0
      n = @covered_count
      while c < n
        if covered[c] > 0
          width = c + 1 if c >= width
          covered[c] -= 1
        end
        c += 1
      end
      width
    end

    def clear_covered
      @covered.clear
      @covered_count = 0
    end

    def read_spans(i)
      colspan = 1
      rowspan = 1

      s = scanner(i)
      while s.next?
        next if s.value_start < 0

        name = s.name
        next unless name.bytesize >= 7

        # the limits of the HTML standard
        if self.class.name_is?(name, "colspan")
          colspan = parse_span(@src.byteslice(s.value_start, s.value_length), 1000)
        elsif self.class.name_is?(name, "rowspan")
          rowspan = parse_span(@src.byteslice(s.value_start, s.value_length), 65_534)
        end
      end
      [colspan, rowspan]
    end

    def parse_span(value, max)
      # value.TrimStart(): char.IsWhiteSpace
      pos = 0
      n = value.bytesize
      while pos < n
        len = Chars.space_at(value, pos, n)
        break if len == 0

        pos += len
      end

      span = 0
      while pos < n
        c = value.getbyte(pos)
        break unless c >= 48 && c <= 57

        span = span * 10 + (c - 48)
        return max if span > max

        pos += 1
      end
      span == 0 ? 1 : span
    end

    # ----- what kind of table -----

    # The state of the scan of a table.
    class TableScan
      attr_accessor :rows, :columns, :cells, :column, :row_end, :row_cells, :row_open, :row_in_head,
                    :row_all_headings, :header_row, :blocks, :spans

      def initialize
        @rows = @columns = @cells = @column = @row_end = @row_cells = 0
        @row_open = @row_in_head = @row_all_headings = @header_row = @blocks = @spans = false
      end
    end

    SPAN = /span|\xC5\xBFpan/in # OrdinalIgnoreCase: U+017F is "s"

    # Reads the table once before it is written: how many columns it has, whether its first row is a heading row, and
    # whether it is a table of data at all. Returns false for a table that is written as plain blocks: one with a
    # table inside or with a single column (a page layout), one row of blocks, role="presentation". The rows and cells
    # are counted exactly as they are written afterwards.
    def scan_table(index)
      if @pad_budget.nil?
        # 4 per char of what is converted, as .NET counts chars (UTF-16)
        length = Chars.utf16_length(@src.byteslice(@range_start, @range_end - @range_start + 1))
        @pad_budget = 4 * length + 4096
      end

      count = @count
      table_end = @ends[index]
      cell_end = -1
      scan = TableScan.new

      j = index + 1
      while j < count
        start = @starts[j]
        break if start > table_end

        key = @keys[j]
        if key < 0
          j += 1
          next
        end

        kind = KINDS[key]
        if kind == K::INLINE
          j += 1
          next
        end

        if scan.row_open && start > scan.row_end && start > cell_end && !end_scan_row(scan)
          clear_covered
          return false
        end

        case kind
        when K::TABLE
          clear_covered
          return false

        when K::SKIP
          node_end = @ends[j]
          j += 1 while j + 1 < count && @starts[j + 1] <= node_end

        when K::TABLE_ROW
          if start >= cell_end
            if scan.row_open && !end_scan_row(scan)
              clear_covered
              return false
            end

            begin_scan_row(scan, @inner_starts[j] > 0 && @inner_ends[j] > 0 ? @ends[j] : table_end)
            parent = @parents[j]
            scan.row_in_head = parent >= 0 && @keys[parent] == THEAD_KEY
          end

        when K::TABLE_CELL
          if start >= cell_end
            begin_scan_row(scan, table_end) unless scan.row_open

            colspan = 1
            rowspan = 1
            open_end = open_tag_end(j)
            if @src.byteslice(start, open_end - start).match?(SPAN)
              colspan, rowspan = read_spans(j)
              scan.spans = true if colspan > 1 || rowspan > 1
            end

            scan.column = first_free(scan.column)
            cover(scan.column, colspan, rowspan) if rowspan > 1
            scan.column += colspan

            scan.cells += 1
            scan.row_cells += 1
            scan.row_all_headings = false if key != TH_KEY
            cell_end = @ends[j]
          end

        when K::BLOCK, K::HEADING, K::PRE, K::HR, K::LIST, K::ORDERED_LIST, K::LIST_ITEM, K::BLOCKQUOTE, K::TERM,
             K::DEFINITION
          scan.blocks = true if start < cell_end
        end
        j += 1
      end

      fits = !scan.row_open || end_scan_row(scan)
      clear_covered

      return false if !fits || scan.columns < 2 || (scan.rows == 1 && !scan.header_row && scan.blocks)

      role = attribute(index, "role")
      if role
        role = Chars.trim_space(role)
        return false if self.class.name_is?(role, "presentation") || self.class.name_is?(role, "none")
      end

      @pad_budget -= padding_cost(scan)

      @t_end = table_end
      @t_columns = scan.columns
      @t_rows = 0
      @t_column = 0
      @t_row_end = 0
      @t_row_open = false
      @t_header_row = scan.header_row
      @t_spans = scan.spans
      true
    end

    def begin_scan_row(scan, row_end)
      scan.row_open = true
      scan.row_end = row_end
      scan.column = 0
      scan.row_cells = 0
      scan.row_in_head = false
      scan.row_all_headings = true
    end

    # Ends a row of the scan. False when the table already needs more padding than the page may get: the empty cells
    # only grow from row to row, so it is written as blocks, and the scan stops here. Ending a row costs as many steps
    # as the row is wide, which is never more than its cells and empty cells: stopping at the budget keeps the scan
    # linear.
    def end_scan_row(scan)
      width = uncover_row(scan.column)
      scan.columns = width if width > scan.columns

      # the heading row: the row of a <thead>, or a first row of <th> only
      scan.header_row = scan.row_in_head || (scan.row_cells > 0 && scan.row_all_headings) if scan.rows == 0

      scan.rows += 1
      scan.row_open = false
      padding_cost(scan) <= @pad_budget
    end

    # The chars the empty cells of the table and its delimiter row add to the Markdown.
    def padding_cost(scan)
      empty = scan.rows * scan.columns - scan.cells
      empty * 3 + scan.columns * 12
    end
  end
end
