require "./spec_helper"

describe E::Functions do
  it "evaluates the numeric built-ins" do
    evaluate("min(3, 1, 2)").should eq(1)
    evaluate("min(3, 1.5)").should eq(1.5)
    evaluate("max(gold, price, cost)").should eq(150)
    evaluate("min(scores)").should eq(3)
    evaluate("max(weights)").should eq(1.5)
    evaluate("clamp(gold, 0, 100)").should eq(100)
    evaluate("clamp(rate, 0.5, 1)").should eq(0.5)
    evaluate("lerp(0, 10, 0.25)").should eq(2.5)
    evaluate("lerp(vec2(0, 0), pos, 0.5)").should eq(Garnet::Math::Vec2.new(1.5, 2))
    evaluate("lerp(vec3(0, 0, 0), player.position, 0.5)").should eq(Garnet::Math::Vec3.new(0, 0.5, 0))
    evaluate("lerp(#000000, #ffffff, 0.5).r").should eq(0.5)
    evaluate("round(2.5)").should eq(3)
    evaluate("round(-2.5)").should eq(-3)
    evaluate("round(3.14159, 2)").should eq(3.14)
    evaluate("floor(-1.5)").should eq(-2)
    evaluate("ceil(1.2)").should eq(2)
    evaluate("int(-1.7)").should eq(-1)
    evaluate("float(gold)").should eq(120.0)
    evaluate("abs(-4)").should eq(4)
    evaluate("abs(-4.5)").should eq(4.5)
    evaluate("sign(-4)").should eq(-1)
    evaluate("sign(0.0)").should eq(0.0)
    evaluate("pow(2, 8)").should eq(256.0)
    evaluate("sqrt(16)").should eq(4.0)
    evaluate("exp(0)").should eq(1.0)
    evaluate("log(1)").should eq(0.0)
    evaluate("sin(0) + cos(0) + tan(0)").should eq(1.0)
    evaluate("atan2(0, 1)").should eq(0.0)
  end

  it "evaluates the text and list built-ins" do
    evaluate("len(name)").should eq(4)
    evaluate("len(tags)").should eq(2)
    evaluate("lower(name) + upper(name)").should eq("ariaARIA")
    evaluate("trim(\"  x \")").should eq("x")
    evaluate("contains(name, \"ri\")").should be_true
    evaluate("contains(tags, \"boss\")").should be_true
    evaluate("contains(scores, 9.0)").should be_true
    evaluate("contains(weights, 1)").should be_false
    evaluate("starts_with(name, \"Ar\") and ends_with(name, \"ia\")").should be_true
    evaluate("sum(scores)").should eq(16)
    evaluate("sum(weights)").should eq(2.0)
    evaluate("str(gold) + str(rate)").should eq("1200.25")
    evaluate("format(\"{} has {} gold\", name, gold)").should eq("Aria has 120 gold")
    evaluate("format(\"{1}/{0} {{x}}\", 1, 2)").should eq("2/1 {x}")
    evaluate("format(\"{} {} {} {} {}\", null, pos, tint, tags, kind)")
      .should eq("null vec2(3.0, 4.0) #ffbc89 [boss, undead] ice")
  end

  it "evaluates the geometry built-ins" do
    evaluate("length(pos)").should eq(5.0)
    evaluate("distance(pos, vec2(0, 0))").should eq(5.0)
    evaluate("dot(pos, vec2(1, 0))").should eq(3.0)
    evaluate("normalize(pos)").should eq(Garnet::Math::Vec2.new(0.6, 0.8))
    evaluate("normalize(vec3(0, 0, 0))").should eq(Garnet::Math::Vec3.new(0, 0, 0))
    evaluate("length(vec3(2, 3, 6))").should eq(7.0)
    evaluate("rgb(1, 1, 1)").should eq(Garnet::Color.new(1, 1, 1, 1))
    evaluate("rgba(0, 0, 0, 0.5).a").should eq(0.5)
  end

  it "raises evaluation errors from built-ins" do
    error_of("min([])").code.should eq("empty_list")
    runtime_error("format(\"{\", gold)").code.should eq("invalid_value")
    runtime_error("format(\"{3}\", gold)").code.should eq("index_out_of_range")
    runtime_error("abs(gold - 9223372036854775807 - 121)").code.should eq("overflow")
  end

  it "registers host functions with typed signatures" do
    schema = test_schema
    schema.functions.register("damage", [E::Type::INT, E::Type::FLOAT], E::Type::FLOAT) do |args|
      args[0].as(Int64) * args[1].as(Float64)
    end
    schema.functions.register("quest.stage", [E::Type::STRING], E::Type::INT.or_null) do |args|
      args[0] == "intro" ? 2_i64 : nil
    end
    schema.functions.register("weakness", [schema.enums["damage"]], E::Type::BOOL) do |args|
      args[0].as(E::EnumValue).option == "fire"
    end
    evaluate("damage(price, 2)", schema: schema).should eq(300.0)
    evaluate("quest.stage(\"intro\") ?? 0", schema: schema).should eq(2)
    evaluate("quest.stage(\"outro\") ?? 0", schema: schema).should eq(0)
    evaluate("weakness(\"fire\")", schema: schema).should be_true
    error_of("weakness(\"lava\")", schema).code.should eq("unknown_option")
    error_of("weakness(name)", schema).code.should eq("type_mismatch")
    error_of("quest.stage(\"intro\") + 1", schema).code.should eq("optional_not_handled")
    error = error_of("damage(name, 1)", schema)
    {error.code, error.expected}.should eq({"invalid_arguments", "damage(Int, Float) -> Float"})
  end

  it "keeps registries independent" do
    first = E::Functions.standard
    second = E::Functions.standard
    first.register("only_here", Array(E::Type).new, E::Type::INT) { 1_i64 }
    first.has?("only_here").should be_true
    second.has?("only_here").should be_false
    copy = first.dup
    copy.remove("only_here")
    first.has?("only_here").should be_true
    E::Functions.new.names.should be_empty
    first.names.should contain("clamp")
  end

  it "accepts typed host arguments through assignability" do
    E::Function.assignable?(E::Type::INT, E::Type::FLOAT).should be_true
    E::Function.assignable?(E::Type::FLOAT, E::Type::INT).should be_false
    E::Function.assignable?(E::Type::NULL, E::Type::INT.or_null).should be_true
    E::Function.assignable?(E::Type::INT.or_null, E::Type::INT).should be_false
    E::Function.assignable?(E::Type.list(E::Type::INT), E::Type.list(E::Type::FLOAT)).should be_true
  end
end
