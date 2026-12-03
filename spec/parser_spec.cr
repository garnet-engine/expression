require "./spec_helper"

private def canonical(source : String) : String
  E.format(source)
end

# A random tree the parser can produce, for round-trip testing.
private class TreeGenerator
  SPAN   = E::Span.new(0, 0, 1, 1)
  BINARY = %w[?? or and == != < <= > >= + - * / // % ^]
  NAMES  = ["gold", "items", "and_more", "iron-axe", "true", "x1"]

  def initialize(seed : Int32)
    @random = Random.new(seed)
  end

  def tree(depth : Int32) : E::AST::Node
    return leaf if depth <= 0 || @random.rand(4) == 0
    case @random.rand(9)
    when 0 then E::AST::Unary.new(@random.rand(2) == 0 ? "-" : "not", tree(depth - 1), SPAN)
    when 1 then E::AST::Ternary.new(tree(depth - 1), tree(depth - 1), tree(depth - 1), SPAN)
    when 2 then E::AST::Member.new(tree(depth - 1), NAMES.sample(@random), SPAN)
    when 3 then E::AST::Index.new(tree(depth - 1), tree(depth - 1), SPAN)
    when 4 then E::AST::Call.new(E::Path.new(["f"]), Array.new(@random.rand(3)) { tree(depth - 1).as(E::AST::Node) }, SPAN)
    when 5 then E::AST::ListLiteral.new(Array.new(@random.rand(3)) { tree(depth - 1).as(E::AST::Node) }, SPAN)
    else
      binary(depth)
    end
  end

  private def binary(depth : Int32) : E::AST::Node
    E::AST::Binary.new(BINARY.sample(@random), tree(depth - 1), tree(depth - 1), SPAN)
  end

  private def leaf : E::AST::Node
    case @random.rand(9)
    when 0 then E::AST::IntLiteral.new(@random.rand(1000).to_i64, SPAN)
    when 1 then E::AST::FloatLiteral.new(@random.rand(100.0).round(3) + 0.5, SPAN)
    when 2 then E::AST::StringLiteral.new(["", "a\"b", "tab\there", "line\nbreak", "\\", "é✓", "\#{x}{"].sample(@random), SPAN)
    when 3 then E::AST::BoolLiteral.new(@random.rand(2) == 0, SPAN)
    when 4 then E::AST::NullLiteral.new(SPAN)
    when 5 then E::AST::ColorLiteral.new(["ff8800", "00000080"].sample(@random), SPAN)
    when 6 then E::AST::EnumLiteral.new("damage", ["fire", "not"].sample(@random), SPAN)
    else        E::AST::Ident.new(NAMES.sample(@random), SPAN)
    end
  end
end

describe E::Parser do
  describe "literals" do
    it "parses numbers, strings, booleans, null and colors" do
      E.parse("42").should eq(E::AST::IntLiteral.new(42, E::Span.new(0, 2, 1, 1)))
      E.parse("1_000").as(E::AST::IntLiteral).value.should eq(1000)
      E.parse("2.5").as(E::AST::FloatLiteral).value.should eq(2.5)
      E.parse("1e3").as(E::AST::FloatLiteral).value.should eq(1000.0)
      E.parse("1.5E-2").as(E::AST::FloatLiteral).value.should eq(0.015)
      E.parse(%("a\\n\\t\\"b\\u{1F600}")).as(E::AST::StringLiteral).value.should eq("a\n\t\"b😀")
      E.parse("'single \"quoted\"'").as(E::AST::StringLiteral).value.should eq("single \"quoted\"")
      E.parse("true").as(E::AST::BoolLiteral).value?.should be_true
      E.parse("null").should be_a(E::AST::NullLiteral)
      E.parse("#F80").as(E::AST::ColorLiteral).hex.should eq("ff8800")
      E.parse("#ff880080").as(E::AST::ColorLiteral).hex.should eq("ff880080")
    end

    it "parses enum literals, lists and quoted names" do
      enum_literal = E.parse("damage::fire").as(E::AST::EnumLiteral)
      {enum_literal.enum_name, enum_literal.option}.should eq({"damage", "fire"})
      E.parse("[1, 2, 3,]").as(E::AST::ListLiteral).items.size.should eq(3)
      E.parse("[]").as(E::AST::ListLiteral).items.should be_empty
      E.parse("items.`iron-axe`.price").references.map(&.segments).should eq([["items", "iron-axe", "price"]])
      E.parse("`and`").as(E::AST::Ident).name.should eq("and")
    end
  end

  describe "precedence" do
    it "orders operators from ternary down to postfix" do
      canonical("a ? b : c ? d : e").should eq("a ? b : c ? d : e")
      E.parse("a ? b : c ? d : e").as(E::AST::Ternary).else_branch.should be_a(E::AST::Ternary)
      E.parse("a ?? b ?? c").as(E::AST::Binary).right.should be_a(E::AST::Binary)
      E.parse("a or b and c").as(E::AST::Binary).op.should eq("or")
      E.parse("not a == b").as(E::AST::Unary).operand.as(E::AST::Binary).op.should eq("==")
      E.parse("a + b * c").as(E::AST::Binary).op.should eq("+")
      E.parse("a - b - c").as(E::AST::Binary).left.as(E::AST::Binary).op.should eq("-")
      E.parse("-2 ^ 2").as(E::AST::Unary).operand.as(E::AST::Binary).op.should eq("^")
      E.parse("2 ^ 3 ^ 2").as(E::AST::Binary).right.as(E::AST::Binary).op.should eq("^")
      E.parse("2 ^ -1").as(E::AST::Binary).right.should be_a(E::AST::Unary)
      E.parse("a.b[0].c").should be_a(E::AST::Member)
      E.parse("a.b.c(1)").should be_a(E::AST::Call)
    end

    it "accepts &&, || and ! as spellings of and, or and not" do
      canonical("a&&b||!c").should eq("a and b or not c")
    end

    it "folds a dotted callee into one function name" do
      call = E.parse("quest.stage(\"intro\")").as(E::AST::Call)
      call.callee.key.should eq("quest.stage")
      call.args.size.should eq(1)
    end
  end

  describe "spans" do
    it "records offsets, lines and columns" do
      node = E.parse("gold >=\n  price").as(E::AST::Binary)
      node.span.should eq(E::Span.new(0, 15, 1, 1))
      node.right.span.should eq(E::Span.new(10, 5, 2, 3))
    end
  end

  describe "errors" do
    it "reports stable codes with spans" do
      error = syntax_error("gold >= ")
      error.code.should eq("unexpected_end")
      syntax_error("").code.should eq("unexpected_end")
      error = syntax_error("gold $ 1")
      {error.code, error.span.try(&.column), error.actual}.should eq({"unexpected_character", 6, "$"})
      syntax_error("\"open").code.should eq("unterminated_string")
      syntax_error("`open").code.should eq("unterminated_string")
      syntax_error("\"\\q\"").code.should eq("invalid_escape")
      syntax_error("\"\\u{D800}\"").code.should eq("invalid_escape")
      syntax_error("99999999999999999999").code.should eq("invalid_number")
      syntax_error("1e").code.should eq("invalid_number")
      syntax_error("12abc").code.should eq("invalid_number")
      syntax_error("#12345").code.should eq("invalid_number")
      syntax_error("a b").code.should eq("unexpected_token")
      syntax_error("(1 + 2").code.should eq("unexpected_end")
      syntax_error("a ? b").code.should eq("unexpected_end")
      syntax_error("f(1 2)").code.should eq("unexpected_token")
      syntax_error("and").code.should eq("unexpected_token")
      syntax_error("a.true").code.should eq("unexpected_token")
    end

    it "refuses chained comparisons" do
      error = syntax_error("1 < x < 3")
      error.code.should eq("unexpected_token")
      error.message.to_s.should contain("chained")
    end

    it "refuses calling something other than a name" do
      syntax_error("\"f\"(1)").message.to_s.should contain("Only named functions")
    end

    it "limits nesting depth" do
      syntax_error("(" * 500 + "1" + ")" * 500).code.should eq("too_complex")
      E.parse("(" * 50 + "1" + ")" * 50).should be_a(E::AST::IntLiteral)
    end

    it "renders an excerpt pointing at the error" do
      source = "gold >= 5 and\n  gld + $"
      error = syntax_error(source)
      error.excerpt(source).should eq("2:9: Unexpected character '$'\n    gld + $\n          ^")
    end

    it "writes errors as JSON" do
      JSON.parse(syntax_error("a b").to_json).should eq(JSON.parse(<<-JSON))
        {"code": "unexpected_token", "message": "Expected the end of the expression, found `b`",
         "span": {"offset": 2, "size": 1, "line": 1, "column": 3}, "actual": "b"}
        JSON
    end
  end
end

describe E::Printer do
  it "prints canonical source" do
    canonical("  gold>=50&&!(met_aria)").should eq("gold >= 50 and not met_aria")
    canonical("(a + b) * c").should eq("(a + b) * c")
    canonical("a + (b * c)").should eq("a + b * c")
    canonical("a - (b - c)").should eq("a - (b - c)")
    canonical("(a - b) - c").should eq("a - b - c")
    canonical("(2 ^ 3) ^ 2").should eq("(2 ^ 3) ^ 2")
    canonical("(-2) ^ 2").should eq("(-2) ^ 2")
    canonical("-(-x)").should eq("-(-x)")
    canonical("(a ? b : c) ? d : e").should eq("(a ? b : c) ? d : e")
    canonical("(a ?? b) ?? c").should eq("(a ?? b) ?? c")
    canonical("not (a and b)").should eq("not (a and b)")
    canonical("(not a) and b").should eq("not a and b")
    canonical("(a == b) == c").should eq("(a == b) == c")
    canonical("'it\\'s'").should eq(%("it's"))
    canonical("#FFF").should eq("#ffffff")
    canonical("f( 1,2 , [ 3 ] )").should eq("f(1, 2, [3])")
    canonical("1.0").should eq("1.0")
    canonical("1e20").should eq("1.0e+20")
    canonical("items.`iron-axe`.price").should eq("items.`iron-axe`.price")
    canonical("damage::`not`").should eq("damage::`not`")
  end

  it "round-trips random trees through source" do
    generator = TreeGenerator.new(20261204)
    500.times do
      tree = generator.tree(5)
      source = tree.to_source
      reparsed = E.parse(source)
      reparsed.should eq(tree), "#{source} reparsed as #{reparsed.to_source}"
      reparsed.to_source.should eq(source)
    end
  end
end

describe E::Type do
  it "parses and prints type names" do
    enums = {"damage" => E::Type.enum("damage", %w[fire ice])}
    %w[Bool Int Float String Vec2 Vec3 Color Int? List(Int) List(Float?)? Enum(damage)? Null].each do |name|
      E::Type.parse(name, enums).to_s.should eq(name)
    end
    E::Type.parse(" List( Int ) ? ").should eq(E::Type.list(E::Type::INT).or_null)
    expect_raises(E::Error, /Unknown type/) { E::Type.parse("Integer") }
    expect_raises(E::Error) { E::Type.parse("List(Int") }
    expect_raises(E::Error) { E::Type.parse("Int Int") }
    expect_raises(E::Error, /Unknown enum/) { E::Type.parse("Enum(color)") }
  end
end

describe E::Path do
  it "parses and quotes dotted paths" do
    path = E::Path.parse("items.`iron-axe`.price")
    path.segments.should eq(["items", "iron-axe", "price"])
    path.key.should eq("items.`iron-axe`.price")
    E::Path.new(["a", "not"]).key.should eq("a.`not`")
    expect_raises(E::Error) { E::Path.parse("a..b") }
    expect_raises(E::Error) { E::Path.parse("a.b-c") }
    expect_raises(E::Error) { E::Path.parse("a.`b") }
    expect_raises(ArgumentError) { E::Path.new([] of String) }
    expect_raises(ArgumentError) { E::Path.new(["a`b"]) }
  end
end
