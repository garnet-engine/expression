require "./spec_helper"

describe E::Program do
  describe "evaluation" do
    it "evaluates arithmetic with Int and Float semantics" do
      evaluate("1 + 2 * 3").should eq(7)
      evaluate("price - cost").should eq(110)
      evaluate("7 / 2").should eq(3.5)
      evaluate("7 // 2").should eq(3)
      evaluate("-7 // 2").should eq(-4)
      evaluate("-7 % 3").should eq(2)
      evaluate("7 % -3").should eq(-2)
      evaluate("-7.5 % 2").should eq(0.5)
      evaluate("7.5 // 2").should eq(3.0)
      evaluate("2 ^ 10").should eq(1024.0)
      evaluate("-2 ^ 2").should eq(-4.0)
      evaluate("2 ^ 3 ^ 2").should eq(512.0)
      evaluate("gold * rate").should eq(30.0)
      evaluate("name + \" the Brave\"").should eq("Aria the Brave")
    end

    it "evaluates comparisons and logic" do
      evaluate("gold >= 50 and not met_aria").should be_true
      evaluate("gold > 500 or met_aria").should be_false
      evaluate("0.1 + 0.2 == 0.3").should be_true
      evaluate("1 == 1.0000001").should be_true
      evaluate("1 == 1.01").should be_false
      evaluate("name < \"Bob\"").should be_true
      evaluate("kind == damage::ice").should be_true
      evaluate("kind != \"fire\"").should be_true
      evaluate("scores == [3, 9, 4]").should be_true
      evaluate("weights == [0.5, 1.5]").should be_true
      evaluate("pos == vec2(3, 4)").should be_true
      evaluate("hp == null").should be_true
      evaluate("speed == 2.5").should be_true
      evaluate("hp == speed").should be_false
      evaluate("null == null").should be_true
    end

    it "short-circuits and, or, ternaries and ??" do
      evaluate("met_aria and 1 // (cost - 40) == 1").should be_false
      evaluate("not met_aria or 1 // (gold - gold) == 1").should be_true
      evaluate("met_aria ? 1 // (cost - 40) : 2").should eq(2)
      evaluate("speed ?? 1 // (cost - 40)").should eq(2.5)
    end

    it "handles optionals with ?? and narrowing" do
      evaluate("hp ?? 10").should eq(10)
      evaluate("hp != null and hp > 3").should be_false
      evaluate("speed != null ? speed * 2 : 0").should eq(5.0)
      evaluate("target != null ? target.z : 0").should eq(3.0)
      evaluate("nickname ?? name").should eq("Aria")
      evaluate("hp ?? speed").should eq(2.5)
      env = test_env
      env["hp"] = 7
      evaluate("hp ?? 2.5", env).should eq(7.0)
      evaluate("hp != null and hp > 3", env).should be_true
    end

    it "reads members, indices, lists and colors" do
      evaluate("pos.x + pos.y").should eq(7.0)
      evaluate("player.position.y").should eq(1.0)
      evaluate("tint.g").should eq(0.5)
      evaluate("scores[1]").should eq(9)
      evaluate("[scores[0], 1][1]").should eq(1)
      evaluate("[1, 2.5]").should eq([1.0, 2.5])
      evaluate("vec2(1, 2).y").should eq(2.0)
      evaluate("pos * 2").should eq(Garnet::Math::Vec2.new(6, 8))
      evaluate("2 * pos - vec2(1, 1)").should eq(Garnet::Math::Vec2.new(5, 7))
      evaluate("-player.position").should eq(Garnet::Math::Vec3.new(0, -1, 0))
      evaluate("player.position / 2").should eq(Garnet::Math::Vec3.new(0, 0.5, 0))
      evaluate("#ffffff").should eq(Garnet::Color.new(1, 1, 1, 1))
      evaluate("#ffffff00").as(Garnet::Color).alpha.should eq(0)
      evaluate("items.`iron-axe`.price").should eq(90)
      evaluate("damage::poison").should eq(E::EnumValue.new("damage", "poison"))
    end

    it "accepts compatible host values" do
      env = test_env
      env["rate"] = 2
      evaluate("rate * 1.5", env).should eq(3.0)
      env["weights"] = [1, 2]
      evaluate("weights", env).should eq([1.0, 2.0])
      env["kind"] = E::EnumValue.new("damage", "fire")
      evaluate("kind == damage::fire", env).should be_true
    end

    it "evaluates through a ProcEnvironment" do
      env = E::ProcEnvironment.new { |path| path.key == "gold" ? 5_i64.as(E::Value) : test_env.fetch(path) }
      evaluate("gold * 2", env).should eq(10)
    end

    it "offers typed accessors" do
      program = E.compile("gold > 100", test_schema)
      program.bool(test_env).should be_true
      E.compile("gold", test_schema).int(test_env).should eq(120)
      E.compile("gold", test_schema).float(test_env).should eq(120.0)
      E.compile("name", test_schema).string(test_env).should eq("Aria")
      expect_raises(ArgumentError, /not Int/) { program.int(test_env) }
      expect_raises(ArgumentError, /not Float/) { program.float(test_env) }
    end
  end

  describe "evaluation errors" do
    it "reports division by zero, bad indices and overflow with spans" do
      error = runtime_error("gold // (cost - 40)")
      {error.code, error.span.try(&.column)}.should eq({"division_by_zero", 1})
      runtime_error("gold % (cost - 40)").code.should eq("division_by_zero")
      runtime_error("rate / (cost - 40)").code.should eq("division_by_zero")
      runtime_error("pos / (cost - 40)").code.should eq("division_by_zero")
      error = runtime_error("scores[gold]")
      {error.code, error.expected, error.actual}.should eq({"index_out_of_range", "0..2", "120"})
      runtime_error("scores[-1 * cost]").code.should eq("index_out_of_range")
      runtime_error("gold * 9223372036854775807").code.should eq("overflow")
      runtime_error("-(gold - 9223372036854775807 - 121)").code.should eq("overflow")
      runtime_error("round(rate * 1e300)").code.should eq("overflow")
    end

    it "reports missing or mistyped environment values" do
      env = test_env
      env.delete("gold")
      error = runtime_error("gold + 1", env)
      {error.code, error.path, error.expected}.should eq({"null_value", "gold", "Int"})
      env = test_env
      env["gold"] = "lots"
      error = runtime_error("gold + 1", env)
      {error.code, error.expected, error.actual}.should eq({"invalid_value", "Int", "String"})
      env = test_env
      env["kind"] = "lava"
      runtime_error("kind == damage::fire", env).code.should eq("invalid_value")
      env = test_env
      env["scores"] = [1, "x"]
      runtime_error("len(scores)", env).code.should eq("invalid_value")
      env = test_env
      env["hp"] = nil
      env["speed"] = nil
      E.compile("hp != null and speed != null", test_schema).evaluate(env).should be_false
    end
  end

  describe "serialization" do
    it "keeps the source and prints it canonically" do
      program = E.compile("gold>=50&&!met_aria", test_schema)
      program.source.should eq("gold>=50&&!met_aria")
      program.to_source.should eq("gold >= 50 and not met_aria")
      E.compile(program.to_source, test_schema).bool(test_env).should eq(program.bool(test_env))
    end
  end
end
