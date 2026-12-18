# frozen_string_literal: true

# Benchmarks of fasthtmlparser against Nokogiri (libxml2's HTML4 parser and the HTML5 parser gumbo) and Oga: parsing
# pages, scraping records (parse + extract), converting a page to Markdown against reverse_markdown (on Nokogiri), and
# sanitizing untrusted HTML against the sanitize gem (Sanitize::Config::RELAXED), Loofah and rails-html-sanitizer (all
# on Nokogiri), and reading the JSON-LD of a page against Nokogiri + JSON.parse of its blocks. Every scraper is first
# checked to return exactly the same records.
#
#   bundle install          (in this folder)
#   bundle exec ruby bench.rb [seconds per measurement, default 2] [sections, default parse,scrape,markdown,sanitize,jsonld]
#
# The library itself is loaded from ../lib (the Gemfile points there), so the benchmark always runs the working copy.

require "fasthtmlparser"
require "nokogiri"
require "reverse_markdown"
require "sanitize"
require "loofah"
require "rails-html-sanitizer"
require "json"

TESTDATA = File.expand_path("../testdata", __dir__)

def read(name)
  File.binread(File.join(TESTDATA, name)).force_encoding(Encoding::UTF_8)
end

def now
  Process.clock_gettime(Process::CLOCK_MONOTONIC, :nanosecond)
end

# Median time per call in microseconds: batches of calls for about `seconds`, after a one-second warm-up.
def measure(seconds)
  batch = 1
  loop do
    t = now
    batch.times { yield }
    break if now - t > 20_000_000

    batch *= 2
  end
  warm_until = now + 1_000_000_000
  yield while now < warm_until
  GC.start
  samples = []
  stop = now + (seconds * 1e9).to_i
  while now < stop
    t = now
    batch.times { yield }
    samples << (now - t) / 1000.0 / batch
  end
  samples.sort[samples.size / 2]
end

# Memory allocated by one call, with the GC off: Ruby objects (40 bytes each) and what was malloc'ed besides (string
# and array buffers; Nokogiri gives libxml2 Ruby's malloc). In KB.
def allocated_kb
  GC.start
  GC.disable
  before = GC.stat
  yield
  after = GC.stat
  GC.enable
  objects = after[:total_allocated_objects] - before[:total_allocated_objects]
  malloced = after[:malloc_increase_bytes] - before[:malloc_increase_bytes]
  (objects * 40 + malloced) / 1024.0
end

def fmt_kb(kb)
  kb >= 1024 ? format("%.1f MB", kb / 1024) : format("%d KB", kb.round)
end

def fmt(us)
  us >= 1000 ? format("%.2f ms", us / 1000) : format("%d μs", us.round)
end

def last_word(s)
  s.split(" ").last.to_s
end

# ----- scrapers: each gives [title, price, rating] for books and [text, author, tags] for quotes -----

Q = FastHtmlParser::Query

