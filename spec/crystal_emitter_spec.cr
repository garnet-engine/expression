require "./spec_helper"

# Expressions lowered to Crystal, compiled and run, must give exactly what
# the evaluator gives. Each one runs against `test_env`.
CODEGEN_CASES = [
  "1 + 2 * 3", "price - cost", "7 / 2", "-7 // 2", "-7 % 3", "-7.5 % 2", "7.5 // 2", "2 ^ 10",
  "gold * rate", "-gold", "-rate", "name + \"!\"", "gold >= 50 and not met_aria", "gold > 500 or met_aria",
  "0.1 + 0.2 == 0.3", "rate != 0.25", "name < \"Bob\"", "kind == damage::ice", "kind != \"fire\"",
  "scores == [3, 9, 4]", "hp == null", "hp == speed", "hp ?? 10", "hp ?? 2.5", "speed ?? 1",
  "hp != null and hp > 3", "speed != null ? speed * 2 : 0", "target != null ? target.z : 0",
  "target == null ? 0 : target.x", "target", "hp", "nickname ?? name", "met_aria ? 1 : null",
  "pos.x + pos.y", "player.position.y", "tint.g", "scores[1]", "[scores[0], 1][1]", "[gold, 2.5]",
  "[[1], scores]", "[]", "weights", "tags", "maybe_list ?? [1]", "pos * 2", "2 * pos - vec2(1, 1)",
  "-player.position", "player.position / 2", "#ff880080", "items.`iron-axe`.price", "damage::poison",
  "kind", "weak_to ?? damage::fire", "min(3, gold, 2)", "min(3, 1.5)", "max(scores)", "min(weights)",
  "clamp(gold, 0, 100)", "clamp(rate, 0.5, 1)", "lerp(0, 10, rate)", "lerp(pos, vec2(0, 0), rate)",
  "lerp(tint, #000000, 0.5)", "round(rate * 10)", "round(3.14159, 2)", "floor(-rate)", "ceil(rate)",
  "int(-1.7)", "float(gold)", "abs(-gold)", "abs(-rate)", "sign(-gold)", "sign(rate)", "pow(2, 8)",
  "sqrt(gold)", "exp(rate) + log(rate) + sin(rate) + cos(rate) + tan(rate) + atan2(rate, 1)",
  "len(name) + len(tags)", "lower(name) + upper(name) + trim(\" x \")", "contains(name, \"ri\")",
  "contains(tags, \"boss\")", "contains(scores, 9.0)", "starts_with(name, \"Ar\") and ends_with(name, \"a\")",
  "sum(scores)", "sum(weights)", "str(gold) + str(pos) + str(tint)", "format(\"{} has {} gold\", name, gold)",
  "format(\"{} {}\", tags, hp)", "length(pos) + distance(pos, vec2(0, 0)) + dot(pos, pos)",
  "normalize(player.position)", "rgba(1, 0.5, 0.25, 0.5)", "rgb(1, 1, 1)", "vec3(1, 2, 3).z",
  "if(met_aria, gold, price)", "-9223372036854775807 - 1", "1e300 * 10",
  "gold // (cost - 40)", "scores[gold]", "gold * 9223372036854775807", "rate / (cost - 40)",
]

private def json_of(value) : String
  E.to_json_any(E.value(value)).to_json
end

private def evaluator_result(source : String) : String
  json_of(evaluate(source))
rescue error : E::Error
  "error:#{error.code}"
end

describe E::CrystalEmitter do
  it "lowers expressions to Crystal that compiles and matches the evaluator" do
    schema = test_schema
    root = Path[__DIR__].parent
    dir = root / "spec" / ".codegen"
    Dir.mkdir_p(dir)
    file = dir / "generated.cr"
    File.write(file, String.build do |io|
      io << "require \"../../src/garnet-expression\"\nrequire \"../support/fixtures\"\n\n"
      io << "module Generated\n  extend self\n\n"
      CODEGEN_CASES.each_with_index do |source, i|
        io << E.compile(source, schema).to_crystal_method("case_#{i}").gsub(/^/m, "  ") << '\n'
      end
      io << "end\n\nenv = test_env\n"
      CODEGEN_CASES.each_index do |i|
        io << "begin\n  puts E.to_json_any(E.value(Generated.case_#{i}(env))).to_json\n"
        io << "rescue error : E::Error\n  puts \"error:\#{error.code}\"\nend\n"
      end
    end)
    output = IO::Memory.new
    errors = IO::Memory.new
    status = Process.run("crystal", ["run", "--no-color", file.to_s], chdir: root.to_s, output: output, error: errors)
    status.success?.should be_true, errors.to_s + output.to_s
    lines = output.to_s.lines
    lines.size.should eq(CODEGEN_CASES.size)
    CODEGEN_CASES.each_with_index do |source, i|
      lines[i].should eq(evaluator_result(source)), "#{source}: generated #{lines[i]}, evaluator #{evaluator_result(source)}"
    end
  end

  it "writes typed methods" do
    program = E.compile("gold >= 50", test_schema)
    program.to_crystal_method("rich?").should eq(<<-CRYSTAL)
      def rich?(env : ::Garnet::Expression::Environment) : Bool
        ((::Garnet::Expression::Runtime.present(env.fetch(::Garnet::Expression::Path.parse("gold")), "gold")).as(Int64) >= 50_i64)
      end

      CRYSTAL
    E::CrystalEmitter.type_name(E::Type.parse("List(Float?)?")).should eq("Array(Float64?)?")
  end

  it "lowers variables through a host template" do
    ref = E::CrystalEmitter::RefLowering.new { |path, _type| "state.#{path.segments.join('_')}" }
    E.compile("hp != null and hp > player.stats.level", test_schema).to_crystal(ref: ref)
      .should eq("(!(state.hp).nil? && ((state.hp).not_nil! > state.player_stats_level))")
  end

  it "refuses functions without a lowering" do
    schema = test_schema
    schema.functions.register("roll", [E::Type::INT], E::Type::INT, pure: false) { |args| args[0] }
    error = expect_raises(E::Error) { E.compile("roll(6) + 1", schema).to_crystal }
    {error.code, error.actual}.should eq({"not_lowerable", "roll(Int) -> Int"})
  end
end
