# frozen_string_literal: true

require "set"

module FastHtmlParser
  # What HtmlDocument#sanitize keeps of untrusted HTML: the tags, attributes, URL schemes and CSS properties that are
  # allowed. Every set starts with the defaults and can be changed in place; names are compared ignoring case.
  #
  # The result is written anew, never copied from the input: every kept tag is written by its lower-case name with
  # its kept attributes in double quotes, every text is escaped, and every element that is opened is closed. So a
  # browser reads the result as the sanitizer wrote it, whatever was in the input.
  #
  # Whatever is in the sets, these are never written: attributes whose name starts with "on" (event handlers),
  # "srcdoc", and the tags script, style, template, noscript, noembed, noframes, xmp, plaintext, listing, base, meta,
  # link, frame, frameset, svg and math: in a browser their content is not read as HTML, so escaping it does not make
  # it safe.
  #
  #   options = FastHtmlParser::SanitizeOptions.new(link_rel: "nofollow noopener")
  #   options.allowed_tags << "iframe"               # video embeds
  #   options.allowed_attributes << "allowfullscreen"
  #   options.allowed_attributes.delete("style")
  #   safe = FastHtmlParser::Html.sanitize(comment, options)
  #
  # Port of SanitizeOptions.cs from z3l.FastHtmlParser.
  class SanitizeOptions
    # The default tags of allowed_tags: text, lists, tables, links, images and the page sections; no forms, frames
    # or media.
    DEFAULT_TAGS = %w[
      a abbr acronym address area article aside b bdi bdo big blockquote br caption center cite code col colgroup
      data dd del details dfn dir div dl dt em figcaption figure font footer h1 h2 h3 h4 h5 h6 header hgroup hr i img
      ins kbd li main map mark menu nav ol p picture pre q rp rt ruby s samp section small source span strike strong
      sub summary sup table tbody td tfoot th thead time tr tt u ul var wbr
    ].freeze

    # The default attributes of allowed_attributes.
    DEFAULT_ATTRIBUTES = %w[
      abbr align alt axis bgcolor border cellpadding cellspacing cite class clear color cols colspan compact coords
      datetime dir face headers height href hreflang hspace id lang nowrap open rel rev reversed rowspan rules scope
      shape size sizes span src srcset start style summary target title type usemap valign value vspace width
    ].freeze

    # The default attributes of url_attributes.
    DEFAULT_URL_ATTRIBUTES = %w[
      action background cite data formaction href icon longdesc manifest ping poster profile src srcset usemap
      xlink:href
    ].freeze

    # The default schemes of allowed_schemes.
    DEFAULT_SCHEMES = %w[http https mailto tel].freeze

    # The default properties of allowed_css_properties.
    DEFAULT_CSS_PROPERTIES = %w[
      background-color border border-bottom border-bottom-color border-bottom-style border-bottom-width
      border-collapse border-color border-left border-left-color border-left-style border-left-width border-radius
      border-right border-right-color border-right-style border-right-width border-spacing border-style border-top
      border-top-color border-top-style border-top-width border-width caption-side clear color direction display
      float font font-family font-size font-style font-variant font-weight height letter-spacing line-height
      list-style-position list-style-type margin margin-bottom margin-left margin-right margin-top max-height
      max-width min-height min-width padding padding-bottom padding-left padding-right padding-top table-layout
      text-align text-decoration text-indent text-transform unicode-bidi vertical-align white-space width word-break
      word-spacing word-wrap
    ].freeze

    # The default tags of removed_with_content.
    DEFAULT_REMOVED_WITH_CONTENT = %w[
      applet audio button canvas datalist embed frame frameset iframe math noembed noframes noscript object plaintext
      script select style svg template textarea title video xmp
    ].freeze

    SETS = %i[allowed_tags allowed_attributes url_attributes allowed_schemes allowed_css_properties
              removed_with_content].freeze
    SWITCHES = %i[allow_data_attributes allow_data_images absolute_urls link_rel].freeze

    # Tags that are kept (a Set of names). A tag that is not in the set is left out, its content stays (unless the
    # tag is in removed_with_content).
    attr_accessor :allowed_tags

    # Attributes that are kept on every allowed tag.
    attr_accessor :allowed_attributes

    # Attributes that hold a URL: a value whose scheme is not in allowed_schemes is left out with its attribute
    # (javascript:, data:, vbscript:). srcset is checked URL by URL.
    attr_accessor :url_attributes

    # URL schemes that are kept. A relative URL has none and is kept.
    attr_accessor :allowed_schemes

    # CSS properties kept in a style attribute (when style is allowed). A value with url(, expression, a backslash,
    # a comment or '<' is left out with its property.
    attr_accessor :allowed_css_properties

    # Tags that are left out together with their content: script, style, forms controls with their options, frames,
    # objects, media players with their fallback text, title, svg, math. Removing a tag from this set keeps its
    # content as text; an allowed tag is kept whether it is here or not.
    attr_accessor :removed_with_content

    # Keeps data-* attributes. Default: false.
    attr_accessor :allow_data_attributes

    # Keeps images inlined in the page: a data:image/... URL (png, gif, jpeg, webp, avif, bmp, ico; not svg) in src
    # of img. Default: false.
    attr_accessor :allow_data_images

    # Relative URLs are made absolute when the document has a page URL. Default: true.
    attr_accessor :absolute_urls

    # When set, every kept link (a with href) gets this rel, in place of its own: "nofollow noopener" for links in
    # comments. Default: nil (the link's own rel, if allowed).
    attr_accessor :link_rel

    # Every set can be given as any list of names (it is copied); the switches as true / false, link_rel as a String.
    def initialize(allowed_tags: DEFAULT_TAGS, allowed_attributes: DEFAULT_ATTRIBUTES,
                   url_attributes: DEFAULT_URL_ATTRIBUTES, allowed_schemes: DEFAULT_SCHEMES,
                   allowed_css_properties: DEFAULT_CSS_PROPERTIES, removed_with_content: DEFAULT_REMOVED_WITH_CONTENT,
                   allow_data_attributes: false, allow_data_images: false, absolute_urls: true, link_rel: nil)
      @allowed_tags = Set.new(allowed_tags)
      @allowed_attributes = Set.new(allowed_attributes)
      @url_attributes = Set.new(url_attributes)
      @allowed_schemes = Set.new(allowed_schemes)
      @allowed_css_properties = Set.new(allowed_css_properties)
      @removed_with_content = Set.new(removed_with_content)
      @allow_data_attributes = allow_data_attributes
      @allow_data_images = allow_data_images
      @absolute_urls = absolute_urls
      @link_rel = link_rel
    end

    # A copy with its own sets.
    def initialize_copy(other)
      super
      SETS.each { |s| instance_variable_set(:"@#{s}", Set.new(other.public_send(s))) }
    end

    # A copy with these options changed (the keywords of new).
    def with(**changes)
      copy = dup
      changes.each do |name, value|
        if SETS.include?(name)
          copy.public_send(:"#{name}=", Set.new(value))
        elsif SWITCHES.include?(name)
          copy.public_send(:"#{name}=", value)
        else
          raise ArgumentError, "unknown option: #{name}"
        end
      end
      copy
    end

    # The options used when none are given: the defaults, never changed.
    DEFAULT = new.tap { |o| SETS.each { |s| o.public_send(s).freeze } }.freeze

    # @api private The options of a call: options (nil for the defaults) with the keywords changed.
    def self.resolve(options, changes)
      if changes.empty?
        return DEFAULT if options.nil?
        raise ArgumentError, "options must be a SanitizeOptions" unless options.is_a?(SanitizeOptions)

        return options
      end
      (options || DEFAULT).with(**changes)
    end
  end

  # @api private SanitizeOptions read once per call: the known tags as flags by tag key, the sets as hashes of their
  # names folded to one case. Made anew for each call (but the defaults), so a change of the options is seen by the
  # next one. Port of SanitizerPolicy.cs.
  class SanitizerPolicy
    KEYS = TagNames::KEYS
    NAMES = TagNames::NAMES

    # Never written, whatever the options say: a browser does not read their content as HTML (raw text, foreign
    # content, a template), or they change how the rest of the page is read (base, meta, link).
    FORBIDDEN = %w[script style template noscript noembed noframes xmp plaintext base meta link frame frameset svg math
                   !-- !doctype ?xml listing].map { |n| KEYS.fetch(n) }.freeze

    attr_reader :allowed, :removed, :allowed_tags, :removed_tags, :attributes, :url_attributes, :schemes,
                :css_properties, :data_attributes, :data_images, :absolute_urls, :link_rel
    attr_accessor :lazy_images # used by the article extractor: lazy images get their real address

    def self.for(options)
      return new(options) unless options.equal?(SanitizeOptions::DEFAULT)

      @default ||= new(options).freeze
    end

    def initialize(options)
      @allowed_tags = names(options.allowed_tags)
      @removed_tags = names(options.removed_with_content)
      @attributes = names(options.allowed_attributes)
      @url_attributes = names(options.url_attributes)
      @schemes = names(options.allowed_schemes)
      @css_properties = names(options.allowed_css_properties)
      @data_attributes = options.allow_data_attributes ? true : false
      @data_images = options.allow_data_images ? true : false
      @absolute_urls = options.absolute_urls ? true : false
      rel = options.link_rel.nil? ? nil : Chars.trim_space(Chars.b(options.link_rel))
      @link_rel = rel.nil? || rel.empty? ? nil : rel.dup.freeze
      @lazy_images = false

      @allowed = Array.new(NAMES.size, false)
      @removed = Array.new(NAMES.size, false)
      @allowed_tags.each_key { |n| (k = KEYS[n]) && (@allowed[k] = true) }
      @removed_tags.each_key { |n| (k = KEYS[n]) && (@removed[k] = true) }
      FORBIDDEN.each { |k| @allowed[k] = false }
    end

    # Whether a custom tag (a name that is not a known tag) is kept: it is in the set and is a plain name.
    def allows_custom?(name)
      @allowed_tags.key?(SanitizerPolicy.fold(name)) && name.match?(/\A[A-Za-z][A-Za-z0-9-]*\z/n)
    end

    # Whether a custom tag is left out with its content.
    def removes_custom?(name)
      @removed_tags.key?(SanitizerPolicy.fold(name))
    end

    # A name folded to one case, so that two names that .NET's OrdinalIgnoreCase finds equal fold to the same: ASCII
    # letters to lower case, other chars to their (one char) upper case, and to lower case when that is ASCII
    # ("ſ" and "s" are the same, as are "ı" and "i").
    def self.fold(name)
      return name.downcase(:ascii) if name.ascii_only?

      u = name.dup.force_encoding(Encoding::UTF_8)
      return name.b.downcase(:ascii) unless u.valid_encoding?

      u.each_char.map do |c|
        next c.downcase(:ascii) if c.ascii_only?

        up = c.upcase
        next c if up.length != 1

        up.ascii_only? ? up.downcase(:ascii) : up
      end.join.b
    end

    private

    def names(set)
      h = {}
      set.each { |n| h[SanitizerPolicy.fold(Chars.b(n.to_s))] = true }
      h.freeze
    end
  end

  # @api private Writes the allowed part of a document anew, in one pass over the tag list. Port of
  # SanitizerWriter.cs from z3l.FastHtmlParser.
  #
  # Nothing of the input is copied as it is: a kept tag is written by its lower-case name with its kept attributes in
  # double quotes (their values decoded, checked and escaped), every text is decoded and escaped, comments and what is
  # left of markup in the text (end tags, a tag cut off) are dropped, and every element that is opened is closed where
  # the parser ended it. A browser therefore reads the result as it was written, whatever the parser made of the
  # input: the result has only allowed tags, and no text in it can start markup.
  #
  # Everything here is binary UTF-8 and positions are byte offsets.
  class SanitizerWriter
    KEYS = TagNames::KEYS
    NAMES = TagNames::NAMES
    FLAGS = Parser::FLAGS
    RULES = Parser::RULES
    P_RULE = Parser::P_RULE
    F_VOID = Parser::F_VOID
    F_CLOSES_P = Parser::F_CLOSES_P
    COMMENT = KEYS["!--"]
    DOCTYPE = KEYS["!doctype"]
    XML_DECLARATION = KEYS["?xml"]
    TABLE = KEYS["table"]
    A = KEYS["a"]
    IMG = KEYS["img"]
    TABLE_PARTS = Array.new(NAMES.size, false)
    %w[tr td th tbody thead tfoot caption col colgroup].each { |n| TABLE_PARTS[KEYS[n]] = true }
    TABLE_PARTS.freeze

    # How many open elements end_implied looks through for the one to end. The parser nests at most 512 deep; the
    # bound keeps markup nested deeper than that, or open elements that are not nested (thousands of unclosed
    # <font>), from making the pass quadratic.
    MAX_IMPLIED_SCAN = 1024
    # The names of the attributes written in a tag are remembered up to this many, as in .NET.
    MAX_WRITTEN = 32

    INT_MAX = 2_147_483_647

    MARKUP_OR_REF = /[<&>]/n
    CR = "\r"
    CRS = /\r\n?/n
    LONE_CR = /\r(?!\n)/n
    LF = "\n"
    NBSP = "\xC2\xA0".b.freeze
    # what may need escaping in a value; \xC2 is the start of U+00A0 (ESCAPED finds what does)
    ATTRIBUTE_SPECIAL = /[&<>"\x00\xC2]/n
    ESCAPED = /[&<>"\x00]|\xC2\xA0/n
    ESCAPES = { "&" => "&amp;", "<" => "&lt;", ">" => "&gt;", '"' => "&quot;", "\xC2\xA0".b => "&nbsp;",
                "\0" => "\xEF\xBF\xBD".b }.freeze
    ATTRIBUTE_NAME = /\A[A-Za-z][A-Za-z0-9\-_:.]*\z/n
    CSS_NAME = /\A[A-Za-z-]+\z/n
    CSS_PLAIN = %r{\A[A-Za-z0-9 #%.,()\-+!/_'"]*\z}n
    CSS_PLAIN_UNICODE = %r{\A(?:[A-Za-z0-9 #%.,()\-+!/_'"]|[\u0080-\uFFFF&&\p{L}])*\z}
    FORBIDDEN_CSS = %w[url image expression element( paint( binding behavior javascript vbscript src(].freeze
    DATA_IMAGE_TYPES = %w[image/png image/gif image/jpeg image/jpg image/webp image/avif image/bmp image/x-icon
                          image/vnd.microsoft.icon].freeze
    LINE_BREAKS = /[\t\n\r]/n
    LAZY_NAMES = %w[data-src data-original data-lazy-src data-lazy data-url data-hi-res-src].freeze
    PLACEHOLDERS = %w[blank placeholder loading lazy spacer pixel].freeze

    # The whole document, sanitized.
    def self.sanitize_document(doc, options)
      src = doc.source_bytes
      # A page that starts with "<?xml" is parsed as XML, without the rules by which HTML closes tags (a <p> before a
      # <div>). A browser reads the result as HTML, and there "<?xml ...>" is a comment: so is "<!xml ...>", which
      # keeps the parser in HTML.
      start = 0
      n = src.bytesize
      loop do
        if (w = Chars.space_at(src, start, n)) > 0
          start += w
        elsif src.byteslice(start, 3) == HtmlDocument::BOM
          start += 3
        else
          break
        end
      end
      if Chars.starts_with_fold?(src, start, "<?xml")
        html = src.byteslice(0, start + 1) << "!" << src.byteslice(start + 2, n - start - 2)
        return sanitize_document(HtmlDocument.parse(html, doc.url_bytes), options)
      end

      writer = new(doc, SanitizerPolicy.for(options), n)
      writer.write(0, 0, INT_MAX)
      writer.result
    end

    # The tag with its content, sanitized.
    def self.sanitize_node(node, options)
      writer = new(node.doc, SanitizerPolicy.for(options), node.end - node.start + 1)
      writer.write(node.index, node.start, node.end)
      writer.result
    end

    def initialize(doc, policy, capacity)
      @doc = doc
      @src = doc.source_bytes
      @src_len = @src.bytesize
      @policy = policy
      @keys = doc.keys
      @customs = doc.customs
      @starts = doc.starts
      @ends = doc.ends
      @inner_starts = doc.inner_starts
      @inner_ends = doc.inner_ends
      @count = doc.size
      @buf = String.new(capacity: capacity.clamp(256, 1 << 20), encoding: Encoding::BINARY)
      @attr_ss = nil

      # the open elements
      @f_end = []
      @f_inner_end = []
      @f_key = []
      @f_name = []
      @f_closed = [] # its end tag is already written: a tag the browser ends there was written inside it
      @frame_count = 0
      @open_tables = 0 # written <table> elements that are open: the parts of a table are kept only in one
      @open_by_key = Array.new(NAMES.size, 0) # per tag key, the written elements that are open and not ended early

      @page_read = false
      @page_base = nil
      @page_site = nil
      @page_folder = nil
    end

    def result
      return +"" if @buf.empty?

      Chars.u(Chars.scrub(@buf))
    end

    # Writes raw markup the caller made (used by the article extractor for its wrapper).
    def append_raw(markup)
      @buf << markup.b
    end

    # source[start..end_]: first is the first tag that starts in it. Tags marked in excluded are left out with their
    # content; a kept tag with a name in renames is written by that name (it must be an allowed one).
    def write(first, start, end_, excluded = nil, renames = nil)
      count = @count
      starts = @starts
      ends = @ends
      keys = @keys
      policy = @policy
      allowed = policy.allowed
      end_ = @src_len - 1 if end_ >= @src_len
      return if start > end_

      base_frames = @frame_count
      pos = start

      i = first
      while i < count
        tag_start = starts[i]
        break if tag_start > end_

        pos = close(pos) while @frame_count > base_frames && @f_end[@frame_count - 1] < tag_start
        text(pos, tag_start)

        inner_start = @inner_starts[i]
        container = inner_start > 0 && @inner_ends[i] > 0
        pos = container ? inner_start : ends[i] + 1

        key = keys[i]
        custom = key < 0 ? @customs[i] : nil
        if (excluded && excluded[i]) || !element?(key, custom)
          skip = true
        elsif (key >= 0 ? allowed[key] : policy.allows_custom?(custom)) && (@open_tables > 0 || key < 0 || !TABLE_PARTS[key])
          renamed = renames && renames[i]
          name = renamed || (key >= 0 ? NAMES[key] : custom)
          name_key = key
          if key >= 0 && renamed
            k = Parser.lookup_tag(renamed)
            name_key = k if k >= 0
          end
          end_implied(name_key, base_frames)
          open_tag(name, key, i)

          if key >= 0 && FLAGS[key] & F_VOID != 0
            skip = true # nothing is written inside a void element
          elsif container
            push(ends[i], @inner_ends[i], name, name_key)
            @open_tables += 1 if name_key == TABLE
            skip = false
          else
            # not closed and with no content (<p> at the end of the page, <div/>): closed right away
            @buf << "</" << name << ">"
            skip = true
          end
        else
          # left out; its content stays unless it is one of the tags removed with it
          skip = key >= 0 ? policy.removed[key] : policy.removes_custom?(custom)
        end

        if skip
          node_end = ends[i]
          pos = node_end + 1 if pos < node_end + 1
          i += 1 while i + 1 < count && starts[i + 1] <= node_end
        end
        i += 1
      end

      pos = close(pos) while @frame_count > base_frames
      text(pos, end_ + 1)
    end

    private

    # An element: not a comment, doctype, XML declaration or other "!..." / "?..." markup.
    def element?(key, custom)
      if key >= 0
        key != COMMENT && key != DOCTYPE && key != XML_DECLARATION
      else
        !custom.nil? && !custom.empty? && custom.getbyte(0) != 33 && custom.getbyte(0) != 63
      end
    end

    # Writes the end tags that a browser puts before a tag of key: a block ends an open <p>, an <li> the open <li>,
    # with the elements inside them. The parser ended them already, unless a tag between them that stops the rule (a
    # <td> out of a table, a <button>) is left out of the result: then they are ended here, as a browser that reads
    # the result will end them.
    def end_implied(key, base_frames)
      return if key < 0

      end_implied_by(P_RULE, base_frames) if FLAGS[key] & F_CLOSES_P != 0 && any_open?(P_RULE.k)
      rule = RULES[key]
      end_implied_by(rule, base_frames) if rule && any_open?(rule.k)
    end

    # Whether an element of one of these tags is open: mostly none is, and the stack is not looked through.
    def any_open?(keys)
      keys.any? { |k| @open_by_key[k] > 0 }
    end

    def end_implied_by(rule, base_frames)
      targets = rule.t
      stops = rule.s
      last = [base_frames, @frame_count - MAX_IMPLIED_SCAN].max
      j = @frame_count - 1
      while j >= last
        fk = @f_key[j]
        if @f_closed[j] || fk < 0
          j -= 1
          next
        end
        if targets[fk]
          k = @frame_count - 1
          while k >= j
            unless @f_closed[k]
              @f_closed[k] = true
              ik = @f_key[k]
              @open_by_key[ik] -= 1 if ik >= 0
              @open_tables -= 1 if ik == TABLE
              @buf << "</" << @f_name[k] << ">"
            end
            k -= 1
          end
          return
        end
        return if stops[fk]

        j -= 1
      end
    end

    def push(end_, inner_end, name, key)
      n = @frame_count
      @f_end[n] = end_
      @f_inner_end[n] = inner_end
      @f_name[n] = name
      @f_key[n] = key
      @f_closed[n] = false
      @frame_count = n + 1
      @open_by_key[key] += 1 if key >= 0
    end

    def close(pos)
      n = (@frame_count -= 1)
      text(pos, @f_inner_end[n] + 1)
      unless @f_closed[n]
        key = @f_key[n]
        @open_by_key[key] -= 1 if key >= 0
        @open_tables -= 1 if key == TABLE
        @buf << "</" << @f_name[n] << ">"
      end
      e = @f_end[n] + 1
      pos > e ? pos : e
    end

    # ----- text -----

    # source[from, to) as text: what is left of markup in it (end tags, a tag the parser did not record, a tag cut
    # off at the end) is dropped, character references are decoded, and '&', '<', '>' and U+00A0 are written as
    # references.
    def text(from, to)
      to = @src_len if to > @src_len
      return if to <= from

      t = @src.byteslice(from, to - from)
      unless t.match?(MARKUP_OR_REF)
        plain(t)
        return
      end

      buf = @buf
      n = t.bytesize
      i = 0
      while i < n
        special = t.index(MARKUP_OR_REF, i)
        if special.nil?
          plain(t.byteslice(i, n - i))
          return
        end
        plain(t.byteslice(i, special - i)) if special > i
        i = special

        c = t.getbyte(i)
        if c == 60 # '<'
          if Parser.markup_start?(t, i, n)
            close = t.index(">", i + 1)
            return if close.nil? # an unfinished tag: the rest is markup

            i = close + 1
            next
          end
          buf << "&lt;"
        elsif c == 38 # '&'
          decoded, consumed = Decode.decode_reference(t, i + 1)
          if consumed > 0
            append_escaped(decoded)
            i += consumed + 1
            next
          end
          buf << "&amp;"
        else # '>'
          buf << "&gt;"
        end
        i += 1
      end
    end

    # Text with no markup or reference in it: a browser reads CR LF and a lone CR as LF; U+00A0 is written as a
    # reference.
    def plain(s)
      s = s.match?(LONE_CR) ? s.gsub(CRS, LF) : s.delete(CR) if s.include?(CR)
      s = s.gsub(NBSP, "&nbsp;") if s.include?(NBSP)
      @buf << s
    end

    def append_escaped(s)
      if s.match?(ATTRIBUTE_SPECIAL)
        @buf << s.gsub(ESCAPED, ESCAPES)
      else
        @buf << s
      end
    end

    # ----- tags and attributes -----

    def open_tag_end(i)
      @inner_starts[i] > 0 && @inner_ends[i] > 0 ? @inner_starts[i] - 1 : @ends[i]
    end

    def scanner(i)
      AttrScanner.at(@src, @starts[i], open_tag_end(i), @attr_ss ||= StringScanner.new(@src))
    end

    def open_tag(name, key, i)
      buf = @buf
      buf << "<" << name

      policy = @policy
      is_link = key == A
      is_image = key == IMG
      has_href = false
      link_rel = policy.link_rel

      # The names written, to write each one once: a browser keeps the first of the same name.
      written = []

      lazy_source = is_image && policy.lazy_images ? lazy_source(i) : nil

      # most tags have no attributes: "<" and the name are all of the opening tag
      s = open_tag_end(i) == @starts[i] + 1 + (key >= 0 ? NAMES[key] : @customs[i]).bytesize ? nil : scanner(i)
      while s&.next?
        raw_name = s.name
        next unless raw_name.match?(ATTRIBUTE_NAME)

        name = raw_name.downcase(:ascii)
        next if name.start_with?("on") # event handlers
        next if name == "srcdoc"
        next if is_link && link_rel && name == "rel"

        data = name.bytesize > 5 && name.start_with?("data-")
        next if !(data && policy.data_attributes) && !policy.attributes.key?(name)
        next if written.include?(name)

        value_start = s.value_start
        raw_value = value_start >= 0 ? @src.byteslice(value_start, s.value_length) : nil
        if is_image && lazy_source && name == "src"
          value = check_url(lazy_source, true)
          next if value.nil?
        elsif name == "style"
          value = raw_value.nil? ? nil : sanitize_style(decode(raw_value))
          next if value.nil? || value.empty?
        elsif policy.url_attributes.key?(name)
          next if raw_value.nil?

          value = name == "srcset" ? check_srcset(decode(raw_value)) : check_url(decode(raw_value), is_image && name == "src")
          next if value.nil?

          has_href = true if is_link && name == "href"
        else
          value = raw_value.nil? ? nil : decode(raw_value)
        end

        written << name if written.size < MAX_WRITTEN
        write_attribute(name, value)
      end

      if lazy_source && !written.include?("src") && (lazy = check_url(lazy_source, true))
        write_attribute("src", lazy)
      end

      write_attribute("rel", link_rel) if is_link && has_href && link_rel

      buf << ">"
    end

    def write_attribute(name, value)
      buf = @buf
      buf << " " << name
      return if value.nil?

      buf << '="'
      if value.match?(ATTRIBUTE_SPECIAL)
        buf << value.gsub(ESCAPED, ESCAPES)
      else
        buf << value
      end
      buf << '"'
    end

    def decode(raw)
      Decode.needs_decoding?(raw) ? Decode.decode(raw, true) : raw
    end

    # The address of a lazy image (data-src, data-original, ...) when its src is missing or a placeholder (a data:
    # URL, a "blank" or "loading" picture). Nil when the image has its own.
    def lazy_source(i)
      src = nil
      lazy = nil
      s = scanner(i)
      while s.next?
        next if s.value_start < 0 || s.value_length == 0

        name = s.name.downcase(:ascii)
        value = @src.byteslice(s.value_start, s.value_length)
        if name == "src"
          src ||= decode(value)
        elsif lazy.nil? && LAZY_NAMES.include?(name)
          decoded = Chars.trim_space(decode(value))
          lazy = decoded if !decoded.empty? && !Chars.starts_with_fold?(decoded, 0, "data:")
        end
      end

      return nil if lazy.nil?

      src = Chars.trim_space(src) unless src.nil?
      return lazy if src.nil? || src.empty?

      folded = SanitizerPolicy.fold(src)
      placeholder = Chars.starts_with_fold?(src, 0, "data:") || PLACEHOLDERS.any? { |p| folded.include?(p) }
      placeholder ? lazy : nil
    end

    # ----- URLs -----

    # The URL to write, or nil to leave the attribute out: a URL with a scheme must have an allowed one; a relative
    # URL is kept, made absolute when the options ask for it and the page has an address.
    def check_url(decoded, image_source)
      # As a browser reads a URL: no leading and trailing C0 controls and spaces, no tabs and line breaks anywhere.
      value = trim_controls(decoded)
      value = value.gsub(LINE_BREAKS, "") if value.match?(LINE_BREAKS)
      return value if value.empty?

      kind, colon = scheme(value)
      case kind
      when :invalid
        nil
      when :present
        scheme = value.byteslice(0, colon)
        return value if @policy.schemes.key?(scheme.downcase(:ascii))
        return value if image_source && @policy.data_images && scheme.casecmp?("data") && data_image?(value)

        nil
      else
        @policy.absolute_urls ? absolute(value) : value
      end
    end

    def trim_controls(s)
      n = s.bytesize
      a = 0
      a += 1 while a < n && s.getbyte(a) <= 32
      e = n
      e -= 1 while e > a && s.getbyte(e - 1) <= 32
      a == 0 && e == n ? s : s.byteslice(a, e - a)
    end

    # A scheme is letters, digits, '+', '-' and '.' after a letter, up to a ':' that comes before any '/', '?' or
    # '#'. A ':' there after anything else makes the URL invalid here (left out), so no browser can read a scheme in
    # it. Returns [:relative | :present | :invalid, the position of the ':'].
    def scheme(url)
      c = url.getbyte(0)
      plain = (c | 0x20) >= 97 && (c | 0x20) <= 122
      i = 0
      n = url.bytesize
      while i < n
        c = url.getbyte(i)
        return [plain && i > 0 ? :present : :invalid, i] if c == 58 # ':'
        return [:relative, -1] if c == 47 || c == 63 || c == 35 # '/', '?', '#'

        unless (c >= 48 && c <= 57) || ((c | 0x20) >= 97 && (c | 0x20) <= 122) || c == 43 || c == 45 || c == 46
          plain = false
        end
        i += 1
      end
      [:relative, -1]
    end

    def data_image?(url)
      DATA_IMAGE_TYPES.any? do |type|
        len = prefix_ignoring_case(url, 5, type)
        len && (c = url.getbyte(5 + len)) && (c == 59 || c == 44)
      end
    end

    # The byte length of the prefix of s[at..] that equals word (ASCII) by .NET's OrdinalIgnoreCase, or nil.
    def prefix_ignoring_case(s, at, word)
      return word.bytesize if Chars.starts_with_fold?(s, at, word)

      head = s.byteslice(at, word.bytesize * 4)
      return nil if head.nil? || head.ascii_only?

      u = head.dup.force_encoding(Encoding::UTF_8)
      chars = u.each_char.first(word.length)
      return nil if chars.size < word.length || !chars.all?(&:valid_encoding?)

      prefix = chars.join.b
      SanitizerPolicy.fold(prefix) == word.downcase(:ascii) ? prefix.bytesize : nil
    end

    def absolute(relative)
      read_page unless @page_read
      return relative if @page_base.nil?

      prefix = plain_path?(relative) ? (relative.getbyte(0) == 47 ? @page_site : @page_folder) : nil
      absolute = prefix ? prefix + relative : Links.resolve_link(relative, @page_base)
      # made from the page's own address, so its scheme is the page's: still checked, as every other one is
      kind, colon = scheme(absolute)
      kind == :present && @policy.schemes.key?(absolute.byteslice(0, colon).downcase(:ascii)) ? absolute : relative
    end

    def read_page
      @page_read = true
      @page_base = @doc.base
      @page_site, @page_folder = @doc.page_prefixes if @page_base
    end

    # A link that is made absolute by putting it after the address of the site or of the folder of the page (see
    # MarkdownConverter#plain_path?).
    def plain_path?(link)
      first = link.getbyte(0)
      return false unless first == 47 || (first >= 48 && first <= 57) || ((first | 0x20) >= 97 && (first | 0x20) <= 122)

      last = link.getbyte(-1)
      last != 46 && last != 63 && last != 35 && link.match?(MarkdownConverter::PLAIN_PATH) &&
        !link.match?(MarkdownConverter::NOT_PLAIN)
    end

    # The candidates of a srcset with an allowed URL, joined with ", "; nil when none is left.
    def check_srcset(srcset)
      parts = []
      s = srcset
      n = s.bytesize
      i = 0
      while i < n
        loop do
          break if i >= n

          if s.getbyte(i) == 44
            i += 1
          elsif (w = Chars.space_at(s, i, n)) > 0
            i += w
          else
            break
          end
        end
        break if i >= n

        url_start = i
        i += 1 while i < n && Chars.space_at(s, i, n) == 0
        url = s.byteslice(url_start, i - url_start)
        descriptor = nil
        if url.end_with?(",")
          url = url.sub(/,+\z/n, "")
        else
          descriptor_start = i
          i += 1 while i < n && s.getbyte(i) != 44
          descriptor = Chars.trim_space(s.byteslice(descriptor_start, i - descriptor_start))
        end

        next if url.empty?
        # a data: URL holds commas: its candidate cannot be split from the next one safely
        return parts.empty? ? nil : parts.join(", ") if Chars.starts_with_fold?(url, 0, "data:")

        checked = check_url(url, false)
        next if checked.nil? || checked.empty?

        parts << (descriptor.nil? || descriptor.empty? ? checked : "#{checked} #{descriptor}".b)
      end
      parts.empty? ? nil : parts.join(", ")
    end

    # ----- CSS -----

    # The declarations of a style attribute with an allowed property and a plain value, as "name: value; ...". A
    # value is plain when it has no backslash (no CSS escapes), no comment, no '<', no ';' in quotes, its quotes are
    # paired, and it calls no function that loads or runs something (url, image, expression, ...).
    def sanitize_style(css)
      return nil if css.empty?

      kept = nil
      css.split(";", -1).each do |declaration|
        colon = declaration.index(":")
        next if colon.nil? || colon == 0

        name = Chars.trim_space(declaration.byteslice(0, colon))
        value = Chars.trim_space(declaration.byteslice(colon + 1, declaration.bytesize - colon - 1))
        next if name.empty? || value.empty? || !name.match?(CSS_NAME)

        name = name.downcase(:ascii)
        next if !@policy.css_properties.key?(name) || !plain_css_value?(value)

        (kept ||= []) << "#{name}: #{value}".b
      end
      kept&.join("; ")
    end

    def plain_css_value?(value)
      unless value.match?(CSS_PLAIN)
        u = value.dup.force_encoding(Encoding::UTF_8)
        return false unless u.valid_encoding? && u.match?(CSS_PLAIN_UNICODE)
      end
      return false if value.count("'").odd? || value.count('"').odd?
      return false if value.include?("/*")

      folded = SanitizerPolicy.fold(value)
      FORBIDDEN_CSS.none? { |f| folded.include?(f) }
    end
  end
end