BOOK_SCRAPERS = {
  "fasthtmlparser find" => lambda do |page|
    FastHtmlParser.parse(page).find_all(Q.by(:article).has_class("product_pod")).map do |pod|
      [
        pod.find(Q.by(:h3)).find(Q.by(:a)).attr("title"),
        pod.find(Q.by(:p).has_class("price_color")).text,
        last_word(pod.find(Q.by(:p).has_class("star-rating")).attr("class"))
      ]
    end
  end,
  "fasthtmlparser CSS" => lambda do |page|
    FastHtmlParser.parse(page).css("article.product_pod").map do |pod|
      [pod.css_first("h3 a").attr("title"), pod.css_first("p.price_color").text,
       last_word(pod.css_first("p.star-rating").attr("class"))]
    end
  end,
  "fasthtmlparser XPath" => lambda do |page|
    FastHtmlParser.parse(page).xpath("//article[@class='product_pod']").map do |pod|
      [pod.xpath_value(".//h3/a/@title"), pod.xpath_value(".//p[@class='price_color']"),
       last_word(pod.xpath_value(".//p[contains(@class,'star-rating')]/@class"))]
    end
  end,
  "Nokogiri HTML4 CSS" => lambda do |page|
    Nokogiri::HTML4(page).css("article.product_pod").map do |pod|
      [pod.at_css("h3 a")["title"], pod.at_css("p.price_color").text.strip,
       last_word(pod.at_css("p.star-rating")["class"])]
    end
  end,
  "Nokogiri HTML4 XPath" => lambda do |page|
    Nokogiri::HTML4(page).xpath("//article[@class='product_pod']").map do |pod|
      [pod.xpath("string(.//h3/a/@title)"), pod.xpath("string(.//p[@class='price_color'])").strip,
       last_word(pod.xpath("string(.//p[contains(@class,'star-rating')]/@class)"))]
    end
  end,
  "Nokogiri HTML5 CSS" => lambda do |page|
    Nokogiri::HTML5(page).css("article.product_pod").map do |pod|
      [pod.at_css("h3 a")["title"], pod.at_css("p.price_color").text.strip,
       last_word(pod.at_css("p.star-rating")["class"])]
    end
  end,
  "Nokogiri HTML5 XPath" => lambda do |page|
    Nokogiri::HTML5(page).xpath("//article[@class='product_pod']").map do |pod|
      [pod.xpath("string(.//h3/a/@title)"), pod.xpath("string(.//p[@class='price_color'])").strip,
       last_word(pod.xpath("string(.//p[contains(@class,'star-rating')]/@class)"))]
    end
  end,
  "Oga CSS" => lambda do |page|
    Oga.parse_html(page).css("article.product_pod").map do |pod|
      [pod.at_css("h3 a").get("title"), pod.at_css("p.price_color").text.strip,
       last_word(pod.at_css("p.star-rating").get("class"))]
    end
  end,
  "Oga XPath" => lambda do |page|
    Oga.parse_html(page).xpath("//article[@class='product_pod']").map do |pod|
      [pod.xpath("string(.//h3/a/@title)"), pod.xpath("string(.//p[@class='price_color'])").strip,
       last_word(pod.xpath("string(.//p[contains(@class,'star-rating')]/@class)"))]
    end
  end
}.freeze

QUOTE_SCRAPERS = {
  "fasthtmlparser find" => lambda do |page|
    FastHtmlParser.parse(page).find_all(Q.by(:div).has_class("quote")).map do |q|
      [q.find(Q.by(:span).has_class("text")).text, q.find(Q.by(:small).has_class("author")).text,
       q.find_all(Q.by(:a).has_class("tag")).map(&:text).join(",")]
    end
  end,
  "fasthtmlparser CSS" => lambda do |page|
    FastHtmlParser.parse(page).css("div.quote").map do |q|
      [q.css_first("span.text").text, q.css_first("small.author").text, q.css("a.tag").map(&:text).join(",")]
    end
  end,
  "fasthtmlparser XPath" => lambda do |page|
    FastHtmlParser.parse(page).xpath("//div[@class='quote']").map do |q|
      [q.xpath_value(".//span[@class='text']"), q.xpath_value(".//small[@class='author']"),
       q.xpath_values(".//a[@class='tag']").join(",")]
    end
  end,
  "Nokogiri HTML4 CSS" => lambda do |page|
    Nokogiri::HTML4(page).css("div.quote").map do |q|
      [q.at_css("span.text").text.strip, q.at_css("small.author").text.strip,
       q.css("a.tag").map { |a| a.text.strip }.join(",")]
    end
  end,
  "Nokogiri HTML5 CSS" => lambda do |page|
    Nokogiri::HTML5(page).css("div.quote").map do |q|
      [q.at_css("span.text").text.strip, q.at_css("small.author").text.strip,
       q.css("a.tag").map { |a| a.text.strip }.join(",")]
    end
  end,
  "Oga CSS" => lambda do |page|
    Oga.parse_html(page).css("div.quote").map do |q|
      [q.at_css("span.text").text.strip, q.at_css("small.author").text.strip,
       q.css("a.tag").map { |a| a.text.strip }.join(",")]
    end
  end
}.freeze

