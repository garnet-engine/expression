module Garnet::Expression
  # The built-in functions in `Functions.standard`. Each one lowers to a
  # `Runtime` call (or a `::Math` call) in generated Crystal.
  module Builtins
    RUNTIME = "::Garnet::Expression::Runtime"

    alias Vec2 = Garnet::Math::Vec2
    alias Vec3 = Garnet::Math::Vec3

    # Registers every built-in into *functions* and returns it.
    def self.install(functions : Functions) : Functions
      numeric(functions)
      math(functions)
      text(functions)
      lists(functions)
      geometry(functions)
      functions
    end

    # A lowering to `Runtime.name(args...)`.
    def self.runtime(name : String) : Function::Lowering
      Function::Lowering.new { |args| "#{RUNTIME}.#{name}(#{args.join(", ")})" }
    end

    private def self.numeric(f : Functions) : Nil
      int, float = Type::INT, Type::FLOAT
      f.register(variadic("min", "min(Int|Float, ...) -> Int|Float") { |args| args.all?(Int64) ? Runtime.min(args.map(&.as(Int64))).as(Value) : Runtime.min(args.map { |arg| Runtime.to_f(arg) }).as(Value) })
      f.register(list_reduce("min") { |list| list.first?.is_a?(Int64) ? Runtime.min(list.map(&.as(Int64))).as(Value) : Runtime.min(list.map { |item| Runtime.to_f(item) }).as(Value) })
      f.register(variadic("max", "max(Int|Float, ...) -> Int|Float") { |args| args.all?(Int64) ? Runtime.max(args.map(&.as(Int64))).as(Value) : Runtime.max(args.map { |arg| Runtime.to_f(arg) }).as(Value) })
      f.register(list_reduce("max") { |list| list.first?.is_a?(Int64) ? Runtime.max(list.map(&.as(Int64))).as(Value) : Runtime.max(list.map { |item| Runtime.to_f(item) }).as(Value) })
      f.register("clamp", [int, int, int], int, crystal: runtime("clamp")) { |a| Runtime.clamp(a[0].as(Int64), a[1].as(Int64), a[2].as(Int64)) }
      f.register("clamp", [float, float, float], float, crystal: runtime("clamp")) { |a| Runtime.clamp(a[0].as(Float64), a[1].as(Float64), a[2].as(Float64)) }
      f.register("lerp", [float, float, float], float, crystal: runtime("lerp")) { |a| Runtime.lerp(a[0].as(Float64), a[1].as(Float64), a[2].as(Float64)) }
      f.register("lerp", [Type::VEC2, Type::VEC2, float], Type::VEC2, crystal: runtime("lerp")) { |a| Runtime.lerp(a[0].as(Vec2), a[1].as(Vec2), a[2].as(Float64)) }
      f.register("lerp", [Type::VEC3, Type::VEC3, float], Type::VEC3, crystal: runtime("lerp")) { |a| Runtime.lerp(a[0].as(Vec3), a[1].as(Vec3), a[2].as(Float64)) }
      f.register("lerp", [Type::COLOR, Type::COLOR, float], Type::COLOR, crystal: runtime("lerp")) { |a| Runtime.lerp(a[0].as(Garnet::Color), a[1].as(Garnet::Color), a[2].as(Float64)) }
      f.register("round", [float], int, crystal: runtime("round")) { |a| Runtime.round(a[0].as(Float64)) }
      f.register("round", [float, int], float, crystal: runtime("round")) { |a| Runtime.round(a[0].as(Float64), a[1].as(Int64)) }
      f.register("floor", [float], int, crystal: runtime("floor")) { |a| Runtime.floor(a[0].as(Float64)) }
      f.register("ceil", [float], int, crystal: runtime("ceil")) { |a| Runtime.ceil(a[0].as(Float64)) }
      f.register("int", [float], int, crystal: runtime("int")) { |a| Runtime.int(a[0].as(Float64)) }
      f.register("float", [float], float, crystal: Function::Lowering.new { |args| "(#{args[0]})" }) { |a| a[0] }
      f.register("abs", [int], int, crystal: runtime("abs")) { |a| Runtime.abs(a[0].as(Int64)) }
      f.register("abs", [float], float, crystal: runtime("abs")) { |a| Runtime.abs(a[0].as(Float64)) }
      f.register("sign", [int], int, crystal: runtime("sign")) { |a| Runtime.sign(a[0].as(Int64)) }
      f.register("sign", [float], float, crystal: runtime("sign")) { |a| Runtime.sign(a[0].as(Float64)) }
    end

    private def self.math(f : Functions) : Nil
      float = Type::FLOAT
      f.register("pow", [float, float], float, crystal: runtime("pow")) { |a| Runtime.pow(a[0].as(Float64), a[1].as(Float64)) }
      f.register("sqrt", [float], float, crystal: stdlib("sqrt")) { |a| ::Math.sqrt(a[0].as(Float64)) }
      f.register("exp", [float], float, crystal: stdlib("exp")) { |a| ::Math.exp(a[0].as(Float64)) }
      f.register("log", [float], float, crystal: stdlib("log")) { |a| ::Math.log(a[0].as(Float64)) }
      f.register("sin", [float], float, crystal: stdlib("sin")) { |a| ::Math.sin(a[0].as(Float64)) }
      f.register("cos", [float], float, crystal: stdlib("cos")) { |a| ::Math.cos(a[0].as(Float64)) }
      f.register("tan", [float], float, crystal: stdlib("tan")) { |a| ::Math.tan(a[0].as(Float64)) }
      f.register("atan2", [float, float], float, crystal: stdlib("atan2")) { |a| ::Math.atan2(a[0].as(Float64), a[1].as(Float64)) }
    end

    private def self.text(f : Functions) : Nil
      string, bool = Type::STRING, Type::BOOL
      f.register("len", [string], Type::INT, crystal: runtime("len")) { |a| Runtime.len(a[0].as(String)) }
      f.register("lower", [string], string, crystal: method("downcase")) { |a| a[0].as(String).downcase }
      f.register("upper", [string], string, crystal: method("upcase")) { |a| a[0].as(String).upcase }
      f.register("trim", [string], string, crystal: method("strip")) { |a| a[0].as(String).strip }
      f.register("contains", [string, string], bool, crystal: runtime("contains")) { |a| Runtime.contains(a[0].as(String), a[1].as(String)) }
      f.register("starts_with", [string, string], bool, crystal: Function::Lowering.new { |args| "(#{args[0]}).starts_with?(#{args[1]})" }) { |a| a[0].as(String).starts_with?(a[1].as(String)) }
      f.register("ends_with", [string, string], bool, crystal: Function::Lowering.new { |args| "(#{args[0]}).ends_with?(#{args[1]})" }) { |a| a[0].as(String).ends_with?(a[1].as(String)) }
      f.register(Function.new("str", "str(any) -> String",
        Function::Typer.new { |args| args.size == 1 ? Function::Signature.new(args, string) : nil },
        Function::Impl.new { |a| Runtime.display(a[0]).as(Value) }, runtime("display")))
      f.register(Function.new("format", "format(String, any...) -> String",
        Function::Typer.new { |args| !args.empty? && Function.assignable?(args[0], string) ? Function::Signature.new([string] + args[1..], string) : nil },
        Function::Impl.new { |a| Runtime.format(a[0].as(String), a[1..]).as(Value) }, runtime("format")))
    end

    private def self.lists(f : Functions) : Nil
      int, float = Type::INT, Type::FLOAT
      f.register(Function.new("len", "len(List(T)) -> Int",
        Function::Typer.new { |args| args.size == 1 && list?(args[0]) ? Function::Signature.new(args, int) : nil },
        Function::Impl.new { |a| Runtime.len(a[0].as(Array(Value))).as(Value) }, runtime("len")))
      f.register(Function.new("contains", "contains(List(T), T) -> Bool",
        Function::Typer.new { |args| contains_signature(args) },
        Function::Impl.new { |a| Runtime.contains(a[0].as(Array(Value)), a[1]).as(Value) }, runtime("contains")))
      f.register("sum", [Type.list(int)], int, crystal: runtime("sum")) { |a| Runtime.sum(a[0].as(Array(Value)).map(&.as(Int64))) }
      f.register("sum", [Type.list(float)], float, crystal: runtime("sum")) { |a| Runtime.sum(a[0].as(Array(Value)).map { |item| Runtime.to_f(item) }) }
    end

    private def self.geometry(f : Functions) : Nil
      float, vec2, vec3 = Type::FLOAT, Type::VEC2, Type::VEC3
      f.register("vec2", [float, float], vec2, crystal: runtime("vec2")) { |a| Runtime.vec2(a[0].as(Float64), a[1].as(Float64)) }
      f.register("vec3", [float, float, float], vec3, crystal: runtime("vec3")) { |a| Runtime.vec3(a[0].as(Float64), a[1].as(Float64), a[2].as(Float64)) }
      f.register("rgb", [float, float, float], Type::COLOR, crystal: runtime("rgb")) { |a| Runtime.rgb(a[0].as(Float64), a[1].as(Float64), a[2].as(Float64)) }
      f.register("rgba", [float, float, float, float], Type::COLOR, crystal: runtime("rgba")) { |a| Runtime.rgba(a[0].as(Float64), a[1].as(Float64), a[2].as(Float64), a[3].as(Float64)) }
      f.register("length", [vec2], float, crystal: runtime("length")) { |a| Runtime.length(a[0].as(Vec2)) }
      f.register("length", [vec3], float, crystal: runtime("length")) { |a| Runtime.length(a[0].as(Vec3)) }
      f.register("normalize", [vec2], vec2, crystal: runtime("normalize")) { |a| Runtime.normalize(a[0].as(Vec2)) }
      f.register("normalize", [vec3], vec3, crystal: runtime("normalize")) { |a| Runtime.normalize(a[0].as(Vec3)) }
      f.register("distance", [vec2, vec2], float, crystal: runtime("distance")) { |a| Runtime.distance(a[0].as(Vec2), a[1].as(Vec2)) }
      f.register("distance", [vec3, vec3], float, crystal: runtime("distance")) { |a| Runtime.distance(a[0].as(Vec3), a[1].as(Vec3)) }
      f.register("dot", [vec2, vec2], float, crystal: runtime("dot")) { |a| Runtime.dot(a[0].as(Vec2), a[1].as(Vec2)) }
      f.register("dot", [vec3, vec3], float, crystal: runtime("dot")) { |a| Runtime.dot(a[0].as(Vec3), a[1].as(Vec3)) }
    end

    # `min`/`max` over one or more numbers: `Int` when all are `Int`, else `Float`.
    private def self.variadic(name : String, description : String, &impl : Array(Value) -> Value) : Function
      typer = Function::Typer.new do |args|
        next if args.empty? || !args.all? { |arg| arg.unknown? || arg.numeric? }
        type = args.all? { |arg| arg.unknown? || arg.kind.int? } ? Type::INT : Type::FLOAT
        Function::Signature.new(Array.new(args.size, type), type)
      end
      Function.new(name, description, typer, impl, Function::Lowering.new { |args| "#{RUNTIME}.#{name}([#{args.join(", ")}])" })
    end

    # `min`/`max` of a list of numbers.
    private def self.list_reduce(name : String, &impl : Array(Value) -> Value) : Function
      typer = Function::Typer.new do |args|
        next unless args.size == 1 && list?(args[0])
        element = args[0].element!
        next unless element.unknown? || element.numeric?
        result = element.kind.int? ? Type::INT : Type::FLOAT
        Function::Signature.new(args, result)
      end
      wrapped = Function::Impl.new { |args| impl.call(args[0].as(Array(Value))) }
      Function.new(name, "#{name}(List(Int|Float)) -> Int|Float", typer, wrapped, runtime(name))
    end

    private def self.contains_signature(args : Array(Type)) : Function::Signature?
      return unless args.size == 2 && list?(args[0])
      element = args[0].element!
      item = args[1]
      if Function.assignable?(item, element)
        Function::Signature.new([args[0], element], Type::BOOL)
      elsif item.numeric? && element.numeric?
        Function::Signature.new(args, Type::BOOL)
      end
    end

    private def self.list?(type : Type) : Bool
      type.kind.list? && !type.optional?
    end

    private def self.stdlib(name : String) : Function::Lowering
      Function::Lowering.new { |args| "::Math.#{name}(#{args.join(", ")})" }
    end

    private def self.method(name : String) : Function::Lowering
      Function::Lowering.new { |args| "(#{args[0]}).#{name}" }
    end
  end
end
