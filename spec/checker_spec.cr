require "./spec_helper"

private def type_of(source : String, schema : E::Schema = test_schema) : String
  E.compile(source, schema).type.to_s
end

describe E::Checker do
  describe "types" do
    it "infers literal and operator types" do
      type_of("1").should eq("Int")
      type_of("1.5").should eq("Float")
      type_of("1 + 2").should eq("Int")
      type_of("1 + 2.0").should eq("Float")
      type_of("7 / 2").should eq("Float")
      type_of("7 // 2").should eq("Int")
      type_of("7.0 // 2").should eq("Float")
      type_of("2 ^ 3").should eq("Float")
      type_of("name + \"!\"").should eq("String")
      type_of("pos * 2").should eq("Vec2")
      type_of("2 * pos").should eq("Vec2")
      type_of("target ?? player.position").should eq("Vec3")
      type_of("pos.x").should eq("Float")
      type_of("tint.a").should eq("Float")
      type_of("#ff0000").should eq("Color")
      type_of("[1, 2.5]").should eq("List(Float)")
      type_of("[]").should eq("List(?)")
      type_of("[null, 1]").should eq("List(Int?)")
      type_of("scores[0]").should eq("Int")
      type_of("damage::fire").should eq("Enum(damage)")
      type_of("met_aria ? 1 : 2.5").should eq("Float")
      type_of("met_aria ? 1 : null").should eq("Int?")
      type_of("hp ?? 2.5").should eq("Float")
      type_of("speed ?? 1").should eq("Float")
      type_of("hp ?? speed").should eq("Float?")
      type_of("if(met_aria, \"a\", \"b\")").should eq("String")
    end

    it "resolves dotted paths to the longest declared prefix" do
      program = E.compile("player.position.y + player.stats.level", test_schema)
      program.dependencies.map(&.key).should eq(["player.position", "player.stats.level"])
      E.compile("items.sword.price + items.`iron-axe`.price", test_schema).dependencies.map(&.key)
        .should eq(["items.sword.price", "items.`iron-axe`.price"])
    end

    it "converts to an expected result type" do
      E.compile("1", test_schema, E::Type::FLOAT).type.should eq(E::Type::FLOAT)
      error = error_of("gold", expected: E::Type::BOOL)
      {error.code, error.expected, error.actual}.should eq({"type_mismatch", "Bool", "Int"})
      error_of("hp", expected: E::Type::INT).code.should eq("optional_not_handled")
    end

    it "converts string literals to enum options" do
      E.compile("kind == \"ice\"", test_schema).type.should eq(E::Type::BOOL)
      E.compile("\"fire\" != kind", test_schema).type.should eq(E::Type::BOOL)
      error = error_of("kind == \"lava\"")
      {error.code, error.expected, error.actual}.should eq({"unknown_option", "fire, ice, poison", "lava"})
      error_of("kind == name").code.should eq("type_mismatch")
    end
  end

  describe "errors" do
    it "reports unknown names with suggestions" do
      error = error_of("gld > 1")
      {error.code, error.actual, error.span.try(&.column)}.should eq({"unknown_variable", "gld", 1})
      error.message.should eq("Unknown variable `gld`; did you mean `gold`?")
      error_of("items.sword.weight").code.should eq("unknown_variable")
      error_of("player.position.w").code.should eq("unknown_member")
      error_of("player.stats").code.should eq("unknown_variable")
      error = error_of("clmp(1, 2, 3)")
      {error.code, error.message}.should eq({"unknown_function", "Unknown function `clmp`; did you mean `clamp`?"})
      error_of("colour::red").code.should eq("unknown_enum")
      error = error_of("damage::lava")
      {error.code, error.expected}.should eq({"unknown_option", "fire, ice, poison"})
      error = error_of("pos.z")
      {error.code, error.expected, error.actual}.should eq({"unknown_member", "x, y", "z"})
      error_of("gold.x").expected.should eq("no members")
    end

    it "reports type mismatches with expected and actual" do
      error = error_of("gold + name")
      {error.code, error.actual}.should eq({"type_mismatch", "Int + String"})
      error.expected.should eq("two numbers, two strings or two vectors of the same size")
      error.span.should eq(E::Span.new(0, 11, 1, 1))
      error_of("pos + player.position").code.should eq("type_mismatch")
      error_of("-name").code.should eq("type_mismatch")
      error_of("not gold").code.should eq("type_mismatch")
      error_of("gold and met_aria").code.should eq("type_mismatch")
      error_of("met_aria ? 1 : \"x\"").code.should eq("type_mismatch")
      error_of("[1, \"x\"]").code.should eq("type_mismatch")
      error_of("gold == name").code.should eq("type_mismatch")
      error_of("name[0]").code.should eq("type_mismatch")
      error_of("scores[1.5]").code.should eq("type_mismatch")
      error_of("hp ?? name").code.should eq("type_mismatch")
      error_of("met_aria < true").code.should eq("not_comparable")
      error_of("pos // 2").code.should eq("type_mismatch")
    end

    it "requires optional values to be handled" do
      error = error_of("hp + 1")
      {error.code, error.expected, error.actual}.should eq({"optional_not_handled", "Int", "Int?"})
      error.message.to_s.should contain("`??` or `!= null`")
      error_of("hp > 1").code.should eq("optional_not_handled")
      error_of("target.x").code.should eq("optional_not_handled")
      error_of("maybe_list[0]").code.should eq("optional_not_handled")
      error_of("-speed").code.should eq("optional_not_handled")
      error_of("abs(hp)").code.should eq("optional_not_handled")
      error_of("1 + null").code.should eq("type_mismatch")
    end

    it "reports wrong function arguments" do
      error = error_of("clamp(1, \"a\", 3)")
      error.code.should eq("invalid_arguments")
      error.actual.should eq("clamp(Int, String, Int)")
      error.expected.should eq("clamp(Int, Int, Int) -> Int or clamp(Float, Float, Float) -> Float")
      error_of("if(met_aria, 1)").code.should eq("invalid_arguments")
      error_of("lower(1)").code.should eq("invalid_arguments")
    end

    it "collects several errors without cascading" do
      errors = errors_of("(gld + 1) * 2 + nme")
      errors.map(&.code).should eq(["unknown_variable", "unknown_variable"])
      errors_of("clamp(nope, 1, 2)").map(&.code).should eq(["unknown_variable"])
    end
  end

  describe "null narrowing" do
    it "narrows after != null in and, ternaries and or" do
      E.compile("hp != null and hp > 3", test_schema).type.should eq(E::Type::BOOL)
      E.compile("hp == null or hp > 3", test_schema).type.should eq(E::Type::BOOL)
      E.compile("not (hp == null) and hp > 3", test_schema).type.should eq(E::Type::BOOL)
      E.compile("hp != null and speed != null and hp + speed > 3", test_schema).type.should eq(E::Type::BOOL)
      E.compile("target != null ? target.x : 0", test_schema).type.should eq(E::Type::FLOAT)
      E.compile("target == null ? 0 : target.y", test_schema).type.should eq(E::Type::FLOAT)
    end

    it "doesn't narrow where null hasn't been ruled out" do
      error_of("hp != null or hp > 3").code.should eq("optional_not_handled")
      error_of("hp == null and hp > 3").code.should eq("optional_not_handled")
      error_of("target != null ? 0 : target.x").code.should eq("optional_not_handled")
      error_of("(hp != null) == true and hp > 1").code.should eq("optional_not_handled")
    end
  end

  describe "schemas" do
    it "can forbid calls by using an empty function registry" do
      schema = E::Schema.new(E::Functions.new)
      schema.variable "gold", "Int"
      E.compile("gold >= 50", schema).type.should eq(E::Type::BOOL)
      error_of("min(gold, 3)", schema).code.should eq("unknown_function")
    end
  end
end