# From the HTML string to the Markdown string, parsing included.
MARKDOWN = {
  "fasthtmlparser" => ->(p) { FastHtmlParser.parse(p).markdown },
  "reverse_markdown" => ->(p) { ReverseMarkdown.convert(p, unknown_tags: :bypass, github_flavored: true) }
}.freeze

# From the HTML string to the sanitized HTML string, parsing included. Each with its own rules (which tags and
# attributes it keeps differs a little), all with their usual setting for untrusted HTML.
RAILS_SANITIZER = Rails::HTML5::SafeListSanitizer.new
SANITIZERS = {
  "fasthtmlparser" => ->(p) { FastHtmlParser::Html.sanitize(p) },
  "sanitize (RELAXED)" => ->(p) { Sanitize.fragment(p, Sanitize::Config::RELAXED) },
  "Loofah (:prune)" => ->(p) { Loofah.html5_fragment(p).scrub!(:prune).to_s },
  "rails-html-sanitizer" => ->(p) { RAILS_SANITIZER.sanitize(p) }
}.freeze

# A comment as a user might post it, with a few of the usual attacks in it.
COMMENT = <<~HTML
  <p>Thanks for the <b>great</b> article! I tried the <a href="https://example.com/docs?a=1&amp;b=2" title="docs">examples</a>
  and they work.</p><ul><li>One <i>thing</i>:</li><li>the <code>sanitize</code> call <img src=x onerror=alert(1)></li></ul>
  <blockquote style="color:red;background:url(javascript:alert(1))">Quote <script>alert(1)</script></blockquote>
  <p onclick="steal()">See <a href="javascript:alert(1)">this</a> and <a href="/local/page">that</a>.
  <table><tr><td>a<td>b</table><iframe src="https://evil.example/"></iframe><p>Bye &copy; 2026</p>
HTML

PARSERS = {
  "fasthtmlparser" => ->(p) { FastHtmlParser.parse(p) },
  "Nokogiri HTML4" => ->(p) { Nokogiri::HTML4(p) },
  "Nokogiri HTML5" => ->(p) { Nokogiri::HTML5(p) },
  "Oga" => ->(p) { Oga.parse_html(p) }
}.freeze

def check_same_records(name, page, scrapers)
  expected = nil
  scrapers.each do |label, scraper|
    records = scraper.call(page)
    raise "#{name}: #{label} found no records" if records.empty?

    expected ||= records
    next if records == expected

    diff = records.zip(expected).find { |a, b| a != b }
    raise "#{name}: #{label} gives other records than #{scrapers.keys.first}: #{diff.inspect}"
  end
  expected.size
end

def main(argv)
  seconds = (argv[0] || 2).to_f
  books = read("books/index.html")
  quotes = read("quotes/page1.html")
  laptops = read("webscraper/laptops.html")
  pages = [
    ["quotes, 11 KB", quotes],
    ["laptops, 38 KB", laptops],
    ["books, 51 KB", books],
    ["books x10, 510 KB", books * 10],
    ["books without `</li>` `</p>`", books.gsub("</li>", "").gsub("</p>", "")]
  ]

  sections = (argv[1] || "parse,scrape,markdown,sanitize,jsonld").split(",")
  parse_and_scrape = sections.include?("parse") || sections.include?("scrape")
  if parse_and_scrape
    require "oga" # only there: its native part needs a C toolchain on Windows
    n_books = check_same_records("books", books, BOOK_SCRAPERS)
    n_quotes = check_same_records("quotes", quotes, QUOTE_SCRAPERS)
    puts "every scraper returns the same records (books: #{n_books}, quotes: #{n_quotes})"
    puts
  end
  jit = defined?(RubyVM::YJIT) && RubyVM::YJIT.enabled? ? "YJIT on" : "no JIT"
  puts "Ruby #{RUBY_VERSION} (#{RUBY_PLATFORM}, #{jit}), Nokogiri #{Nokogiri::VERSION} " \
       "(libxml2 #{Nokogiri::VERSION_INFO.dig('libxml', 'loaded')})" \
       "#{", Oga #{Oga::VERSION}" if parse_and_scrape}, reverse_markdown #{Gem.loaded_specs['reverse_markdown'].version}, " \
       "sanitize #{Sanitize::VERSION}, Loofah #{Loofah::VERSION}, " \
       "rails-html-sanitizer #{Gem.loaded_specs['rails-html-sanitizer'].version}; " \
       "median time per call"
  puts

  bench_parse(seconds, pages) if sections.include?("parse")
  bench_scrape(seconds, books, quotes) if sections.include?("scrape")
  bench_markdown(seconds, pages) if sections.include?("markdown")
  bench_sanitize(seconds, [["a comment, #{COMMENT.bytesize} B", COMMENT]] + pages.first(3)) if sections.include?("sanitize")
  bench_json_ld(seconds, [["laptops + JSON-LD", with_json_ld(laptops)], ["books + JSON-LD", with_json_ld(books)]]) if sections.include?("jsonld")
