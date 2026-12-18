# frozen_string_literal: true

module FastHtmlParser
  # A JSON object as the page wrote it: its properties in order, a property given twice kept twice. Reading a property
  # by name gives the last one, as System.Text.Json does. Strings are UTF-8, numbers are JsonNumber (the text as
  # written), arrays are Arrays, null is nil.
  class JsonObject
    include Enumerable

    # The properties in order: [[name, value], ...], duplicates included.
    attr_reader :pairs

    # @api private
    def initialize(pairs)
      @pairs = pairs
      @hash = nil
    end

    # The value of the property (the last one when it is given more than once), or nil.
    def [](name)
      index[name]
    end

    # Whether the object has the property.
    def key?(name)
      index.key?(name)
    end

    alias has_key? key?
    alias include? key?

    # Every property in order, duplicates included.
    def each(&block)
      return enum_for(:each) { @pairs.size } unless block

      @pairs.each { |name, value| yield name, value }
      self
    end

    # The names in order, duplicates included.
    def keys
      @pairs.map(&:first)
    end

    def size
      @pairs.size
    end

    alias length size

    def empty?
      @pairs.empty?
    end

    # The properties as a Hash (a repeated property: the last value), with the values as plain Ruby: objects as
    # Hashes, numbers as Integer or Float.
    def to_h
      @pairs.each_with_object({}) { |(name, value), h| h[name] = Json.plain(value) }
    end

    # The object written as compact JSON, numbers as the page wrote them.
    def to_json(*_args)
      Json.write(self)
    end

    alias to_s to_json

    def inspect
      "#<FastHtmlParser::JsonObject #{to_json}>"
    end

    def ==(other)
      other.is_a?(JsonObject) && other.pairs == @pairs
    end

    alias eql? ==

    def hash
      @pairs.hash
    end

    private

    def index
      @hash ||= @pairs.to_h # a repeated name: the last value wins
    end
  end

  # A JSON number as the page wrote it ("1.50", "1e3"): to_s gives that text.
  class JsonNumber
    attr_reader :text

    # @api private
    def initialize(text)
      @text = text
    end

    def to_s
      @text
    end

    alias to_json to_s

    def to_i
      to_r.to_i
    end

    def to_f
      @text.to_f
    end

    def to_r
      @text.to_r
    end

    def integer?
      !@text.match?(/[.eE]/)
    end

    def inspect
      @text
    end

    def ==(other)
      other.is_a?(JsonNumber) && other.text == @text
    end

    alias eql? ==

    def hash
      @text.hash
    end
  end

  # @api private A JSON reader that takes exactly what System.Text.Json's Utf8JsonReader takes with the options of the
  # .NET JsonLd reader: trailing commas, comments skipped, a nesting depth of 64 at most, several values one after
  # another; no NaN, Infinity, single quotes or other leniency. Numbers keep their text, objects their order and their
  # repeated properties.
  module Json
    MAX_DEPTH = 64

    # Raised by read on what is not JSON; position is the byte offset.
    class Error < StandardError
      attr_reader :position

      def initialize(message, position)
        super("#{message} Position: #{position}.")
        @position = position
      end
    end

    WS = /[ \t\n\r]+/n
    COMMENT = %r{/\*.*?\*/|//[^\n\r]*}mn
    STRING = /"((?:[^"\\\x00-\x1f]++|\\(?:["\\\/bfnrt]|u[0-9a-fA-F]{4}))*+)"/n
    NUMBER = /-?(?:0|[1-9][0-9]*+)(?:\.[0-9]++)?(?:[eE][+-]?[0-9]++)?/n
    # what may follow a number
    NUMBER_END = /[ \t\n\r,}\]\/]|\z/n
    ESCAPE = /\\(?:u([0-9a-fA-F]{4})(?:\\u([0-9a-fA-F]{4}))?|(.))/n
    SIMPLE_ESCAPES = { "\"" => "\"", "\\" => "\\", "/" => "/", "b" => "\b", "f" => "\f", "n" => "\n", "r" => "\r",
                       "t" => "\t" }.freeze
    LINE_SEPARATOR = /\xE2\x80[\xA8\xA9]/n

    module_function

    # The values of text (binary or UTF-8, valid UTF-8) one after another. Each value read is added to values as soon as
    # it is whole; on a mistake an Error is raised and values holds those read before it. max_depth: the nesting
    # allowed (64, as in .NET).
    def read_all(text, values, max_depth = MAX_DEPTH)
      Reader.new(text, max_depth).read_all(values)
    end

    # The value written as compact JSON.
    def write(value, out = +"")
      case value
      when JsonObject
        out << "{"
        value.pairs.each_with_index do |(name, v), i|
          out << "," if i.positive?
          write_string(name, out)
          out << ":"
          write(v, out)
        end
        out << "}"
      when Array
        out << "["
        value.each_with_index do |v, i|
          out << "," if i.positive?
          write(v, out)
        end
        out << "]"
      when String then write_string(value, out)
      when JsonNumber then out << value.text
      when true then out << "true"
      when false then out << "false"
      when nil then out << "null"
      when Hash
        write(JsonObject.new(value.map { |k, v| [k.to_s, v] }), out)
      when Integer, Float then out << value.to_s
      else write_string(value.to_s, out)
      end
      out
    end

    WRITE_ESCAPES = { "\"" => "\\\"", "\\" => "\\\\", "\b" => "\\b", "\f" => "\\f", "\n" => "\\n", "\r" => "\\r",
                      "\t" => "\\t" }.freeze

    def write_string(s, out)
      out << "\""
      out << s.gsub(/["\\\x00-\x1f]/) { |c| WRITE_ESCAPES[c] || format("\\u%04x", c.ord) }
      out << "\""
    end

    # A value as plain Ruby: objects as Hashes, numbers as Integer or Float.
    def plain(value)
      case value
      when JsonObject then value.to_h
      when Array then value.map { |v| plain(v) }
      when JsonNumber then value.integer? ? value.to_i : value.to_f
      else value
      end
    end

    # The chars of a JSON string between its quotes, escapes read. A lone surrogate (\ud800) becomes U+FFFD.
    def unescape(raw)
      raw.gsub(ESCAPE) do
        m = Regexp.last_match
        if m[3]
          SIMPLE_ESCAPES[m[3]]
        else
          a = m[1].hex
          b = m[2]&.hex
          if a >= 0xd800 && a <= 0xdbff && b && b >= 0xdc00 && b <= 0xdfff
            Chars.utf8(0x10000 + ((a - 0xd800) << 10) + (b - 0xdc00))
          else
            first = a >= 0xd800 && a <= 0xdfff ? Chars::REPLACEMENT : Chars.utf8(a)
            next first unless b

            first + (b >= 0xd800 && b <= 0xdfff ? Chars::REPLACEMENT : Chars.utf8(b))
          end
        end
      end
    end

    # @api private
    class Reader
      def initialize(text, max_depth)
        @src = text.b
        @s = StringScanner.new(@src)
        @max_depth = max_depth
      end

      def read_all(values)
        skip_space # nothing but spaces and comments: no values, no mistake
        until @s.eos?
          values << value(0)
          skip_space
        end
        values
      end

      private

      def fail!(message)
        raise Error.new(message, @s.pos)
      end

      def peek
        @src.getbyte(@s.pos)
      end

      def skip_space
        while true # rubocop:disable Style/InfiniteLoop
          @s.skip(WS)
          return unless @src.getbyte(@s.pos) == 47 # '/'

          start = @s.pos
          fail!("'/' is invalid after a value or at the start of a token.") unless @s.skip(COMMENT)
          # a // comment ends at a line break; U+2028 and U+2029 in it are refused
          if @src.getbyte(start + 1) == 47 && LINE_SEPARATOR.match?(@src.byteslice(start, @s.pos - start))
            fail!("Unexpected line separator in a comment.")
          end
        end
      end

      def value(depth)
        case peek
        when 123 then object(depth) # {
        when 91 then array(depth) # [
        when 34 then string
        when 116 then literal("true", true)
        when 102 then literal("false", false)
        when 110 then literal("null", nil)
        when 45, 48..57 then number
        else fail!("Invalid start of a value.")
        end
      end

      def literal(word, result)
        fail!("Invalid literal, expected '#{word}'.") unless @s.skip(word)
        result
      end

      def number
        start = @s.pos
        n = @s.skip(NUMBER)
        fail!("Invalid number.") if n.nil? || !@s.match?(NUMBER_END)
        JsonNumber.new(@src.byteslice(start, n).force_encoding(Encoding::UTF_8).freeze)
      end

      def string
        fail!("Invalid string.") unless @s.skip(STRING)
        raw = @s[1]
        raw = Json.unescape(raw) if raw.include?("\\")
        raw.force_encoding(Encoding::UTF_8)
      end

      def object(depth)
        fail!("The maximum depth of #{@max_depth} is exceeded.") if depth >= @max_depth
        @s.pos += 1
        pairs = []
        skip_space
        if peek == 125
          @s.pos += 1
          return JsonObject.new(pairs)
        end

        while true # rubocop:disable Style/InfiniteLoop
          fail!("Expected a property name.") unless peek == 34
          name = string
          @s.skip(WS) # no comment between a name and its ':'
          fail!("Expected ':' after a property name.") unless peek == 58
          @s.pos += 1
          skip_space
          fail!("Expected a value.") if @s.eos?
          pairs << [name, value(depth + 1)]
          skip_space
          c = peek
          fail!("Expected ',' or a closing bracket.") if c.nil?
          @s.pos += 1
          if c == 44 # ,
            skip_space
            if peek == 125 # a trailing comma
              @s.pos += 1
              break
            end
          elsif c == 125
            break
          else
            @s.pos -= 1
            fail!("Expected ',' or '}' after a property value.")
          end
        end
        JsonObject.new(pairs)
      end

      def array(depth)
        fail!("The maximum depth of #{@max_depth} is exceeded.") if depth >= @max_depth
        @s.pos += 1
        list = []
        skip_space
        if peek == 93
          @s.pos += 1
          return list
        end

        while true # rubocop:disable Style/InfiniteLoop
          fail!("Expected a value.") if @s.eos? || peek == 44
          list << value(depth + 1)
          skip_space
          c = peek
          fail!("Expected ',' or a closing bracket.") if c.nil?
          @s.pos += 1
          if c == 44
            skip_space
            if peek == 93 # a trailing comma
              @s.pos += 1
              break
            end
          elsif c == 93
            break
          else
            @s.pos -= 1
            fail!("Expected ',' or ']' after a value.")
          end
        end
        list
      end
    end
  end

  # @api private The decimal of .NET (a 96-bit integer and a scale of 0 to 28), as System.Text.Json's TryGetDecimal
  # and decimal.TryParse read it, written as decimal.ToString(CultureInfo.InvariantCulture) writes it.
  # A decimal is [negative, mantissa, scale].
  module NetDecimal
    MAX_DIGITS = 30 # the digits a NumberBuffer keeps (DecimalNumberBufferLength - 1)
    PRECISION = 29
    U64 = 0xFFFF_FFFF_FFFF_FFFF
    U32 = 0xFFFF_FFFF
    INT_MIN = -2_147_483_648
    INT_MAX = 2_147_483_647

    module_function

    # A JSON number (valid JSON number text) as Utf8Parser.TryParse(out decimal) reads it; nil when it does not fit.
    def from_json(text)
      s = text.b
      i = 0
      negative = false
      if s.getbyte(0) == 45
        negative = true
        i = 1
      end
      i += 1 while i < s.bytesize && s.getbyte(i) == 48
      return [negative, 0, 0] if i == s.bytesize

      int_start = i
      tail = false
      count = 0
      while i < s.bytesize && (c = s.getbyte(i)) >= 48 && c <= 57
        count += 1
        tail = true if count >= MAX_DIGITS && c != 48
        i += 1
      end
      digits = s.byteslice(int_start, [i - int_start, MAX_DIGITS].min)
      scale = i - int_start
      if i < s.bytesize && s.getbyte(i) == 46
        i += 1
        frac_start = i
        i += 1 while i < s.bytesize && (c = s.getbyte(i)) >= 48 && c <= 57
        copy = frac_start
        if digits.empty?
          while copy < i && s.getbyte(copy) == 48
            scale -= 1
            copy += 1
          end
        end
        # a non-zero digit from the last one kept on marks the tail, as for the digits before the point
        before = digits.bytesize
        (copy...i).each do |k|
          tail = true if before + (k - copy) + 1 >= MAX_DIGITS && s.getbyte(k) != 48
        end
        digits += s.byteslice(copy, [i - copy, MAX_DIGITS - before].min)
      end
      if i < s.bytesize # the exponent
        i += 1
        exp_negative = false
        if s.getbyte(i) == 43
          i += 1
        elsif s.getbyte(i) == 45
          exp_negative = true
          i += 1
        end
        exponent = s.byteslice(i, s.bytesize - i).to_i
        if exponent > U32 # too long for a uint: a zero when negative, too big when not
          return nil unless exp_negative

          exponent = U32
        end
        if exp_negative
          scale = scale < INT_MIN + exponent ? INT_MIN : scale - exponent
        else
          return nil if scale > INT_MAX - exponent

          scale += exponent
        end
      end
      to_decimal(negative, digits, scale, tail)
    end

    # The text as decimal.TryParse(text, AllowLeadingSign | AllowDecimalPoint, InvariantCulture) reads it; the text
    # has only ASCII digits, at most one '.' and a sign at the start. nil when it is not a number or does not fit.
    def parse(text)
      s = text.b
      i = 0
      negative = false
      c = s.getbyte(0)
      if c == 45 || c == 43
        negative = c == 45
        i = 1
      end
      digits = +""
      scale = 0
      any = false
      nonzero = false
      point = false
      tail = false
      count = 0
      while i < s.bytesize
        c = s.getbyte(i)
        if c >= 48 && c <= 57
          any = true
          if c != 48 || nonzero
            if count < MAX_DIGITS
              digits << c
            elsif c != 48
              tail = true
            end
            scale += 1 unless point
            count += 1
            nonzero = true
          elsif point
            scale -= 1
          end
        elsif c == 46 && !point
          point = true
        else
          return nil
        end
        i += 1
      end
      return nil unless any

      to_decimal(negative, digits, scale, tail)
    end

    # Number.TryNumberBufferToDecimal.
    def to_decimal(negative, digits, e, tail)
      p = 0
      c = digit(digits, p)
      return [negative, 0, (-e).clamp(0, 28)] if c.zero?
      return nil if e > PRECISION

      low = 0
      while e > -28
        e -= 1
        low = low * 10 + (c - 48)
        p += 1
        c = digit(digits, p)
        break if low >= U64 / 10

        next unless c.zero?

        while e.positive?
          e -= 1
          low *= 10
          break if low >= U64 / 10
        end
        break
      end

      high = 0
      while (e.positive? || (c != 0 && e > -28)) &&
            (high < U32 / 10 || (high == U32 / 10 && (low < 0x9999_9999_9999_9999 ||
              (low == 0x9999_9999_9999_9999 && c <= 53))))
        tmp_low = (low & U32) * 10
        tmp64 = (low >> 32) * 10 + (tmp_low >> 32)
        low = ((tmp_low & U32) + (tmp64 << 32)) & U64
        high = ((tmp64 >> 32) + high * 10) & U32
        if c != 0
          d = c - 48
          low = (low + d) & U64
          high = (high + 1) & U32 if low < d
          p += 1
          c = digit(digits, p)
        end
        e -= 1
      end

      if c >= 53
        round = true
        if c == 53 && low.even?
          p += 1
          c = digit(digits, p)
          zero_tail = !tail
          while c != 0 && zero_tail
            zero_tail &&= c == 48
            p += 1
            c = digit(digits, p)
          end
          round = false if zero_tail
        end
        if round
          low = (low + 1) & U64
          if low.zero?
            high = (high + 1) & U32
            if high.zero?
              low = 0x9999_9999_9999_999A
              high = U32 / 10
              e += 1
            end
          end
        end
      end

      return nil if e.positive?
      return [negative, 0, PRECISION - 1] if e <= -PRECISION

      [negative, (high << 64) | low, -e]
    end

    def digit(digits, p)
      digits.getbyte(p) || 0
    end

    # decimal.ToString(CultureInfo.InvariantCulture): the digits with the scale kept ("1.50"); a zero has no sign.
    def to_s(dec)
      negative, mantissa, scale = dec
      s = mantissa.to_s
      if scale.positive?
        s = s.rjust(scale + 1, "0")
        s = "#{s[0, s.size - scale]}.#{s[s.size - scale, scale]}"
      end
      negative && !mantissa.zero? ? "-#{s}" : s
    end
  end
end
