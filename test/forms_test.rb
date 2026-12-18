# frozen_string_literal: true

require_relative "test_helper"
require "uri"

# HtmlNode#attributes and forms, as the .NET tests (CoreApiTests, FormTests). The cross-checks of the .NET tests with
# AngleSharp's form submission are covered by the feature conformance data (conformance_features_test.rb), which
# holds every snippet of those tests.
class FormsTest < Minitest::Test
  include FastHtmlParser

  def parse(html, url = "")
    FastHtmlParser.parse(html, url)
  end

  def show(fields)
    fields.map { |name, value| "#{name}=#{value}" }.join(" ")
  end

  # ----- attributes -----

  def test_attributes_names_lower_case_values_decoded_first_of_duplicates
    doc = parse(%(<A HREF="/x?a=1&amp;b=2" Data-Id=5 title='It&#39;s' disabled ID=1 id=2 empty="">x</A>))

    attributes = doc.find(Query.by(:a)).attributes

    assert_equal %w[href data-id title disabled id empty], attributes.map(&:name)
    assert_equal ["/x?a=1&b=2", "5", "It's", "", "1", ""], attributes.map(&:value)

    assert_equal "/x?a=1&amp;b=2", attributes[0].body
    refute attributes[3].has_value?
    assert attributes[5].has_value?
    assert_equal "", attributes[3].body

    name, value = attributes[1]
    assert_equal "data-id=5", "#{name}=#{value}"
    assert_equal({ "href" => "/x?a=1&b=2", "data-id" => "5", "title" => "It's", "disabled" => "", "id" => "1",
                   "empty" => "" }, attributes.to_h)
    assert_equal %(href="/x?a=1&b=2"), attributes[0].to_s
    assert_equal "disabled", attributes[3].to_s
    assert_equal Encoding::UTF_8, attributes[0].value.encoding
  end

  def test_attributes_empty_for_non_elements
    doc = parse("<!DOCTYPE html><!-- <b id=1> --><p>x</p>")

    assert_empty doc.find(Query.by(Tag::DOCTYPE)).attributes
    assert_empty doc.find(Query.by(Tag::COMMENT)).attributes
    assert_empty doc.find(Query.by(:p)).attributes
  end

  def test_attributes_non_ascii_names
    a = parse(%(<p DATA-ÄÖ="1" data-äö="2" ÑAME=x>)).find(Query.by(:p)).attributes
    assert_equal [%w[data-äö 1], %w[ñame x]], a.map(&:to_a)
  end

  # ----- forms -----

  def test_form_action_method_enctype
    doc = parse(<<~HTML, "https://example.com/account/page")
      <form id="f" action="/login?next=%2F&amp;x=1" method="POST"><input name="a" value="1"></form>
      <form><input name="b"></form>
    HTML

    forms = doc.forms
    assert_equal 2, forms.size

    assert_equal "https://example.com/login?next=%2F&x=1", forms[0].action
    assert_equal "post", forms[0].method
    assert_equal "application/x-www-form-urlencoded", forms[0].enctype
    assert_equal "POST https://example.com/login?next=%2F&x=1", forms[0].to_s

    assert_equal "https://example.com/account/page", forms[1].action
    assert_equal "get", forms[1].method

    # a control gives its form
    assert_equal forms[0].node, doc.find(Query.by(:input)).form.node
    assert_equal forms[0], doc.find(Query.by(:input)).form
    assert_nil doc.find(Query.by(:body))&.form
    assert_nil doc.find(Query.by(:p))&.form

    # method with an argument is still Object#method
    assert_kind_of Method, forms[0].method(:action)
  end

  def test_method_and_enctype_values
    f = ->(attrs) { parse("<form #{attrs}></form>").forms.first }
    assert_equal "dialog", f.call(%(method=" Dialog ")).method
    assert_equal "get", f.call(%(method="put")).method
    assert_equal "multipart/form-data", f.call(%(enctype="MULTIPART/form-data")).enctype
    assert_equal "text/plain", f.call(%(enctype="text/plain")).enctype
    assert_equal "application/x-www-form-urlencoded", f.call(%(enctype="json")).enctype
  end

  def test_fields_asp_net_postback
    doc = parse(<<~HTML, "https://example.com/app/Default.aspx")
      <form method="post" action="./Default.aspx" id="form1">
        <input type="hidden" name="__VIEWSTATE" id="__VIEWSTATE" value="/wEPDwUK&#43;LTk=" />
        <input type="hidden" name="__EVENTVALIDATION" value="abc" />
        <input type="text" name="txtSearch" value="phone" />
        <input type="submit" name="btnSearch" value="Search" />
        <input type="submit" name="btnClear" value="Clear" />
      </form>
    HTML

    form = doc.find(Query.by(:form)).form
    assert_equal "https://example.com/app/Default.aspx", form.action

    assert_equal "__VIEWSTATE=/wEPDwUK+LTk= __EVENTVALIDATION=abc txtSearch=phone", show(form.fields)

    button = doc.find(Query.by(:input).attr("name", "btnSearch"))
    assert_equal "__VIEWSTATE=/wEPDwUK+LTk= __EVENTVALIDATION=abc txtSearch=phone btnSearch=Search",
                 show(form.fields(button))

    # ready for URI.encode_www_form / Net::HTTP::Post#set_form_data
    assert_equal "__VIEWSTATE=%2FwEPDwUK%2BLTk%3D&__EVENTVALIDATION=abc&txtSearch=phone&btnSearch=Search",
                 URI.encode_www_form(form.fields(button))
  end

  def test_fields_rules
    doc = parse(<<~HTML)
      <form id="f">
        <input name="noValue"><input value="no name"><input name="off" disabled value="x">
        <input type="checkbox" name="c1" checked><input type="checkbox" name="c2" value="yes" checked>
        <input type="checkbox" name="c3" value="no">
        <input type="radio" name="r" value="1" checked><input type="radio" name="r" value="2" checked>
        <select name="s1"><option disabled>a<option value="b">B</select>
        <select name="s2"><option>a<option selected>  b  c  <option selected>d</select>
        <select name="s3" multiple><option selected>a<option>b<option selected value="c">C</select>
        <select name="s4" size="3"><option>a</select>
        <select name="s5"><optgroup disabled><option selected>a</optgroup></select>
        <textarea name="t">
      line1
      line2 &amp; more</textarea>
        <fieldset disabled><legend><input name="inLegend" value="1"></legend><input name="inFieldset" value="2"></fieldset>
        <input type="file" name="file"><input type="reset" name="reset"><button name="b">B</button>
      </form>
      <input name="outside" value="o" form="f"><input name="other" value="x" form="missing">
    HTML

    assert_equal "noValue= c1=on c2=yes r=2 s1=b s2=d s3=a s3=c t=line1\r\nline2 & more inLegend=1 outside=o",
                 show(doc.find(Query.by(:form)).form.fields)
  end

  def fields(html)
    parse(html).find(Query.by(:form)).form.fields
  end

  # Where AngleSharp 1.x differs from the HTML standard and browsers (the .NET test checks these against the standard).
  def test_fields_as_the_standard_says
    # value sanitization: text fields drop line breaks; email and url also trim whitespace
    assert_equal "e=a@b.c u=http://x/ t=ab", show(fields(
      %(<form><input type="email" name="e" value="  a@b.c  "><input type="url" name="u" value=" http://x/ "><input name="t" value="a&#10;b"></form>)
    ))

    # line breaks are sent as CR LF in every value, not only in a textarea
    assert_equal "h=l1\r\nl2", show(fields(%(<form><input type="hidden" name="h" value="l1&#10;l2"></form>)))

    # a control outside the form with form="id" belongs to it
    assert_equal "in=1 out=2 ta=x", show(fields(
      %(<form id="f"><input name="in" value="1"></form><input name="out" value="2" form="f"><textarea name="ta" form="f">x</textarea>)
    ))

    # an empty name is left out; so is an <input type=button>, which is never a submitter
    assert_equal "n=5", show(fields(
      %(<form><input name="" value="nameless"><input type="button" name="x" value="X"><input name="n" value="5"></form>)
    ))
  end

  # The pairs AngleSharp sends for the snippets of the .NET test (Fields_SameAsAngleSharp), with no submitter.
  SNIPPETS = {
    %(<form method="post"><input name="a" value="1"><input type="hidden" name="h" value="x&amp;y"><input name="sp" value="a b+c"></form>) =>
      "a=1 h=x&y sp=a b+c",
    %(<form method="post"><input type="checkbox" name="c" checked><input type="checkbox" name="c" value="2" checked><input type="checkbox" name="d"></form>) =>
      "c=on c=2",
    %(<form method="post"><input type="radio" name="r" value="1" checked><input type="radio" name="r" value="2"><input type="radio" name="q" value="x" checked><input type="radio" name="q" value="y" checked></form>) =>
      "r=1 q=y",
    %(<form method="post"><select name="s"><option>one<option>two</select><select name="t"><option value="1">x<option value="2" selected>y</select></form>) =>
      "s=one t=2",
    %(<form method="post"><select name="m" multiple><option selected>a<option>b<option selected>c</select><select name="e"></select></form>) =>
      "m=a m=c",
    %(<form method="post"><select name="d"><option disabled>a<option>b</select><select name="g"><optgroup label="x" disabled><option>a</optgroup><option>b</select></form>) =>
      "d=b g=b",
    %(<form method="post"><select name="z" size="4"><option>a<option>b</select><select name="w"><option selected disabled>a<option>b</select></form>) =>
      "",
    %(<form method="post"><textarea name="t">  first&lt;b&gt;</textarea><textarea name="u">\nx\r\ny</textarea></form>) =>
      "t=  first<b> u=x\r\ny",
    %(<form method="post"><fieldset disabled><input name="a" value="1"><legend><input name="b" value="2"></legend></fieldset><fieldset><input name="c" disabled value="3"><input name="d" value="4"></fieldset></form>) =>
      "b=2 d=4",
    %(<form method="post"><fieldset disabled><legend>t</legend><legend><input name="second" value="1"></legend></fieldset></form>) =>
      "",
    %(<form method="post"><input name="a" value="1" form="nowhere"><input name="b" value="2"></form>) =>
      "b=2",
    %(<form method="post"><input type="submit" name="s" value="Go"><input type="image" name="i"><input type="file" name="f"><button name="b" value="v">B</button><input type="reset" name="r" value="R"></form>) =>
      "",
    %(<form method="post"><input type="weird" name="w" value="v"><input name="ünï" value="значение"><input type="number" name="n" value="5"></form>) =>
      "w=v ünï=значение n=5"
  }.freeze

  def test_fields_snippets
    SNIPPETS.each do |html, want|
      doc = parse("<!DOCTYPE html><html><body>#{html}</body></html>", "https://example.com/")
      assert_equal want, show(doc.find(Query.by(:form)).form.fields), html
    end
  end

  def test_fields_with_submitter
    doc = parse(%(<form method="post"><input type="submit" name="s" value="Go"><input type="image" name="i"><input type="image"><input type="file" name="f"><button name="b" value="v">B</button><button type="reset" name="r">R</button><input type="reset" name="r" value="R"></form>))
    form = doc.forms.first
    got = form.controls.map { |c| show(form.fields(c)) }
    assert_equal ["s=Go", "i.x=0 i.y=0", "x=0 y=0", "", "b=v", "", ""], got
  end

  def test_fields_login_page
    html = File.binread(File.expand_path("../testdata/quotes/login.html", __dir__))
    doc = parse(html, "https://quotes.toscrape.com/login")

    form = doc.find(Query.by(:form)).form
    fields = form.fields
    assert(fields.any? { |name, value| name == "csrf_token" && value.size > 10 })
    assert_equal %w[csrf_token username password], fields.map(&:first)
    assert_equal "https://quotes.toscrape.com/login", form.action
    assert_equal "post", form.method
    assert_equal 4, form.controls.size
  end

  def test_forms_inside_a_tag
    doc = parse("<div><form id=a></form></div><form id=b></form>")
    assert_equal ["a"], doc.find(Query.by(:div)).forms.map { |f| f.node.attr("id") }
    assert_equal %w[a b], doc.forms.map { |f| f.node.attr("id") }
  end
end
