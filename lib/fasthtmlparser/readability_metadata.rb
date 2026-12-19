# frozen_string_literal: true

module FastHtmlParser
  # What the page says about its article: JSON-LD first, then the meta tags; and the title of the page.
  # Port of ArticleExtractor.Metadata.cs from z3l.FastHtmlParser. The strings here are UTF-8 (the patterns are
  # Unicode ones, as in .NET).
  class ArticleExtractor
    # A name that ends there: "og:image" is not the start of "og:image:type" (whose "image/jpeg" took the place of the
    # image's address). The start is free, as in Readability: "og:article:author" gives "article:author".
    META_PROPERTY = Regexp.new(
      "#{WS}*(article|dc|dcterm|og|twitter)#{WS}*:#{WS}*(author|creator|description|published_time|title|site_name|" \
      "image|image:src|image:url|image:secure_url)(?![\\p{L}\\p{Mn}\\p{Nd}\\p{Pc}:.-])#{WS}*", Regexp::IGNORECASE
    )
    META_NAME = Regexp.new(
      "\\A#{WS}*(?:(dc|dcterm|og|twitter|parsely|weibo:(article|webpage))#{WS}*[-\\.:]#{WS}*)?" \
      "(author|creator|pub-date|description|title|site_name|date|image|image:src)#{WS}*\\z", Regexp::IGNORECASE
    )
    SPACES = Regexp.new("#{WS}+")
    SEPARATOR = %r{ [|\-–—\\/>»] }
    HIERARCHICAL = %r{ [\\/>»] }
    BEFORE_LAST_SEPARATOR = %r{(.*)[|\-–—\\/>»] .*}
    AFTER_FIRST_SEPARATOR = %r{[^|\-–—\\/>»]*[|\-–—\\/>»](.*)}
    SEPARATOR_CHARS = %r{[|\-–—\\/>»]+}

    ARTICLE_TYPES = %w[
      Article AdvertiserContentArticle NewsArticle AnalysisNewsArticle AskPublicNewsArticle BackgroundNewsArticle
      OpinionNewsArticle ReportageNewsArticle ReviewNewsArticle Report SatiricalArticle ScholarlyArticle
      MedicalScholarlyArticle SocialMediaPosting BlogPosting LiveBlogPosting DiscussionForumPosting TechArticle
      APIReference Recipe HowTo
    ].to_h { |t| [t, true] }.freeze

    TITLE_KEYS = %w[dc:title dcterm:title og:title weibo:article:title weibo:webpage:title title twitter:title
                    parsely-title].freeze
    BYLINE_KEYS = %w[dc:creator dcterm:creator author parsely-author].freeze
    EXCERPT_KEYS = %w[dc:description dcterm:description og:description weibo:article:description
                      weibo:webpage:description description twitter:description].freeze
    PUBLISHED_KEYS = %w[article:published_time parsely-pub-date dc:date dcterm:date].freeze
    IMAGE_KEYS = %w[og:image twitter:image twitter:image:src og:image:url og:image:secure_url].freeze

    private

    def read_metadata
      json_ld = read_json_ld
      values = {}
      src = @src
      ss = StringScanner.new(src)

      @count.times do |i|
        next unless @keys[i] == META

        name = property = content = nil
        scanner = AttrScanner.at(src, @starts[i], ArticleExtractor.open_end(@doc, i), ss)
        while scanner.next?
          next if scanner.value_start.negative?

          attribute = scanner.name
          value = scanner.raw_value
          if attribute.casecmp?("name")
            name ||= ArticleExtractor.decode(value)
          elsif attribute.casecmp?("property")
            property ||= ArticleExtractor.decode(value)
          elsif attribute.casecmp?("content")
            content ||= ArticleExtractor.decode(value)
          end
        end
        next if content.nil?

        content = trim(ArticleExtractor.u8(content))
        next if content.empty?

        matched = false
        unless property.nil?
          ArticleExtractor.u8(property).scan(META_PROPERTY) do
            key = Regexp.last_match(0).gsub(SPACES, "").downcase
            values[key] = content # the last one counts, as in Readability
            matched = true
          end
        end
        next if matched || name.nil?

        name = ArticleExtractor.u8(name)
        values[name.gsub(SPACES, "").downcase.tr(".", ":")] = content if META_NAME.match?(name)
      end

      get = lambda do |keys|
        keys.each do |key|
          value = values[key]
          return value if value && !trim(value).empty?
        end
        nil
      end

      metadata = {
        title: json_ld[:title] || get.call(TITLE_KEYS),
        byline: json_ld[:byline] || get.call(BYLINE_KEYS),
        excerpt: json_ld[:excerpt] || get.call(EXCERPT_KEYS),
        site_name: json_ld[:site_name] || get.call(%w[og:site_name]),
        published_time: json_ld[:published_time] || get.call(PUBLISHED_KEYS),
        image: json_ld[:image] || get.call(IMAGE_KEYS)
      }

      # article:author is often the address of the author's page, which is no name
      if metadata[:byline].nil? && (author = get.call(%w[article:author])) && !author.include?("://")
        metadata[:byline] = author
      end

      %i[title byline excerpt site_name published_time].each { |k| metadata[k] = tidy(metadata[k]) }
      image = metadata[:image]
      metadata[:image] = image.nil? ? nil : web_address(resolve(trim(image)))
      metadata
    end

    # The values may hold entities written twice ("&amp;amp;") and line breaks.
    def tidy(value)
      return nil if value.nil?

      value = trim(ArticleExtractor.u8(Decode.decode(value.b, false)).gsub(SPACES, " "))
      value.empty? ? nil : value
    end

    # Trimmed of Unicode whitespace (.NET's Trim), as UTF-8.
    def trim(s)
      t = Chars.trim_space(s.b)
      t = t.dup if t.frozen?
      t.force_encoding(Encoding::UTF_8)
    end

    # The address when it is an http or https one (made absolute, or relative on a page without an address); nil
    # otherwise.
    def web_address(url)
      return nil if url.empty?

      scheme = url.b[JsonLdReader::SCHEME]
      # a one-letter scheme is a drive letter: a file path
      if scheme && scheme.bytesize > 1
        return nil unless scheme.casecmp?("http") || scheme.casecmp?("https")

        return Links.absolute_url(url.b) ? url : nil
      end
      # relative: it has no scheme of its own, unless a ':' comes before any '/', '?' or '#'
      colon = url.index(":")
      stop = url.index(%r{[/?#]})
      colon && (stop.nil? || colon < stop) ? nil : url
    end

    # A URL from the metadata made absolute against the page, when the page has an address.
    def resolve(url)
      base = @doc.base
      return url if base.nil?

      ArticleExtractor.u8(JsonLdReader.resolve(url.b, base))
    end

    # ----- JSON-LD -----

    # The metadata of the first item of an article type in the JSON-LD of the page. The blocks are read by
    # JsonLdReader (arrays and "@graph" opened, broken blocks put right where it can be done); the fields are taken
    # as Readability takes them. {"@id"} references are not followed on purpose: on real pages the publisher they lead
    # to is the company rather than the site, and the "primaryimage" may be any picture of the text, while
    # og:site_name and og:image, which come next, are what the site meant.
    def read_json_ld
      JsonLdReader.read(@doc).items.each do |item|
        item.types.each do |type|
          return read_article(item.value) if article_type?(type)
        end
      end
      {}
    end

    def article_type?(type)
      return false if type.nil? || type.empty?

      slash = type.rindex("/")
      type = type[(slash + 1)..] if slash # "http://example.org/vocab/NewsArticle"
      ARTICLE_TYPES.key?(type)
    end

    def read_article(article)
      metadata = {}

      # strings as written: entities are decoded once, by tidy, as for the meta tags
      name = json_string(article, "name")
      headline = json_string(article, "headline")
      if name && headline && name != headline
        # both: the name, unless only the headline is like the title of the page
        page_title = article_title
        metadata[:title] =
          if page_title && ArticleExtractor.text_similarity(headline, page_title) > 0.75 &&
             ArticleExtractor.text_similarity(name, page_title) <= 0.75
            headline
          else
            name
          end
      else
        metadata[:title] = headline || name
      end

      metadata[:byline] = names(article["author"]) if article.key?("author")
      metadata[:excerpt] = json_string(article, "description")
      publisher = article["publisher"]
      metadata[:site_name] = json_string(publisher, "name") if publisher.is_a?(JsonObject)
      metadata[:published_time] = json_string(article, "datePublished")
      metadata[:image] = image_url(article["image"]) if article.key?("image")
      metadata
    end

    def json_string(element, property)
      value = element[property]
      return nil unless value.is_a?(String)

      value = trim(ArticleExtractor.u8(value))
      value.empty? ? nil : value
    end

    # "name" of an object, the names of an array of them joined with ", ", or a plain string.
    def names(author)
      case author
      when String
        ArticleExtractor.u8(author)
      when JsonObject
        json_string(author, "name")
      when Array
        names = []
        author.each do |item|
          one = names(item)
          names << trim(one) if one && !one.empty?
        end
        names.empty? ? nil : names.join(", ")
      end
    end

    def image_url(image)
      case image
      when String
        ArticleExtractor.u8(image)
      when JsonObject
        json_string(image, "url") || json_string(image, "contentUrl")
      when Array
        image.each do |item|
          url = image_url(item)
          return url if url && !url.empty?
        end
        nil
      end
    end

    # ----- the title -----

    def page_title
      @count.times do |i|
        next unless @keys[i] == TITLE

        text = trim(ArticleExtractor.u8(@doc.at(i).text_bytes))
        return text.empty? ? nil : text
      end
      nil
    end

    # Readability's _getArticleTitle: the <title> without the name of the site ("Title | Site", "Site: Title"), or
    # the only <h1> when the title is too short or too long.
    def article_title
      return @article_title unless @article_title == :unknown

      @article_title = find_article_title
    end

    def find_article_title
      original = page_title
      return heading if original.nil?

      title = original
      hierarchical = false

      if SEPARATOR.match?(title)
        hierarchical = HIERARCHICAL.match?(title)
        # before the last separator; if that is too short, after the first one
        title = original.gsub(BEFORE_LAST_SEPARATOR, '\1')
        title = original.gsub(AFTER_FIRST_SEPARATOR, '\1') if word_count(title) < 3
      elsif title.include?(": ")
        found = false
        want = trim(title)
        @count.times do |i|
          key = @keys[i]
          next unless key == H1 || key == H2

          if trim(ArticleExtractor.u8(@doc.at(i).text_bytes)) == want
            found = true
            break
          end
        end
        unless found
          title = original[(original.rindex(":") + 1)..]
          if word_count(title) < 3
            title = original[(original.index(":") + 1)..]
          elsif word_count(original[0, original.index(":")]) > 5
            title = original
          end
        end
      elsif Chars.utf16_length(title.b) > 150 || Chars.utf16_length(title.b) < 15
        h1 = heading
        title = h1 if h1
      end

      title = trim(title).gsub(SPACES, " ")
      words = word_count(title)
      if words <= 4 && (!hierarchical || words != word_count(original.gsub(SEPARATOR_CHARS, "")) - 1)
        title = original
      end
      title
    end

    # The text of the only <h1> of the page; nil when it has none or more than one.
    def heading
      found = nil
      @count.times do |i|
        next unless @keys[i] == H1
        return nil if found

        found = @doc.at(i).text_bytes
      end
      return nil if found.nil?

      found = trim(ArticleExtractor.u8(found))
      found.empty? ? nil : found
    end

    def word_count(text)
      trim(text).split(SPACES).count { |w| !w.empty? }
    end
  end
end
