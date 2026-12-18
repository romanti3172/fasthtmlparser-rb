# frozen_string_literal: true

module FastHtmlParser
  # An attribute of a tag, as HtmlNode#attributes returns it: the name in lower case and the value decoded, as a
  # browser reads them.
  #
  #   tag.attributes.each { |name, value| ... }
  #   tag.attributes.to_h # {"href" => "/x?a=1&b=2", "data-id" => "5", ...}
  class TagAttribute
    # The name in lower case ("DATA-ID" -> "data-id").
    attr_reader :name
    # The value with character references decoded (title="It&#39;s" -> "It's"), as HtmlNode#attr returns it; "" for
    # an attribute without a value (<input disabled>).
    attr_reader :value

    # @api private Made by HtmlNode#attributes.
    def initialize(name, value, doc, value_start, value_length)
      @name = name
      @value = value
      @doc = doc
      @value_start = value_start
      @value_length = value_length
    end

    # The value exactly as written in the source, as HtmlNode#attr_raw returns it.
    def body
      return +"" unless has_value?

      Chars.u(@doc.source_bytes.byteslice(@value_start, @value_length))
    end

    # Whether the attribute has a value: false for <input disabled>, true for disabled="".
    def has_value?
      @value_start >= 0
    end

    # [name, value]: for `each { |name, value| }`, `to_h` and `name, value = attribute`.
    def to_a
      [@name, @value]
    end
    alias to_ary to_a
    alias deconstruct to_a

    def deconstruct_keys(_keys)
      { name: @name, value: @value }
    end

    def ==(other)
      other.is_a?(TagAttribute) && other.name == @name && other.value == @value && other.has_value? == has_value? &&
        other.body == body
    end
    alias eql? ==

    def hash
      [@name, @value].hash
    end

    # name="value", or the name alone for an attribute without a value.
    def to_s
      has_value? ? "#{@name}=\"#{@value}\"" : @name
    end

    def inspect
      "#<#{self.class.name} #{self}>"
    end

    KNOWN_NAMES = Attr.constants.map { |c| Attr.const_get(c) }.grep(String).uniq.freeze
    # @api private Known names by their simple upper case, as .NET's OrdinalIgnoreCase compares them.
    KNOWN_BY_UPPER = KNOWN_NAMES.to_h { |n| [n.upcase, n] }.freeze

    # @api private The name in lower case, as .NET's ParsingCore.LowerAttributeName: a known name (compared
    # ignoring case, as OrdinalIgnoreCase), otherwise every char in lower case (ToLowerInvariant).
    def self.lower_name(name)
      return name.downcase(:ascii) if name.ascii_only?

      u = name.dup.force_encoding(Encoding::UTF_8)
      return name.downcase(:ascii) unless u.valid_encoding?

      known = KNOWN_BY_UPPER[Forms.simple_case(u, :upcase)]
      known ? known.b : Forms.simple_case(u, :downcase).b
    end

    # @api private The name (bytes) in simple upper case, for comparing names as OrdinalIgnoreCase does.
    def self.upper_key(name)
      return name.upcase(:ascii) if name.ascii_only?

      u = name.dup.force_encoding(Encoding::UTF_8)
      u.valid_encoding? ? Forms.simple_case(u, :upcase).b : name.upcase(:ascii)
    end
  end

  # A <form> and what a browser would send when it is submitted: #action, #method, #enctype and the #fields.
  # Get one with HtmlNode#form or HtmlDocument#forms.
  #
  #   form = doc.css_first("form#login").form
  #   uri = URI(form.action)
  #   Net::HTTP.post(uri, URI.encode_www_form(form.fields), "Content-Type" => form.enctype)
  class HtmlForm
    # The <form> tag.
    attr_reader :node

    # @api private Made by HtmlNode#form and HtmlDocument#forms.
    def initialize(node)
      @node = node
    end

    def ==(other)
      other.is_a?(HtmlForm) && other.node == @node
    end
    alias eql? ==

    def hash
      @node.hash
    end

    # The URL the form is sent to: the action attribute decoded and made absolute against the page URL, or the page
    # URL when the form has no action.
    def action
      doc = @node.doc
      Chars.u(Links.correct_link(Attrs.attr_raw(@node, "action"), doc.url_bytes, doc.base))
    end

    # "get" (the default), "post" or "dialog". With an argument it is Object#method (form.method(:action)).
    def method(*args)
      return super unless args.empty?

      case Forms.lower_trimmed(@node, "method")
      when "post" then +"post"
      when "dialog" then +"dialog"
      else +"get"
      end
    end

    # "application/x-www-form-urlencoded" (the default), "multipart/form-data" or "text/plain".
    def enctype
      case Forms.lower_trimmed(@node, "enctype")
      when "multipart/form-data" then +"multipart/form-data"
      when "text/plain" then +"text/plain"
      else +"application/x-www-form-urlencoded"
      end
    end

    # The controls of the form in document order: the input, select, textarea and button tags inside it, and those
    # outside it that name it with form="id".
    def controls
      @node.doc.select { |tag| Forms.control?(tag) && Forms.owner(tag) == @node }
    end

    # The name / value pairs a browser sends when the form is submitted, in document order, as [name, value] arrays:
    # ready for URI.encode_www_form(form.fields) or Net::HTTP::Post#set_form_data. As in a browser:
    # - controls without a name and disabled ones (disabled, or inside <fieldset disabled>) are left out;
    # - a checkbox or radio button is sent only when checked, with its value or "on"; of the radio buttons with one
    #   name only the last checked one is;
    # - a select sends its selected options; one without multiple sends its last selected option, or the first option
    #   that is not disabled when none is selected; an option without a value sends its text;
    # - a textarea sends its text; line breaks are sent as CR LF;
    # - submit buttons are sent only as the submitter: pass the button that is "clicked" (an ASP.NET postback often
    #   needs it); an image button sends name.x=0 and name.y=0;
    # - file inputs are left out.
    def fields(submitter = nil)
      controls = self.controls
      fields = []

      # radio buttons with one name: only the last checked one is checked
      checked_radios = {}
      controls.each do |c|
        if c.key == Forms::INPUT && Forms.input_type(c) == "radio" && Attrs.has_attribute?(c, "checked")
          checked_radios[c.attr("name")] = c
        end
      end

      controls.each do |c|
        next if Forms.disabled?(c)

        name = c.attr("name")
        case c.key
        when Forms::INPUT
          type = Forms.input_type(c)
          case type
          when "image"
            next unless c == submitter

            Forms.add(fields, name.empty? ? "x" : "#{name}.x", "0")
            Forms.add(fields, name.empty? ? "y" : "#{name}.y", "0")
          when "submit"
            Forms.add(fields, name, c.attr("value")) if c == submitter && !name.empty?
          when "reset", "button", "file"
            next
          when "checkbox", "radio"
            next if name.empty? || !Attrs.has_attribute?(c, "checked")
            next if type == "radio" && checked_radios[name] != c

            Forms.add(fields, name, Attrs.has_attribute?(c, "value") ? c.attr("value") : "on")
          else
            Forms.add(fields, name, Forms.input_value(c, type)) unless name.empty?
          end
        when Forms::BUTTON
          if c == submitter && !name.empty? && Forms.button_type(c) == "submit"
            Forms.add(fields, name, c.attr("value"))
          end
        when Forms::SELECT
          Forms.add_selected(fields, c, name) unless name.empty?
        when Forms::TEXTAREA
          Forms.add(fields, name, Forms.textarea_value(c)) unless name.empty?
        end
      end
      fields
    end

    # The method in upper case and the action: "POST https://example.com/login".
    def to_s
      "#{method.upcase} #{action}"
    end

    def inspect
      "#<#{self.class.name} #{self}>"
    end
  end

  # @api private The form rules, as HtmlForm.cs.
  module Forms
    FORM = TagNames::KEYS["form"]
    INPUT = TagNames::KEYS["input"]
    BUTTON = TagNames::KEYS["button"]
    SELECT = TagNames::KEYS["select"]
    TEXTAREA = TagNames::KEYS["textarea"]
    OPTGROUP = TagNames::KEYS["optgroup"]
    FIELDSET = TagNames::KEYS["fieldset"]
    LEGEND = TagNames::KEYS["legend"]
    CONTROLS = [INPUT, SELECT, TEXTAREA, BUTTON].freeze
    FORM_QUERY = Query.by(:form)
    OPTION_QUERY = Query.by(:option)
    # input types whose value is sent as written; the others (and unknown types) are text fields
    RAW_VALUE_TYPES = %w[hidden checkbox radio number range color date month week time datetime-local].to_h do |t|
      [t, true]
    end.freeze
    URL_SPACE = [32, 9, 10, 12, 13].freeze
    INT32 = /\A[+-]?[0-9]+\z/

    module_function

    # Every char in simple lower or upper case (.NET's ToLowerInvariant / ToUpperInvariant): a char whose full case
    # mapping has more than one char keeps itself, except U+0130, whose simple lower case is "i".
    def simple_case(s, op)
      s.each_char.map do |c|
        next "i" if op == :downcase && c == "İ"

        m = c.send(op)
        m.length == 1 ? m : c
      end.join
    end

    def control?(n)
      CONTROLS.include?(n.key)
    end

    # The form owner of a tag, as a browser finds it: the form attribute first, then the nearest enclosing form.
    def owner(n)
      if control?(n) && Attrs.has_attribute?(n, "form")
        id = n.attr("form")
        return nil if id.empty?

        target = n.doc.find(Query.any.id(id))
        return target && target.key == FORM ? target : nil
      end
      n.parent_matching(FORM_QUERY)
    end

    # The decoded value of the attribute, trimmed (Unicode whitespace) and in lower case, as binary.
    def lower_trimmed(n, attribute)
      v = Chars.trim_space(Attrs.attr_value(n, attribute))
      return v.downcase(:ascii) if v.ascii_only?

      u = v.dup.force_encoding(Encoding::UTF_8)
      u.valid_encoding? ? simple_case(u, :downcase).b : v.downcase(:ascii)
    end

    def input_type(input)
      lower_trimmed(input, "type")
    end

    def button_type(button)
      t = lower_trimmed(button, "type")
      t == "reset" || t == "button" ? t : "submit"
    end

    # The value of an input as a browser sanitizes it: text fields drop line breaks, url and email also trim.
    def input_value(input, type)
      value = input.attr("value")
      case type
      when "url", "email" then trim_url_space(strip_line_breaks(value))
      else RAW_VALUE_TYPES[type] ? value : strip_line_breaks(value)
      end
    end

    def line_break?(s)
      s.include?("\n") || s.include?("\r")
    end

    # Works on the bytes: a value with broken UTF-8 is kept as it is.
    def strip_line_breaks(s)
      line_break?(s) ? Chars.u(s.b.delete("\r\n")) : s
    end

    def trim_url_space(s)
      b = s.b
      from = 0
      to = b.bytesize
      from += 1 while from < to && URL_SPACE.include?(b.getbyte(from))
      to -= 1 while to > from && URL_SPACE.include?(b.getbyte(to - 1))
      from.zero? && to == b.bytesize ? s : Chars.u(b.byteslice(from, to - from))
    end

    # The text of a textarea: character references decoded, a line break right after the start tag dropped.
    def textarea_value(textarea)
      is = textarea.inner_start
      ie = textarea.inner_end
      return +"" if is <= 0 || ie <= 0 || ie + 1 < is

      # the content as written (body trims it); the decoder makes line breaks LF
      text = Decode.decode(textarea.doc.source_bytes.byteslice(is, ie + 1 - is), false)
      text = text.byteslice(1, text.bytesize - 1) if text.getbyte(0) == 10
      Chars.u(text.dup)
    end

    def add_selected(fields, select, name)
      options = select.find_all(OPTION_QUERY)

      if Attrs.has_attribute?(select, "multiple")
        options.each do |o|
          add(fields, name, option_value(o)) if Attrs.has_attribute?(o, "selected") && !disabled_option?(o)
        end
        return
      end

      # one option at most: the last selected one; with none, a drop-down (display size 1) selects the first enabled one
      chosen = options.reverse_each.find { |o| Attrs.has_attribute?(o, "selected") }
      chosen = options.find { |o| !disabled_option?(o) } if chosen.nil? && display_size(select) == 1
      add(fields, name, option_value(chosen)) if chosen && !disabled_option?(chosen)
    end

    # The size attribute as int.TryParse reads it, 1 when it is not a positive number.
    def display_size(select)
      s = Chars.trim_space(Attrs.attr_value(select, "size"))
      return 1 unless INT32.match?(s)

      size = s.to_i
      size.positive? && size <= 0x7fffffff ? size : 1
    end

    def option_value(option)
      Attrs.has_attribute?(option, "value") ? option.attr("value") : option.text
    end

    def disabled_option?(option)
      return true if Attrs.has_attribute?(option, "disabled")

      parent = option.parent
      !parent.nil? && parent.key == OPTGROUP && Attrs.has_attribute?(parent, "disabled")
    end

    # disabled, or inside a <fieldset disabled> but not inside the first <legend> of that fieldset.
    def disabled?(control)
      return true if Attrs.has_attribute?(control, "disabled")

      child = control
      parent = control.parent
      until parent.nil?
        if parent.key == FIELDSET && Attrs.has_attribute?(parent, "disabled")
          legend = parent.children.find { |c| c.key == LEGEND }
          return true if legend != child
        end
        child = parent
        parent = parent.parent
      end
      false
    end

    # Adds a name / value pair with line breaks as CR LF, as a browser sends them.
    def add(fields, name, value)
      fields << [normalize_line_breaks(name), normalize_line_breaks(value)]
    end

    def normalize_line_breaks(s)
      return s unless line_break?(s)

      Chars.u(s.b.gsub("\r\n", "\n").tr("\r", "\n").gsub("\n", "\r\n"))
    end
  end
end
