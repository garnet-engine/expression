require "./spec_helper"

describe E::Conditions do
  it "converts AI::Blackboard conditions to expressions" do
    E::Conditions.from_blackboard("health", "lt", JSON::Any.new(30_i64)).should eq("health != null and health < 30")
    E::Conditions.from_blackboard("alert", "eq", JSON::Any.new(true)).should eq("alert != null and alert == true")
    E::Conditions.from_blackboard("mood", "neq", JSON::Any.new("calm")).should eq(%(mood != null and mood != "calm"))
    E::Conditions.from_blackboard("temp", "gte", JSON::Any.new(-1.5)).should eq("temp != null and temp >= (-1.5)")
    E::Conditions.from_blackboard("target", "exists", nil).should eq("target != null")
    E::Conditions.from_blackboard("target", "missing", nil).should eq("target == null")
    E::Conditions.from_blackboard("enemy.pos", "exists", nil).should eq("`enemy.pos` != null")
    E::Conditions.from_blackboard("health", "eq", nil).should eq("false")
    E::Conditions.from_blackboard("spot", "eq", JSON.parse("[1, 2, 3]")).should eq("spot != null and spot == vec3(1.0, 2.0, 3.0)")
    expect_raises(E::Error, /operator/) { E::Conditions.from_blackboard("health", "between", nil) }
  end

  it "evaluates converted conditions like the blackboard does" do
    schema = E::Schema.new
    schema.variable "health", "Int?"
    schema.variable "`enemy.pos`", "Vec3?"
    source = E::Conditions.from_blackboard("health", "lt", JSON::Any.new(30_i64))
    program = E.compile(source, schema)
    env = E::HashEnvironment.new
    program.bool(env).should be_false
    env["health"] = 20
    program.bool(env).should be_true
    env["health"] = 40
    program.bool(env).should be_false
    E.compile(E::Conditions.from_blackboard("enemy.pos", "exists", nil), schema).bool(env).should be_false
  end

  it "drops the null guard for keys the schema says are always present" do
    schema = E::Schema.new
    schema.variable "health", "Int"
    E.compile(E::Conditions.from_blackboard("health", "lt", JSON::Any.new(30_i64)), schema).folded_source
      .should eq("health < 30")
  end
end

describe "JSON values" do
  it "reads scene-data encodings by type" do
    schema = test_schema
    E.from_json(JSON.parse("3"), E::Type::FLOAT).should eq(3.0)
    E.from_json(JSON.parse("[1, 2]"), E::Type::VEC2).should eq(Garnet::Math::Vec2.new(1, 2))
    E.from_json(JSON.parse("[1, 2, 3]"), E::Type::VEC3).should eq(Garnet::Math::Vec3.new(1, 2, 3))
    E.from_json(JSON.parse("[1, 0, 0]"), E::Type::COLOR).should eq(Garnet::Color.new(1, 0, 0, 1))
    E.from_json(JSON.parse(%("ice")), schema.enums["damage"]).should eq(E::EnumValue.new("damage", "ice"))
    E.from_json(JSON.parse("[1, null]"), E::Type.list(E::Type::INT.or_null)).should eq([1_i64, nil])
    E.from_json(JSON.parse("null"), E::Type::INT.or_null).should be_nil
    error = expect_raises(E::Error) { E.from_json(JSON.parse(%("x")), E::Type::INT, "items.sword.price") }
    {error.code, error.path, error.expected, error.actual}.should eq({"invalid_value", "items.sword.price", "Int", %("x")})
    expect_raises(E::Error) { E.from_json(JSON.parse("null"), E::Type::INT) }
    expect_raises(E::Error) { E.from_json(JSON.parse(%("lava")), schema.enums["damage"]) }
    expect_raises(E::Error) { E.from_json(JSON.parse("[1, \"a\"]"), E::Type.list(E::Type::INT)) }
  end

  it "writes values back in the same encodings" do
    E.to_json_any(Garnet::Math::Vec2.new(1, 2)).to_json.should eq("[1.0,2.0]")
    E.to_json_any(E::EnumValue.new("damage", "ice")).to_json.should eq(%("ice"))
    E.to_json_any([1_i64, nil] of E::Value).to_json.should eq("[1,null]")
    E.to_json_any(Garnet::Color.new(1, 0, 0, 1)).to_json.should eq("[1.0,0.0,0.0,1.0]")
  end

  it "converts host values" do
    E.value(3).should eq(3_i64)
    E.value(2.5_f32).should eq(2.5)
    E.value([1, [2.5]]).should eq([1_i64, [2.5] of E::Value] of E::Value)
    expect_raises(ArgumentError) { E.value(:symbol) }
  end
end