end

# The page with the JSON-LD a shop writes: a "@graph" with the organization, the site and the breadcrumbs, and an
# ItemList of the products of the page (names, links, images and prices read from the page itself).
def with_json_ld(page)
  doc = FastHtmlParser.parse(page, "https://shop.example.com/catalog/")
  products = doc.css("article.product_pod, div.thumbnail").map.with_index(1) do |pod, i|
    link = pod.css_first("h3 a, a.title")
    {
      "@type" => "ListItem", "position" => i,
      "item" => {
        "@type" => "Product", "name" => link.attr("title"), "url" => link.attr("href"),
        "image" => pod.css_first("img").attr("src"),
        "offers" => { "@type" => "Offer", "price" => pod.css_first(".price_color, .price").text.delete("^0-9.").to_f,
                      "priceCurrency" => "GBP", "availability" => "https://schema.org/InStock" }
      }
    }
  end
  graph = {
    "@context" => "https://schema.org",
    "@graph" => [
      { "@type" => "Organization", "@id" => "https://shop.example.com/#org", "name" => "Shop & Co", "url" => "https://shop.example.com/",
        "logo" => { "@type" => "ImageObject", "url" => "https://shop.example.com/logo.png" } },
      { "@type" => "WebSite", "@id" => "https://shop.example.com/#website", "url" => "https://shop.example.com/",
        "publisher" => { "@id" => "https://shop.example.com/#org" } },
      { "@type" => "BreadcrumbList", "itemListElement" => [
        { "@type" => "ListItem", "position" => 1, "name" => "Home", "item" => "https://shop.example.com/" },
        { "@type" => "ListItem", "position" => 2, "name" => "Catalog", "item" => "https://shop.example.com/catalog/" }
      ] }
    ]
  }
  list = { "@context" => "https://schema.org", "@type" => "ItemList", "itemListElement" => products }
  blocks = [graph, list].map { |b| "<script type=\"application/ld+json\">\n#{JSON.pretty_generate(b)}\n</script>\n" }.join
  page.sub("</head>", "#{blocks}</head>")
end

JSON_LD = {
  "fasthtmlparser" => ->(p) { FastHtmlParser.parse(p, "https://shop.example.com/catalog/").json_ld.items },
  "Nokogiri HTML4 + JSON.parse" => lambda { |p|
    Nokogiri::HTML4(p).css('script[type="application/ld+json"]').map { |s| JSON.parse(s.text) }
  },
  "Nokogiri HTML5 + JSON.parse" => lambda { |p|
    Nokogiri::HTML5(p).css('script[type="application/ld+json"]').map { |s| JSON.parse(s.text) }
  }
}.freeze

