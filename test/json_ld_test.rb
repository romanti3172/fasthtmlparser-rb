# frozen_string_literal: true

require_relative "test_helper"
require "bigdecimal"

# HtmlDocument#json_ld and the item model (JsonLdTests of the .NET version): the blocks of a page as shops write them,
# the mistakes in them that are put right, and the getters.
class JsonLdTest < Minitest::Test
  def read(html, url = "")
    FastHtmlParser.parse(html, url).json_ld
  end

  def page(*blocks)
    "<html><head>#{blocks.map { |b| "<script type=\"application/ld+json\">#{b}</script>" }.join}</head><body></body></html>"
  end

  # ----- what the shops write -----

  def test_product_with_an_offer
    data = read(page('{"@context":"https://schema.org","@type":"Product","name":"X","offers":{"@type":"Offer","price":"21699","priceCurrency":"RUB"}}'))

    assert_equal 1, data.items.size
    assert_empty data.errors
    product = data.items[0]
    assert_equal :json_ld, product.source
    assert_equal ["Product"], product.types
    assert product.is?("Product")
    assert product.is?("product")
    assert product.is?("https://schema.org/Product")
    refute product.is?("Offer")
    assert_equal "X", product.string("name")

    offer = product.item("offers")
    assert offer.is?("Offer")
    assert_equal BigDecimal("21699"), offer.decimal("price")
    assert_equal "21699", offer.string("price")
    assert_equal "RUB", offer.string("priceCurrency")
    assert_same product, data.find("Product")
    assert_equal BigDecimal("21699"), data.find("Offer").decimal("price")
  end

  def test_graph_is_opened
    data = read(page(<<~JSON))
      {"@context":"https://schema.org/","@graph":[{"@type":"BreadcrumbList","itemListElement":[{"@type":"ListItem","position":1,"name":"Главная","item":"https://www.mvideo.ru/"}]},
      {"@type":"Product","name":"Смартфон Apple iPhone 16 128GB Black (без RuStore)","sku":"30074323","brand":{"@type":"Brand","name":"Apple"},
      "offers":{"@type":"Offer","url":"https://www.mvideo.ru/products/30074323","price":69999,"priceCurrency":"RUB","availability":"https://schema.org/InStock"}}]}
    JSON

    assert_equal %w[BreadcrumbList Product], data.items.map { |i| i.types[0] }
    product = data.find("Product")
    assert_equal "Apple", product.item("brand").string("name")
    assert_equal "30074323", product.string("sku")
    assert_equal BigDecimal("69999"), product.item("offers").decimal("price")
    assert_equal "69999", product.item("offers").string("price")
    assert_equal "https://schema.org/InStock", product.item("offers").string("availability")
    assert_equal "Главная", data.find("ListItem").string("name")
  end

  def test_array_at_the_top_and_variants
    data = read(page(<<~JSON))
      [{"@context":"https://schema.org","@type":"ProductGroup","@id":"https://www.nike.com/t/air-force-1#group","name":"Air Force 1 Low Men's Shoes","productGroupID":"XVPIszaq",
      "hasVariant":[{"@type":"Product","name":"Size 6","size":"6","offers":{"@type":"Offer","price":73.97,"priceCurrency":"USD"}},
      {"@type":"Product","name":"Size 6.5","size":"6.5","offers":{"@type":"Offer","price":"73.97","priceCurrency":"USD","availability":"https://schema.org/OutOfStock"}}]}]
    JSON

    assert_equal 1, data.items.size
    assert_equal "https://www.nike.com/t/air-force-1#group", data.items[0].id
    refute data.items[0].is?("Product")

    variants = data.find_all("Product")
    assert_equal 2, variants.size
    assert_equal ["6", "6.5"], variants.map { |v| v.string("size") }
    assert_equal BigDecimal("73.97"), variants[0].item("offers").decimal("price")
    assert_equal BigDecimal("73.97"), variants[1].item("offers").decimal("price")
    assert_equal 2, data.items[0].items("hasVariant").size
    assert_same data.items[0], data.find_by_id("https://www.nike.com/t/air-force-1#group")
  end

  def test_trailing_comma_after_the_block
    data = read(<<~HTML)
      <script type="application/ld+json">
      {"@context":"https://schema.org","@type":"BreadcrumbList","itemListElement":[
      {"@type":"ListItem","position":1,"item":{"@id":"https://kaspi.kz/shop/","name":"Kaspi Магазин"}},
      {"@type":"ListItem","position":2,"item":{"@id":"https://kaspi.kz/shop/c/smartphones%20and%20gadgets","name":"Телефоны и гаджеты"}},
      {"@type":"ListItem","position":3,"item":{"@id":"https://kaspi.kz/shop/c/smartphones","name":"Смартфоны"}}]},
      </script>
    HTML

    assert_empty data.errors
    crumbs = data.find("BreadcrumbList").items("itemListElement")
    # "item" has a name of its own: a crumb, not a reference to follow
    assert_equal ["Kaspi Магазин", "Телефоны и гаджеты", "Смартфоны"], crumbs.map { |c| c.item("item").string("name") }
    assert_equal %w[1 2 3], crumbs.map { |c| c.string("position") }
    assert_equal "https://kaspi.kz/shop/c/smartphones", crumbs[2].url("item")
  end

  def test_relative_addresses_are_made_absolute
    block = <<~JSON
      {"@context":"https://schema.org","@type":"BreadcrumbList","itemListElement":[
      {"@type":"ListItem","position":1,"name":"Главная","item":"/"},
      {"@type":"ListItem","position":2,"name":"Электроника","item":"/c/el"},
      {"@type":"ListItem","position":3,"item":{"@id":"/c/phones","name":"Смартфоны"}}]}
    JSON
    crumbs = read(page(block), "https://shop.example.com/p/iphone-16").find("BreadcrumbList").items("itemListElement")
    assert_equal ["https://shop.example.com/", "https://shop.example.com/c/el", "https://shop.example.com/c/phones"], crumbs.map { |c| c.url("item") }

    # without the address of the page they stay as written
    crumbs = read(page(block)).find("BreadcrumbList").items("itemListElement")
    assert_equal "/c/el", crumbs[1].url("item")
  end

  def test_images_as_strings_arrays_and_objects
    product = read(page(<<~JSON), "https://example.com/p/1").items[0]
      {"@type":"Product","name":"x",
       "image":["/i/1.jpg",{"@type":"ImageObject","url":"https://cdn.example.com/2.jpg"},{"@type":"ImageObject","contentUrl":"3.jpg"}],
       "logo":{"@type":"ImageObject","url":"/logo.png"}}
    JSON

    assert_equal "https://example.com/i/1.jpg", product.url("image")
    assert_equal ["https://example.com/i/1.jpg", "https://cdn.example.com/2.jpg", "https://example.com/p/3.jpg"], product.urls("image")
    assert_equal "https://example.com/logo.png", product.url("logo")
    assert_nil product.url("video")
    assert_empty product.urls("video")
  end

  def test_html_entities_in_strings_are_decoded
    product = read(page('{"@type":"Product","name":"Сметана 15%, 250&nbsp;г","brand":"Tom &amp; Jerry","description":"AT&T  "}')).items[0]

    assert_equal "Сметана 15%, 250\u00a0г", product.string("name")
    assert_equal "Tom & Jerry", product.string("brand")
    assert_equal "AT&T", product.string("description")
    # the value itself is as the page wrote it
    assert_equal "Tom &amp; Jerry", product.value["brand"]
    assert_equal "Tom &amp; Jerry", product["brand"]
  end

  def test_references_by_id_are_followed
    data = read(page(<<~JSON))
      {"@context":"https://schema.org","@graph":[
       {"@type":"WebPage","@id":"https://example.com/p/#webpage","name":"Page","breadcrumb":{"@id":"https://example.com/p/#breadcrumb"},"isPartOf":{"@id":"https://example.com/#website"}},
       {"@type":"BreadcrumbList","@id":"https://example.com/p/#breadcrumb","itemListElement":[{"@type":"ListItem","position":1,"name":"Home"}]},
       {"@type":"WebSite","@id":"https://example.com/#website","name":"Example","publisher":{"@id":"https://example.com/#org"}},
       {"@type":"Organization","@id":"https://example.com/#org","name":"Example Inc.","logo":{"@type":"ImageObject","@id":"https://example.com/#logo","url":"https://example.com/logo.png"}}]}
    JSON

    web_page = data.find("WebPage")
    assert_same data.find("BreadcrumbList"), web_page.item("breadcrumb")
    assert_equal "Example Inc.", web_page.item("isPartOf").item("publisher").string("name")
    # an id that is nowhere on the page: the reference itself
    missing = read(page('{"@type":"WebPage","breadcrumb":{"@id":"#none"}}')).items[0].item("breadcrumb")
    assert_equal "#none", missing.id
    assert_empty missing.types
    # nested items are found by id too; references are not items
    assert_equal "https://example.com/logo.png", data.find_by_id("https://example.com/#logo").url("url")
    assert data.find_by_id("https://example.com/p/#breadcrumb").is?("BreadcrumbList")
    assert_nil data.find_by_id("#none")
  end

  def test_url_of_a_reference_is_the_address_of_the_item
    data = read(page(<<~JSON))
      {"@context":"https://schema.org","@graph":[
       {"@type":"Article","@id":"https://example.com/p/#article","image":{"@id":"https://example.com/p/#primaryimage"},"thumbnailUrl":"https://example.com/t.jpg"},
       {"@type":"ImageObject","@id":"https://example.com/p/#primaryimage","url":"https://example.com/photo.jpg","contentUrl":"https://example.com/photo.jpg"}]}
    JSON

    article = data.find("Article")
    assert_equal "https://example.com/photo.jpg", article.url("image")
    assert_equal ["https://example.com/photo.jpg"], article.urls("image")
    # an id that is nowhere on the page: the id itself
    assert_equal "https://example.com/#none", read(page('{"@type":"Article","image":{"@id":"https://example.com/#none"}}')).items[0].url("image")
  end

  def test_blocks_of_the_page_in_order_with_positions
    first = '<script type="application/ld+json">{"@type":"Organization","name":"A"}</script>'
    second = '<script type="application/ld+json">[{"@type":"WebSite"},{"@type":"Product","name":"B"}]</script>'
    html = "<html><head><title>t</title>#{first}<script>var x = {\"@type\":\"Product\"};</script>" \
           "<script type=\"application/json\">{\"@type\":\"Product\"}</script></head><body><p>текст</p>#{second}</body></html>"

    data = read(html)
    assert_equal %w[Organization WebSite Product], data.items.map { |i| i.types[0] }
    assert_equal html.b.index(first.b), data.items[0].position
    assert_equal html.b.index(second.b), data.items[1].position # byte offsets
    assert_equal data.items[1].position, data.items[2].position
  end

  def test_type_attribute_variants
    ["application/ld+json", "APPLICATION/LD+JSON", " application/ld+json ", "application/ld+json; charset=utf-8"].each do |type|
      assert_equal 1, read("<script type=\"#{type}\">{\"@type\":\"Thing\"}</script>").items.size, type
    end
    ["application/json", "text/javascript", "application/ld+json2", "", "application/ld+ſon"].each do |type|
      assert_equal 0, read("<script type=\"#{type}\">{\"@type\":\"Thing\"}</script>").items.size, type
    end
    assert_equal 0, read('<script>{"@type":"Thing"}</script>').items.size
  end

  def test_types
    item = read(page('{"@type":["http://schema.org/Product","schema:Thing","https://example.com/vocab/Widget",""," "]}')).items[0]
    assert_equal ["Product", "Thing", "https://example.com/vocab/Widget"], item.types
    assert item.is?("thing")
    assert_equal "Product, Thing, https://example.com/vocab/Widget", item.to_s

    untyped = read(page('{"name":"no type"}')).items[0]
    assert_empty untyped.types
    assert_equal "no type", untyped.string("name")

    # find_all compares the whole type
    data = read(page('{"@type":"NewsArticle","author":{"@type":"Person","name":"A"}}'))
    assert_nil data.find("Article")
    assert_equal "A", data.find("person").string("name")
  end

  def test_case_is_compared_as_net_ordinal_ignore_case
    data = read(page('{"@type":"https://ſchema.org/Product"}', '{"@type":"ТОВАР"}'))
    assert_equal ["https://ſchema.org/Product"], data.items[0].types # "ſ" is no "s" there
    assert data.items[1].is?("товар")
  end

  def test_context_only_is_no_item
    data = read(page('{"@context":"https://schema.org"}', '{"@context":"https://schema.org","@graph":[]}', "[]", "{}", "42", '"text"'))
    assert_empty data.items
    assert_empty data.errors
    assert_empty read('<script type="application/ld+json"></script><script type="application/ld+json">  </script>').items
  end

  def test_graph_root_with_a_type_of_its_own_is_an_item_too
    data = read(page('{"@type":"WebPage","name":"page","@graph":[{"@type":"Product","name":"p"}]}'))
    assert_equal %w[WebPage Product], data.items.map { |i| i.types[0] }
    assert_equal 1, data.find_all("Product").size, "the graph is not walked twice"
  end

  # ----- mistakes put right -----

  def test_raw_line_breaks_and_tabs_in_strings
    data = read(page("{\"@type\":\"Product\",\"name\":\"Line one\nline two\",\"description\":\"a\tb\r\nc\u0001\"}"))
    assert_empty data.errors
    assert_equal "Line one\nline two", data.items[0].string("name")
    # the HTML parser reads the page with CR LF made LF, as .NET reads the block
    assert_match(/\Aa\tb\r?\nc\u0001\z/, data.items[0].string("description"))
  end

  def test_bad_escapes_in_strings
    item = read(page('{"@type":"Product","name":"Men\\\'s shoes","sku":"A\\B\\x","ok":"A\\"\\\\\\/","half":"\\u12"}')).items[0]
    assert_equal "Men's shoes", item.string("name")
    assert_equal "A\\B\\x", item.string("sku")
    assert_equal "A\"\\/", item.string("ok")
    assert_equal "\\u12", item.string("half")
  end

  def test_wrappers_comments_and_trailing_commas
    ['<![CDATA[{"@type":"Thing","name":"a"}]]>',
     "//<![CDATA[\n{\"@type\":\"Thing\",\"name\":\"a\"}\n//]]>",
     '<!--{"@type":"Thing","name":"a"}-->',
     '{"@type":"Thing","name":"a"};',
     ' {"@type":"Thing","name":"a",} ; ',
     "/* made by a plugin */ {\"@type\":\"Thing\", // a comment\n  \"name\":\"a\"}",
     '[{"@type":"Thing","name":"a"},]'].each do |block|
      data = read(page(block))
      assert_empty data.errors, block
      assert_equal 1, data.items.size, block
      assert_equal "a", data.items[0].string("name"), block
    end
  end

  def test_several_objects_in_one_block
    ['{"@type":"Organization"}{"@type":"Product"}',
     '{"@type":"Organization"} {"@type":"Product"}',
     '{"@type":"Organization"},{"@type":"Product"}',
     "{\"@type\":\"Organization\",\"name\":\"a\nb\"},\n{\"@type\":\"Product\"}"].each do |block|
      data = read(page(block))
      assert_empty data.errors, block
      assert_equal %w[Organization Product], data.items.map { |i| i.types[0] }, block
    end
  end

  def test_block_escaped_as_html
    data = read(page("{&quot;@type&quot;:&quot;Product&quot;,&quot;name&quot;:&quot;Tom &amp;amp; Jerry&quot;}", "{&#34;@type&#34;:&#34;Thing&#34;}"))
    assert_empty data.errors
    assert_equal "Tom & Jerry", data.find("Product").string("name")
    refute_nil data.find("Thing")

    # mangled beyond that: an error
    assert_equal 1, read(page("{ & #34;@type&# 34;: & #34;Thing&# 34;}")).errors.size
  end

  def test_broken_block_is_an_error_and_the_others_are_read
    html = page('{"@type":"Organization","name":"A"}', '{"@type":"Product","name":"B" "price":1}', "undefined", '{"@type":"Thing"}')
    data = read(html)

    assert_equal %w[Organization Thing], data.items.map { |i| i.types[0] }
    assert_equal 2, data.errors.size
    assert(data.errors.all? { |e| e.source == :json_ld && !e.message.empty? })
    scripts = []
    i = html.index("<script")
    while i
      scripts << i
      i = html.index("<script", i + 1)
    end
    assert_equal [scripts[1], scripts[2]], data.errors.map(&:position)
    assert data.errors[0].to_s.start_with?("json_ld at ")

    # what was read before the mistake is kept
    data = read(page('{"@type":"Organization"}{"@type":"Product" "name":"x"}'))
    assert_equal ["Organization"], data.items.map { |it| it.types[0] }
    assert_equal 1, data.errors.size
  end

  def test_hostile_blocks_do_not_raise_or_hang
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    blocks = [
      "[" * 100_000,
      "#{'{"a":' * 70}1#{'}' * 70}",
      "{\"a\":\"#{'\\' * 99_999}\"}",
      "\"#{'x' * 1_000_000}",
      ("{" * 50_000) + ("}" * 50_000),
      "#{'[' * 7}{\"@type\":\"Deep\"}#{']' * 7}"
    ]
    data = read(page(*blocks))
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    assert_operator elapsed, :<, 10, elapsed.to_s
    assert_equal ["Deep"], data.items.map { |i| i.types[0] }
    assert_equal 5, data.errors.size

    # deep but legal: found within the limits, not walked past them
    deep = read(page("#{'{"a":' * 60}{\"@type\":\"Thing\"}#{'}' * 60}"))
    assert_empty deep.errors
    assert_equal 1, deep.find_all("Thing").size
  end

  # ----- values -----

  def test_strings_from_any_value
    item = read(page(<<~JSON)).items[0]
      {"@type":"Thing","s":"  a  ","n":1.50,"t":true,"f":false,"z":null,"e":"","w":"   ","arr":["", "first", "second"],
       "nums":[1, "2", null, {"@value":"3"}, {"x":1}, [4]],"v":{"@value":"value","@language":"ru"},"o":{"name":"x"}}
    JSON

    assert_equal "a", item.string("s")
    assert_equal "1.50", item.string("n")
    assert_equal "true", item.string("t")
    assert_equal "false", item.string("f")
    assert_nil item.string("z")
    assert_nil item.string("e")
    assert_nil item.string("w")
    assert_equal "first", item.string("arr")
    assert_equal %w[first second], item.strings("arr")
    assert_equal %w[1 2 3 4], item.strings("nums")
    assert_equal ["a"], item.strings("s")
    assert_empty item.strings("missing")
    assert_equal "value", item.string("v")
    assert_nil item.string("o")
    assert_nil item.string("missing")
    assert item.has?("z")
    refute item.has?("missing")
    assert_empty item.items("s")
    assert_equal 1, item.items("o").size
    assert_equal 2, item.items("nums").size
    assert_nil item.item("missing")
  end

  def test_numbers
    item = read(page(<<~JSON)).items[0]
      {"@type":"Offer","a":2599000,"b":"86.99","c":"1 990","d":"1 990,50","e":"1,990.50","f":"1.990,50","g":"1,990","h":"12,5",
       "i":"1,000,000","j":"1.000.000","k":"-5","l":"$86.99","m":"","n":"abc","o":["", "7"],"p":{"@value":"8.5"},"q":true,"r":"1'990","s":"+3","t":1e3,"u":"0.0"}
    JSON

    {
      "a" => "2599000", "b" => "86.99", "c" => "1990", "d" => "1990.50", "e" => "1990.50", "f" => "1990.50", "g" => "1990",
      "h" => "12.5", "i" => "1000000", "j" => "1000000", "k" => "-5", "o" => "7", "p" => "8.5", "r" => "1990", "s" => "3",
      "t" => "1000", "u" => "0.0"
    }.each do |name, text|
      assert_equal BigDecimal(text), item.decimal(name), name
      assert_equal text, item.decimal_text(name), name # as .NET writes the decimal
    end
    %w[l m n q missing].each { |name| assert_nil item.decimal(name), name }
  end

  def test_numbers_as_net_decimal
    item = read(page('{"@type":"Offer","big":79228162514264337593543950336,"max":79228162514264337593543950335,"long":1.2345678901234567890123456789012,' \
                     '"tiny":1e-40,"tie":"12345678901234567890123456788.5","tie_number":12345678901234567890123456788.5,"exp":1.50e1}')).items[0]
    assert_nil item.decimal("big") # does not fit
    assert_equal "79228162514264337593543950335", item.decimal_text("max")
    assert_equal "1.2345678901234567890123456789", item.decimal_text("long")
    assert_equal "0.0000000000000000000000000000", item.decimal_text("tiny")
    # a tie past the 29th digit: decimal.TryParse rounds to even, System.Text.Json's reader of numbers up
    assert_equal "12345678901234567890123456788", item.decimal_text("tie")
    assert_equal "12345678901234567890123456789", item.decimal_text("tie_number")
    assert_equal "15.0", item.decimal_text("exp")
    assert_equal "1.50e1", item["exp"].to_s # the number as written
  end

  def test_value_keeps_order_numbers_and_repeated_properties
    item = read(page('{"@type":"Thing","b":1.50,"a":[1e3,{"x":null}],"b":"second"}')).items[0]
    assert_equal ["@type", "b", "a", "b"], item.value.keys
    assert_equal "second", item.string("b") # the last one
    assert_equal '{"@type":"Thing","b":1.50,"a":[1e3,{"x":null}],"b":"second"}', item.value.to_json
    assert_equal({ "@type" => "Thing", "b" => "second", "a" => [1000.0, { "x" => nil }] }, item.value.to_h)
  end

  # ----- the document -----

  def test_empty
    assert_same FastHtmlParser::StructuredData::EMPTY, FastHtmlParser::Html.json_ld(nil)
    assert_same FastHtmlParser::StructuredData::EMPTY, FastHtmlParser::Html.json_ld("")
    data = FastHtmlParser::StructuredData::EMPTY
    assert_empty data.items
    assert_empty data.errors
    assert_nil data.find("Product")
    assert_nil data.find_by_id("x")
    assert_empty read("").items
    assert_empty read("<p>no data</p>").items
  end

  def test_html_json_ld_is_json_ld_of_the_parsed_page
    url = "https://example.com/p/1"
    html = page('{"@type":"Product","name":"X","image":"/1.jpg","offers":{"@type":"Offer","price":"10"}}')
    data = FastHtmlParser::Html.json_ld(html, url)
    assert_equal read(html, url).items[0].value, data.items[0].value
    assert_equal "https://example.com/1.jpg", data.find("Product").url("image")
    assert_equal BigDecimal("10"), data.find("Offer").decimal("price")
  end

  def test_non_ascii_and_surrogates
    item = read(page("{\"@type\":\"Thing\",\"name\":\"Ёлка 🎄 \\ud83c\\udf84\",\"lone\":\"\\ud800x\"}")).items[0]
    assert_equal "Ёлка 🎄 🎄", item.string("name")
    assert_equal "\uFFFDx", item.string("lone") # .NET throws here; a lone surrogate is U+FFFD
    assert_equal Encoding::UTF_8, item.string("name").encoding
  end

  def test_invalid_utf8_is_read_as_replacement_chars
    item = FastHtmlParser.parse("<script type=\"application/ld+json\">{\"@type\":\"Thing\",\"name\":\"a\xFFb\"}</script>".b).json_ld.items[0]
    assert_equal "a\uFFFDb", item.string("name")
  end
end
