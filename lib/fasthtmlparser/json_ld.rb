# frozen_string_literal: true

module FastHtmlParser
  # Where on the page a StructuredItem was written. Every source gives its items in one form, that of JSON-LD (see
  # StructuredItem#value), so code that reads them does not depend on the source. This version reads JSON-LD;
  # microdata and Open Graph come later with calls of their own, and json_ld keeps giving JSON-LD only.
  module StructuredDataSource
    # A <script type="application/ld+json"> block.
    JSON_LD = :json_ld
    # Microdata: itemscope, itemtype and itemprop attributes. Not read yet.
    MICRODATA = :microdata
    # Open Graph and the like: <meta property="og:..."> tags. Not read yet.
    OPEN_GRAPH = :open_graph
  end

  # A block of structured data that could not be read, even after the usual mistakes of sites were put right.
  class StructuredDataError
    # The kind of the block (StructuredDataSource).
    attr_reader :source
    # Where the block starts in the page: the byte offset of "<script".
    attr_reader :position
    # What is wrong, as the JSON reader said it.
    attr_reader :message

    # @api private
    def initialize(source, position, message)
      @source = source
      @position = position
      @message = message
    end

    def to_s
      "#{@source} at #{@position}: #{@message}"
    end

    alias inspect to_s
  end

  # The structured data of a page (schema.org and the like): the items it describes, such as a product with its
  # offers, a breadcrumb list, an article or an organization, as HtmlDocument#json_ld read them.
  #
  # #items are the items at the top of the blocks: an array and a "@graph" are opened, so a page with
  # {"@graph":[{"@type":"WebPage"},{"@type":"Product"}]} gives two items. The items inside them (the offers of a
  # product, its brand) are read with StructuredItem#items or found anywhere with #find_all.
  #
  # A block that is not JSON even after the usual mistakes are put right (raw line breaks and \' in strings, trailing
  # commas and semicolons, comments, CDATA, several objects one after another) is left out and named in #errors;
  # nothing is raised.
  #
  #   data = FastHtmlParser.parse(html, url).json_ld
  #   if (product = data.find("Product"))
  #     offer = product.item("offers")
  #     puts "#{product.string('name')}: #{offer&.decimal('price')} #{offer&.string('priceCurrency')}"
  #   end
  class StructuredData
    MAX_DEPTH = 64

    # The items at the top of the blocks, in the order of the page (StructuredItem).
    attr_reader :items
    # The blocks that could not be read (StructuredDataError).
    attr_reader :errors
    # @api private The parsed page URL, or nil.
    attr_reader :page_base

    # @api private
    def initialize(items, errors, page_base)
      @items = items.freeze
      @errors = errors.freeze
      @page_base = page_base
      @ids = nil
      items.each { |item| item.owner = self }
    end

    # No items and no errors.
    EMPTY = new([], [], nil).freeze

    # Every item of the type, at the top or inside another one (a Product in the mainEntity of a WebPage, the Offer
    # items of a product), in the order of the page. The type is compared without the schema.org prefix and the
    # case: "product" finds "https://schema.org/Product", but not "ProductGroup".
    def find_all(type)
      raise ArgumentError, "type is nil" if type.nil?

      type = StructuredItem.fold(StructuredItem.short_type(type.to_s))
      found = []
      @items.each { |item| walk(item.value, item, 0, found, type) }
      found
    end

    # The first item of the type, at the top or inside another one; nil when there is none. See #find_all.
    def find(type)
      find_all(type).first
    end

    # The item with this "@id", at the top or inside another one, as it is written (no address is made absolute).
    # A reference (an object with only "@id") does not count. nil when there is none.
    def find_by_id(id)
      raise ArgumentError, "id is nil" if id.nil?
      return nil if @items.empty?

      @ids ||= begin
        ids = {}
        @items.each { |item| index(item.value, item, 0, ids) }
        ids
      end
      @ids[id.to_s]
    end

    def inspect
      "#<FastHtmlParser::StructuredData items=#{@items.size} errors=#{@errors.size}>"
    end

    private

    def walk(element, top, depth, found, type)
      return if depth > MAX_DEPTH

      if element.is_a?(Array)
        element.each { |v| walk(v, top, depth + 1, found, type) }
        return
      end
      return unless element.is_a?(JsonObject)

      found << (depth.zero? ? top : top.nested(element)) if StructuredItem.type?(element, type)
      element.each do |name, value|
        walk(value, top, depth + 1, found, type) unless skipped?(name)
      end
    end

    def index(element, top, depth, ids)
      return if depth > MAX_DEPTH

      if element.is_a?(Array)
        element.each { |v| index(v, top, depth + 1, ids) }
        return
      end
      return unless element.is_a?(JsonObject)

      id = StructuredItem.id_of(element)
      ids[id] ||= (depth.zero? ? top : top.nested(element)) if id && !StructuredItem.reference?(element)
      element.each do |name, value|
        index(value, top, depth + 1, ids) unless skipped?(name)
      end
    end

    # "@graph" was opened into items of its own; "@context" holds no items
    def skipped?(name)
      name == "@context" || name == "@graph"
    end
  end

  # One item of the structured data of a page: a product, an offer, a breadcrumb list, an article, a person... with
  # its properties as the page wrote them.
  #
  # #value is the item in the form of JSON-LD, whatever the source: a JsonObject with "@type", maybe "@id", and its
  # properties, where an item inside it is an object and a property given more than once is an array.
  #
  # Sites write the same thing in different ways: a price as 1990 or "1990", one image as a string and several as an
  # array, a brand as "Apple" or {"@type":"Brand","name":"Apple"}. The getters take each of these: a number and a
  # string give the same #string and #decimal, an array gives its first value, and #items follows an {"@id":...}
  # reference to the item with that id. Read through them rather than through #value.
  class StructuredItem
    SCHEMA_PREFIXES = ["https://schema.org/", "http://schema.org/", "https://www.schema.org/", "http://www.schema.org/",
                       "schema:"].freeze

    # The types ("@type") without the schema.org prefix: "https://schema.org/Product" gives "Product". Empty when the
    # item has none. A type of another vocabulary is kept whole.
    attr_reader :types
    # The "@id" as it is written (often an address or "#product"); nil when there is none.
    attr_reader :id
    # Where the item was written (StructuredDataSource).
    attr_reader :source
    # Where its block starts in the page: the byte offset of "<script". An item inside another one has the position
    # of that one.
    attr_reader :position
    # The item as a JsonObject, in the form of JSON-LD.
    attr_reader :value
    # @api private
    attr_accessor :owner

    # @api private
    def initialize(value, source, position, owner = nil)
      @value = value
      @source = source
      @position = position
      @owner = owner
      @types = StructuredItem.types_of(value).freeze
      @id = StructuredItem.id_of(value)
    end

    # Whether the item is of the type, compared without the schema.org prefix and the case. Only the type itself: a
    # NewsArticle is not an Article here.
    def is?(type)
      raise ArgumentError, "type is nil" if type.nil?

      type = StructuredItem.fold(StructuredItem.short_type(type.to_s))
      @types.any? { |t| StructuredItem.fold(t) == type }
    end

    # Whether the item has the property, whatever its value.
    def has?(property)
      @value.is_a?(JsonObject) && @value.key?(property.to_s)
    end

    # The raw value of the property (the last one when it is given more than once), or nil.
    def [](property)
      get(property)
    end

    # The value of the property as text: a string trimmed and with HTML entities decoded (sites put &amp; and &nbsp;
    # into JSON), a number as it is written, "true" or "false"; the first one of an array; the "@value" of a value
    # object. nil when the property is missing, empty or an item.
    def string(property)
      v = get(property)
      v.nil? ? nil : StructuredItem.text(v)
    end

    # Every value of the property as text (see #string): one for a single value, those of an array, none when missing.
    def strings(property)
      v = get(property)
      return [] if v.nil?
      return [StructuredItem.text(v)].compact unless v.is_a?(Array)

      v.filter_map { |item| StructuredItem.text(item) }
    end

    # The value of the property as a number (BigDecimal): a JSON number, or a string such as "1990", "1 990,50" or
    # "1,990.50" (spaces and the thousands separator are dropped). The first one of an array. nil when the property
    # is missing or is not a number. Needs the bigdecimal gem (bundled with Ruby; under Bundler on Ruby 3.4+ add it
    # to the Gemfile); #decimal_text needs nothing.
    def decimal(property)
      text = decimal_text(property)
      return nil if text.nil?

      require "bigdecimal" unless defined?(::BigDecimal)
      BigDecimal(text)
    end

    # The number of #decimal as .NET writes the decimal: the digits as read, the scale kept ("1.50", "1990", "-5").
    def decimal_text(property)
      v = get(property)
      return nil if v.nil?

      dec = StructuredItem.number(v)
      dec && NetDecimal.to_s(dec).force_encoding(Encoding::UTF_8)
    end

    # The value of the property as an address, made absolute against the address of the page when it has one: a
    # string, or the "url", "contentUrl" or "@id" of an item (an ImageObject). The first one of an array. nil when
    # missing.
    def url(property)
      v = get(property)
      v.nil? ? nil : url_of(v)
    end

    # Every address of the property (see #url), such as all the images of a product.
    def urls(property)
      v = get(property)
      return [] if v.nil?
      return [url(property)].compact unless v.is_a?(Array)

      v.filter_map { |item| url_of(item) }
    end

    # The first item of the property (see #items); nil when there is none.
    def item(property)
      items(property).first
    end

    # The items of the property: one for an object, those of an array. A reference ({"@id":"#offer"}) gives the item
    # with that id on the page when there is one. Strings and numbers are not items: read them with #string.
    def items(property)
      v = get(property)
      return [target(v)] if v.is_a?(JsonObject)
      return [] unless v.is_a?(Array)

      v.filter_map { |item| target(item) if item.is_a?(JsonObject) }
    end

    # The types and the id.
    def to_s
      (@types.empty? ? "(no type)" : @types.join(", ")) + (@id.nil? ? "" : " #{@id}")
    end

    def inspect
      "#<FastHtmlParser::StructuredItem #{self}>"
    end

    # @api private
    def nested(value)
      StructuredItem.new(value, @source, @position, @owner)
    end

    private

    def url_of(value)
      u = case value
          when String then StructuredItem.text(value)
          when JsonObject then object_url(value)
          when Array then first_url(value)
          end
      u && resolve(u)
    end

    def get(property)
      raise ArgumentError, "property is nil" if property.nil?

      @value.is_a?(JsonObject) ? @value[property.to_s] : nil
    end

    def target(value)
      if StructuredItem.reference?(value) && (id = StructuredItem.id_of(value)) && @owner && (found = @owner.find_by_id(id))
        return found
      end

      nested(value)
    end

    URL_NAMES = ["url", "contentUrl", "@id"].freeze

    # {"@id":"#primaryimage"}: the address of the ImageObject with that id, not the id itself
    def object_url(item)
      if StructuredItem.reference?(item) && (id = StructuredItem.id_of(item)) && @owner && (found = @owner.find_by_id(id))
        item = found.value
      end
      URL_NAMES.each do |name|
        next unless item.key?(name)

        found = StructuredItem.text(item[name])
        return found if found
      end
      nil
    end

    def first_url(array)
      array.each do |item|
        found = case item
                when String then StructuredItem.text(item)
                when JsonObject then object_url(item)
                end
        return found if found
      end
      nil
    end

    def resolve(url)
      base = @owner&.page_base
      return url if base.nil?

      Chars.u(JsonLdReader.resolve(url.b, base))
    end

    class << self
      # @api private The value as text (see #string).
      def text(value)
        case value
        when String
          return nil if value.empty?

          s = value.b
          s = Decode.decode(s, false) if s.include?("&")
          s = Chars.trim_space(s)
          s.empty? ? nil : Chars.u(s.equal?(value) ? s.dup : s)
        when JsonNumber then value.text
        when true then "true"
        when false then "false"
        when Array
          value.each do |item|
            t = text(item)
            return t if t
          end
          nil
        when JsonObject
          inner = value["@value"]
          inner.nil? || inner.is_a?(JsonObject) ? nil : text(inner)
        end
      end

      # @api private The value as a decimal ([negative, mantissa, scale]), or nil.
      def number(value)
        case value
        when JsonNumber then NetDecimal.from_json(value.text)
        when String then parse_number(text(value))
        when Array
          value.each do |item|
            n = number(item)
            return n if n
          end
          nil
        when JsonObject
          inner = value["@value"]
          inner.nil? || inner.is_a?(JsonObject) ? nil : number(inner)
        end
      end

      # whitespace (char.IsWhiteSpace) and the apostrophes of "1'990" and "1’990"
      NUMBER_SKIPPED = Regexp.new("#{Chars::UNICODE_SPACE}|'|\\xE2\\x80\\x99".b, Regexp::NOENCODING)

      # @api private "1990", "1 990,50", "1,990.50", "1.990,50", "-5": the separator that comes last is the decimal
      # one. A decimal, or nil.
      def parse_number(text)
        return nil if text.nil? || text.empty?

        s = text.b
        s = s.gsub(NUMBER_SKIPPED, "") if s.match?(NUMBER_SKIPPED)
        return nil unless s.match?(/\A[-+]?[0-9.,]*\z/n)

        dots = s.count(".")
        commas = s.count(",")
        last_dot = s.rindex(".")
        last_comma = s.rindex(",")
        point = if dots.positive? && commas.positive? then [last_dot, last_comma].max
                elsif commas == 1 then s.bytesize - last_comma - 1 == 3 ? -1 : last_comma
                elsif dots == 1 then last_dot
                else -1
                end
        out = +""
        s.each_byte.with_index do |c, i|
          if c == 46 || c == 44
            next if i != point

            c = 46
          end
          out << c
        end
        NetDecimal.parse(out)
      end

      # @api private The type without the schema.org prefix (compared without case, as .NET's OrdinalIgnoreCase).
      def short_type(type)
        t = Chars.u(Chars.trim_space(type.b).dup)
        SCHEMA_PREFIXES.each do |prefix|
          n = prefix.size
          next if t.size < n

          head = t[0, n]
          return t[n, t.size - n] if fold(head) == prefix
        end
        t
      end

      # @api private A string folded so that two strings .NET's OrdinalIgnoreCase finds equal fold to the same: ASCII
      # letters to lower case, other chars to their one-char upper case unless that is ASCII ("ſ" is not "s", "ı" is
      # not "i" there).
      def fold(s)
        return s.b.downcase(:ascii) if s.ascii_only?

        u = s.dup.force_encoding(Encoding::UTF_8)
        return s.b.downcase(:ascii) unless u.valid_encoding?

        u.each_char.map do |c|
          next c.downcase(:ascii) if c.ascii_only?

          up = c.upcase
          up.length != 1 || up.ascii_only? ? c : up
        end.join.b
      end

      # @api private The types of an object (see #types).
      def types_of(value)
        return [] unless value.is_a?(JsonObject)

        type = value["@type"]
        case type
        when String
          return [] if type.empty?

          short = short_type(type)
          short.empty? ? [] : [short]
        when Array
          type.filter_map do |t|
            next unless t.is_a?(String) && !t.empty?

            short = short_type(t)
            short.empty? ? nil : short
          end
        else []
        end
      end

      # @api private Whether the object has the type (given short and folded); without the prefix and the case.
      def type?(value, folded)
        types = value["@type"]
        same = ->(t) { t.is_a?(String) && fold(short_type(t)) == folded }
        case types
        when String then same.call(types)
        when Array then types.any?(&same)
        else false
        end
      end

      # @api private The "@id" of an object, trimmed; nil when there is none or it is blank.
      def id_of(value)
        return nil unless value.is_a?(JsonObject)

        id = value["@id"]
        return nil unless id.is_a?(String)

        t = Chars.trim_space(id.b)
        t.empty? ? nil : Chars.u(t.dup)
      end

      # @api private An object that only points to an item: {"@id":"#product"}.
      def reference?(value)
        value.is_a?(JsonObject) && !value.empty? && value.pairs.all? { |name, _| name == "@id" }
      end
    end
  end

  # @api private The JSON-LD blocks of a page (<script type="application/ld+json">) read into items. A block is read as
  # it is first; when that fails, the mistakes sites make are put right and it is read again.
  module JsonLdReader
    MAX_ARRAY_DEPTH = 8
    SCRIPT = TagNames::KEYS["script"]
    TYPE = "type"
    LD_JSON = "application/ld+json"

    module_function

    def read(doc)
      keys = doc.keys
      inner_starts = doc.inner_starts
      inner_ends = doc.inner_ends
      starts = doc.starts
      source = doc.source_bytes
      items = []
      errors = []

      keys.each_with_index do |key, i|
        next unless key == SCRIPT

        is = inner_starts[i]
        ie = inner_ends[i]
        next if is <= 0 || ie < is
        next unless json_ld?(Attrs.attr_value(doc.at(i), TYPE))

        text = clean(Chars.scrub(source.byteslice(is, ie - is + 1)))
        next if text.empty?

        values, error = read_values(text)
        errors << StructuredDataError.new(StructuredDataSource::JSON_LD, starts[i], error) if error
        values.each { |value| add(value, starts[i], items, 0) }
      end

      StructuredData.new(items, errors, doc.base)
    end

    # "application/ld+json", in any case, with spaces or with parameters after a ';'.
    def json_ld?(type)
      return false if type.nil? || type.empty?

      semicolon = type.index(";")
      type = type.byteslice(0, semicolon) if semicolon
      type = Chars.trim_space(type)
      return true if type.casecmp?(LD_JSON)

      !type.ascii_only? && StructuredItem.fold(type) == LD_JSON
    end

    TRIM_END_BYTES = [32, 9, 13, 10, 59, 44].freeze # " \t\r\n;,"

    # The block without what wraps the JSON: spaces, <!-- -->, CDATA, a trailing ';' or ','.
    def clean(text)
      loop do
        length = text.bytesize
        text = Chars.trim_space(text)
        text = text.byteslice(4, text.bytesize - 4) if text.start_with?("<!--")
        text = text.byteslice(0, text.bytesize - 3) if text.end_with?("-->")
        text = text.byteslice(9, text.bytesize - 9) if text.start_with?("<![CDATA[")
        text = text.byteslice(0, text.bytesize - 3) if text.end_with?("]]>")
        # "//<![CDATA[" and "//]]>" are comments, which the reader skips
        e = text.bytesize
        e -= 1 while e.positive? && TRIM_END_BYTES.include?(text.getbyte(e - 1))
        text = text.byteslice(0, e) if e < text.bytesize
        return text if text.bytesize == length
      end
    end

    # [the values of the block, nil] or, when it cannot be read, [those read before the mistake, its message].
    def read_values(text, decoded = false)
      values, error = try_read(text)
      return [values, nil] if error.nil?

      # raw line breaks and tabs in strings, \' and other escapes JSON does not have
      partial = values
      repaired = repair(text)
      if repaired
        second, second_error = try_read(repaired)
        return [second, nil] if second_error.nil?

        partial = second if second.size > partial.size
      end

      # {...},{...}: objects with commas between them, as if in an array
      if text.getbyte(0) == 123
        third, third_error = try_read("[#{repaired || text}]")
        return [third, nil] if third_error.nil?
      end

      # the whole block escaped as HTML: {&quot;@type&quot;:&quot;Product&quot;}
      if !decoded && partial.empty? && (text.include?("&quot;") || text.include?("&#34;"))
        fourth, decoded_error = read_values(clean(Decode.decode(text, false)), true)
        return [fourth, nil] if decoded_error.nil?

        partial = fourth unless fourth.empty?
      end
      [partial, error]
    end

    # @api private A URL (trimmed) made absolute against the page as .NET makes a string absolute against a Uri:
    # left as it is when it is absolute (not a file path), else Uri.TryCreate(base, url).ToString(), else as it is.
    def resolve(url, base)
      scheme = url[SCHEME]
      if scheme
        rest = url.byteslice(scheme.bytesize + 1, url.bytesize - scheme.bytesize - 1)
        if scheme.bytesize == 1 && rest.start_with?("\\", "/")
          # a Windows path: a file URI
          return "file:///#{scheme}:#{escape_percent(rest.tr('\\', '/'))}".b
        elsif scheme.casecmp?(base.scheme) && !rest.start_with?("//", "\\")
          # "https:x" on an https page is "x"; "https:" is the page
          return Links.display_string(base) if rest.empty?

          url = rest
        elsif !rest.empty? || scheme.bytesize > 1
          return url
        end
      end
      # "C:" (a drive letter alone) and ":x" are relative paths
      if (colon = url.index(":")) && !url.byteslice(0, colon).match?(%r{[/\\?#]}n)
        url = "./#{url}"
      end

      # "//host/path": the host must be one; "\\\\host\\path" is a Windows share; "/\\path" a path that starts with "//"
      if url.match?(%r{\A[/\\]{2}}n)
        host = url.byteslice(2, url.bytesize - 2)[%r{\A[^/\\?#]*}n]
        if url.start_with?("\\\\") && host.match?(NETWORK_HOST)
          rest = url.byteslice(2 + host.bytesize, url.bytesize - 2 - host.bytesize).tr("\\", "/")
          return Links.unescape_for_display(escape_percent("file://#{host.downcase}#{rest.empty? ? '/' : rest}".b))
        elsif url.start_with?("/\\") && !host.empty?
          origin = Links.resolve_link("/".b, base)
          return escape_display(origin.chomp("/") + Links.unescape_for_display(escape_percent(url.tr("\\", "/"))))
        end
        return url unless host.match?(NETWORK_HOST)
      end
      # backslashes in the path are slashes; a '%' that starts no escape is escaped
      # ("%2E" in the path is a '.', so "/%2e%2e/" is "/../")
      path_end = url.index(/[?#]/n) || url.bytesize
      if url.include?("\\") || url.match?(/%2e/i)
        url = url.byteslice(0, path_end).tr("\\", "/").gsub(/%2e/i, ".") + url.byteslice(path_end, url.bytesize - path_end)
      end
      url = escape_percent(url)
      # the fragment is written as it is, its escapes read as in the rest
      h = url.index("#")
      return escape_display(Links.resolve_link(url, base)) if h.nil?

      # the spaces before the '#' stay
      prefix = url.byteslice(0, h)
      trimmed = Chars.trim_space(prefix)
      if trimmed.bytesize < prefix.bytesize && !trimmed.empty?
        prefix = trimmed + prefix.byteslice(trimmed.bytesize, prefix.bytesize - trimmed.bytesize).unpack("C*").map { |b| format("%%%02X", b) }.join
      end
      resolved = Links.resolve_link(prefix, base)
      cut = resolved.index("#")
      resolved = resolved.byteslice(0, cut) if cut
      escape_display(resolved + "#" + Links.unescape_for_display(url.byteslice(h + 1, url.bytesize - h - 1)))
    end

    SCHEME = /\A[A-Za-z][A-Za-z0-9+.\-]*(?=:)/n
    NETWORK_HOST = /\A(?:[^@]*@)?(?:[A-Za-z0-9\-._~]+|\[[0-9A-Fa-f:.]+\])(?::[0-9]*)?\z/n
    BAD_PERCENT = /%(?![0-9A-Fa-f]{2})/n
    # chars System.Uri.ToString leaves escaped: U+FFFD, C1 controls, private use
    KEPT_ESCAPED = /\xEF\xBF\xBD|\xC2[\x80-\x9F]|\xEE[\x80-\xBF][\x80-\xBF]|\xEF[\x80-\xA3][\x80-\xBF]/n

    def escape_percent(s)
      s.match?(BAD_PERCENT) ? s.gsub(BAD_PERCENT, "%25") : s
    end

    # private use chars stay in the query
    def escape_display(s)
      return s unless s.match?(KEPT_ESCAPED)

      q = s.index("?")
      h = s.index("#")
      q = nil if q && h && h < q
      return escape_kept(s, KEPT_ESCAPED) if q.nil?

      q_end = h || s.bytesize
      escape_kept(s.byteslice(0, q), KEPT_ESCAPED) + escape_kept(s.byteslice(q, q_end - q), KEPT_IN_QUERY) +
        escape_kept(s.byteslice(q_end, s.bytesize - q_end), KEPT_ESCAPED)
    end

    KEPT_IN_QUERY = /\xEF\xBF\xBD|\xC2[\x80-\x9F]/n

    def escape_kept(s, kept)
      s.gsub(kept) { |c| c.unpack("C*").map { |b| format("%%%02X", b) }.join }
    end

    def try_read(text)
      values = []
      Json.read_all(text, values)
      [values, nil]
    rescue Json::Error => e
      [values, e.message]
    end

    REPAIRED = /[\x00-\x1f"\\]/n
    CONTROL_ESCAPES = { "\n" => "\\n", "\r" => "\\r", "\t" => "\\t" }.freeze

    # The text with what breaks JSON inside strings put right: control chars (a line break, a tab) escaped, \' made a
    # plain quote, a backslash before a char that is no escape made a backslash of its own. nil when there was nothing
    # to change.
    def repair(text)
      out = String.new(capacity: text.bytesize + 16, encoding: Encoding::BINARY)
      in_string = false
      changed = false
      n = text.bytesize
      i = 0
      while i < n
        j = text.index(REPAIRED, i)
        if j.nil?
          out << text.byteslice(i, n - i)
          break
        end
        out << text.byteslice(i, j - i) if j > i
        c = text.getbyte(j)
        i = j + 1
        unless in_string
          in_string = true if c == 34
          out << c
          next
        end

        if c == 34
          in_string = false
          out << c
        elsif c == 92
          nxt = j + 1 < n ? text.getbyte(j + 1) : 0
          if [34, 92, 47, 98, 102, 110, 114, 116].include?(nxt)
            out << c << nxt
            i = j + 2
          elsif nxt == 117 && j + 5 < n && text.byteslice(j + 2, 4).match?(/\A[0-9a-fA-F]{4}\z/n)
            out << text.byteslice(j, 6)
            i = j + 6
          elsif nxt == 39
            out << "'"
            i = j + 2
            changed = true
          else
            out << "\\\\"
            changed = true
          end
        else
          out << (CONTROL_ESCAPES[c.chr] || format("\\u%04x", c))
          changed = true
        end
      end
      changed ? out : nil
    end

    # The items of a value: an object (or the items of its "@graph"), the objects of an array.
    def add(value, position, items, depth)
      if value.is_a?(Array)
        return if depth >= MAX_ARRAY_DEPTH

        value.each { |item| add(item, position, items, depth + 1) }
        return
      end
      return unless value.is_a?(JsonObject)

      if value.key?("@graph")
        # the object itself only when it is an item too: {"@context":...,"@graph":[...]} is not
        items << StructuredItem.new(value, StructuredDataSource::JSON_LD, position) if value.key?("@type")
        add(value["@graph"], position, items, depth + 1) if depth < MAX_ARRAY_DEPTH
        return
      end

      items << StructuredItem.new(value, StructuredDataSource::JSON_LD, position) if value.pairs.any? { |name, _| name != "@context" }
    end
  end
end