def bench_json_ld(seconds, pages)
  puts
  puts "Read the JSON-LD of a page (parse + find the blocks + read them; time, and memory allocated per call):"
  puts
  puts "| Page | #{JSON_LD.keys.join(' | ')} |"
  puts "|---|#{'---:|' * JSON_LD.size}"
  pages.each do |label, page|
    items = FastHtmlParser.parse(page).json_ld
    raise "#{label}: JSON-LD not read" unless items.errors.empty? && items.items.size == 4 && items.find_all("Product").size >= 6

    JSON_LD.each { |name, read| raise "#{label}: #{name} reads nothing" if read.call(page).size != 2 && name != "fasthtmlparser" }
    times = JSON_LD.values.map { |read| measure(seconds) { read.call(page) } }
    memory = JSON_LD.values.map { |read| allocated_kb { read.call(page) } }
    cells = times.zip(memory).each_with_index.map do |(t, kb), i|
      ratio = i.zero? ? "" : format(" (%.1fx)", t / times[0])
      "#{fmt(t)}#{ratio}, #{fmt_kb(kb)}"
    end
    puts "| #{label}, #{page.bytesize / 1024} KB | #{cells.join(' | ')} |"
  end
end

def bench_parse(seconds, pages)
  puts "Parse a page:"
  puts
  puts "| Page | #{PARSERS.keys.join(' | ')} |"
  puts "|---|#{'---:|' * PARSERS.size}"
  pages.each do |label, page|
    cells = PARSERS.map do |name, parse|
      # Oga is slow on the big page: shorter measurements are enough
      measure(name == "Oga" ? [seconds / 2, 0.2].max : seconds) { parse.call(page) }
    end
    best = cells.min
    puts "| #{label} | #{cells.map { |c| c == best ? "**#{fmt(c)}**" : fmt(c) }.join(' | ')} |"
  end
  puts
end

def bench_scrape(seconds, books, quotes)
  puts "Scrape a page (parse + extract the records):"
  puts
  puts "| Task | Time |"
  puts "|---|---:|"
  [["books", books, BOOK_SCRAPERS], ["quotes", quotes, QUOTE_SCRAPERS]].each do |name, page, scrapers|
    scrapers.each do |label, scraper|
      puts "| #{name}, #{label} | #{fmt(measure(seconds) { scraper.call(page) })} |"
    end
  end
  puts
end

def bench_markdown(seconds, pages)
  puts "Convert a page to Markdown (parse + convert; time, and memory allocated per call):"
  puts
  puts "| Page | #{MARKDOWN.keys.join(' | ')} |"
  puts "|---|#{'---:|' * MARKDOWN.size}"
  # not "books x10": Nokogiri keeps only the first of ten <html> documents, so reverse_markdown converts a tenth of it
  pages.first(3).each do |label, page|
    raise "#{label}: no Markdown" if MARKDOWN.values.any? { |convert| convert.call(page).strip.empty? }

    times = MARKDOWN.values.map { |convert| measure(seconds) { convert.call(page) } }
    memory = MARKDOWN.values.map { |convert| allocated_kb { convert.call(page) } }
    cells = times.zip(memory).each_with_index.map do |(t, kb), i|
      ratio = i.zero? ? "" : format(" (%.0fx)", t / times[0])
      "#{fmt(t)}#{ratio}, #{fmt_kb(kb)}"
    end
    puts "| #{label} | #{cells.join(' | ')} |"
  end
end

def bench_sanitize(seconds, pages)
  puts
  puts "Sanitize untrusted HTML (parse + sanitize; time, and memory allocated per call):"
  puts
  puts "| Input | #{SANITIZERS.keys.join(' | ')} |"
  puts "|---|#{'---:|' * SANITIZERS.size}"
  pages.each do |label, page|
    SANITIZERS.each do |name, sanitize|
      out = sanitize.call(page)
      raise "#{label}: #{name} gives nothing" if out.strip.empty?
      raise "#{label}: #{name} keeps a script" if out.match?(/<script|onerror|javascript:/i)
    end

    times = SANITIZERS.values.map { |sanitize| measure(seconds) { sanitize.call(page) } }
    memory = SANITIZERS.values.map { |sanitize| allocated_kb { sanitize.call(page) } }
    cells = times.zip(memory).each_with_index.map do |(t, kb), i|
      ratio = i.zero? ? "" : format(" (%.0fx)", t / times[0])
      "#{fmt(t)}#{ratio}, #{fmt_kb(kb)}"
    end
    puts "| #{label} | #{cells.join(' | ')} |"
  end
end

main(ARGV)
