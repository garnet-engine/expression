require "./spec_helper"

private def folded(source : String) : String
  E.compile(source, test_schema).folded_source
end

describe E::Folder do
  it "folds constant operators and pure calls" do
    folded("1 + 2 * 3").should eq("7")
    folded("round(1.5) + max(2, 9)").should eq("11")
    folded("lower(\"ABC\") + \"d\"").should eq(%("abcd"))
    folded("2 ^ 3 > 7").should eq("true")
    folded("[1, 2 + 3]").should eq("[1, 5]")
    folded("[1, 2, 3][1]").should eq("2")
    folded("vec2(1, 2).y").should eq("2.0")
    folded("price * (2 + 3)").should eq("price * 5")
    folded("price * 2.0").should eq("price * 2.0")
    E.compile("1 + 2", test_schema).constant?.should be_true
    E.compile("price + 2", test_schema).constant?.should be_false
  end

  it "keeps the checked type when a branch folds" do
    program = E.compile("true ? 1 : null", test_schema)
    program.type.to_s.should eq("Int?")
    program.ir.type.to_s.should eq("Int?")
    program.evaluate.should eq(1)
  end

  it "short-circuits and drops dead branches" do
    folded("false and met_aria").should eq("false")
    folded("true and met_aria").should eq("met_aria")
    folded("true or met_aria").should eq("true")
    folded("false or met_aria").should eq("met_aria")
    folded("met_aria and true").should eq("met_aria")
    folded("met_aria or false").should eq("met_aria")
    folded("1 < 2 ? price : cost").should eq("price")
    folded("null ?? gold").should eq("gold")
    folded("gold ?? 3").should eq("gold")
    folded("gold != null").should eq("true")
    folded("gold == null").should eq("false")
    folded("if(false, 1 // 0, gold)").should eq("gold")
    folded("true or 1 // 0 == 1").should eq("true")
  end

  it "drops dependencies that folding removes" do
    E.compile("false and met_aria or gold > 1", test_schema).dependencies.map(&.key).should eq(["gold"])
  end

  it "reports errors in live constant code at compile time" do
    error = error_of("price + 1 // 0")
    {error.code, error.span.try(&.column)}.should eq({"division_by_zero", 9})
    error_of("[1, 2][5]").code.should eq("index_out_of_range")
    error_of("9223372036854775807 + 1").code.should eq("overflow")
  end

  it "doesn't fold impure host functions" do
    schema = test_schema
    counter = 0_i64
    schema.functions.register("tick", Array(E::Type).new, E::Type::INT, pure: false) { counter += 1 }
    program = E.compile("tick() + 1", schema)
    program.constant?.should be_false
    program.evaluate.should eq(2)
    program.evaluate.should eq(3)
  end
end
