require "./spec_helper"

describe "dependencies" do
  it "lists the variables a program reads" do
    program = E.compile("round(price * rate) + (hp ?? cost) + scores[0]", test_schema)
    program.dependencies.map(&.key).should eq(["price", "rate", "hp", "cost", "scores"])
    program.functions.should eq(["round"])
  end

  it "extracts candidate references without a schema" do
    E.parse("a.b.c + f(x.y)[0] + vec2(1, 2).x + items.`iron-axe`.price").references.map(&.key)
      .should eq(["a.b.c", "x.y", "items.`iron-axe`.price"])
  end
end

describe E::DependencyGraph do
  it "orders nodes after what they read" do
    graph = E::DependencyGraph.new
    graph.set("profit", ["sell_price", "cost"])
    graph.set("sell_price", ["price"])
    graph.set("margin", ["profit", "sell_price"])
    graph.order.should eq(["sell_price", "profit", "margin"])
    graph.dependencies("profit").should eq(["sell_price", "cost"])
    graph.dependents("sell_price").should eq(["profit", "margin"])
    graph.nodes.should eq(["profit", "sell_price", "margin"])
  end

  it "lists what to recompute when inputs change" do
    graph = E::DependencyGraph.new
    graph.set("sell_price", ["price"])
    graph.set("profit", ["sell_price", "cost"])
    graph.set("label", ["name"])
    graph.affected(["price"]).should eq(["sell_price", "profit"])
    graph.affected(["cost", "name"]).should eq(["profit", "label"])
    graph.affected(["sell_price"]).should eq(["profit"])
    graph.affected(["unrelated"]).should be_empty
  end

  it "finds cycles" do
    graph = E::DependencyGraph.new
    graph.set("a", ["b"])
    graph.set("b", ["c"])
    graph.set("c", ["a"])
    graph.set("d", ["d"])
    graph.set("e", ["a"])
    graph.cycles.should eq([["a", "b", "c"], ["d"]])
    error = expect_raises(E::Error) { graph.order }
    error.code.should eq("cycle")
    error.actual.should eq("a -> b -> c -> a")
    expect_raises(E::Error, /cycle/) { graph.affected(["b"]) }
    graph.remove("c")
    graph.remove("d")
    graph.cycles.should be_empty
    graph.order.should eq(["b", "a", "e"])
  end

  it "checks a formula for cycles before committing it" do
    graph = E::DependencyGraph.new
    graph.set("sell_price", ["price"])
    graph.set("profit", ["sell_price", "cost"])
    graph.cycle_with("sell_price", ["profit"]).should eq(["sell_price", "profit", "sell_price"])
    graph.cycle_with("price", ["profit"]).should eq(["price", "profit", "sell_price", "price"])
    graph.cycle_with("x", ["x"]).should eq(["x", "x"])
    graph.cycle_with("sell_price", ["cost"]).should be_nil
  end

  it "drives spreadsheet formulas from program dependencies" do
    schema = test_schema
    formulas = {"sell_price" => "round(price * 0.4)", "profit" => "sell_price - cost"}
    schema.variable "sell_price", "Int"
    graph = E::DependencyGraph.new
    programs = formulas.transform_values { |source| E.compile(source, schema) }
    programs.each { |name, program| graph.set(name, program.dependencies.map(&.key)) }
    env = test_env
    graph.order.each { |name| env[name] = programs[name].evaluate(env) }
    env["profit"]?.should eq(20)
    env["price"] = 200
    graph.affected(["price"]).each { |name| env[name] = programs[name].evaluate(env) }
    env["profit"]?.should eq(40)
  end
end

describe E::Memo do
  it "re-evaluates only when a dependency's revision changes" do
    program = E.compile("gold * 2 + cost", test_schema)
    env = test_env
    memo = E::Memo.new(program)
    memo.stale?(env).should be_true
    memo.value(env).should eq(280)
    memo.value(env).should eq(280)
    memo.evaluations.should eq(1)
    env["name"] = "Bea"
    memo.stale?(env).should be_false
    env["gold"] = 10
    memo.stale?(env).should be_true
    memo.value(env).should eq(60)
    memo.evaluations.should eq(2)
    memo.invalidate
    memo.value(env).should eq(60)
    memo.evaluations.should eq(3)
  end

  it "always evaluates when the environment doesn't track revisions" do
    memo = E::Memo.new(E.compile("gold + 1", test_schema))
    env = E::ProcEnvironment.new { |_| 1_i64.as(E::Value) }
    memo.value(env)
    memo.value(env)
    memo.evaluations.should eq(2)
  end
end
