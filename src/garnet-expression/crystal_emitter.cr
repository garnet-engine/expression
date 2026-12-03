module Garnet::Expression
  # Lowers typed `IR` to a Crystal expression, so release builds can
  # compile expressions in instead of evaluating them from data.
  #
  # The generated code calls `Runtime` for every operator with edge cases
  # (overflow, division by zero, float equality), so it behaves exactly like
  # the closure evaluator. It needs `require "garnet-expression"`.
  #
  # Variables lower through *ref*, a proc from a `Path` and its declared
  # `Type` to Crystal source producing a value of `CrystalEmitter.type_name`
  # of that type (`world.flags.gold`, say). Where the checker proved an
  # optional variable isn't null, `.not_nil!` is appended. Without *ref*,
  # variables are read from an `Environment` named *env*.
  #
  # Functions lower through their `Function#crystal`; a call to a function
  # without one raises a `not_lowerable` error.
  class CrystalEmitter
    alias RefLowering = Proc(Path, Type, String)

    RUNTIME = "::Garnet::Expression::Runtime"

    def initialize(@env : String = "env", @ref : RefLowering? = nil)
      @counter = 0
    end

    # The Crystal type of values of *type*.
    def self.type_name(type : Type) : String
      name = case type.kind
             in .unknown? then return "::Garnet::Expression::Value"
             in .null?    then return "Nil"
             in .bool?    then "Bool"
             in .int?     then "Int64"
             in .float?   then "Float64"
             in .string?  then "String"
             in .vec2?    then "::Garnet::Math::Vec2"
             in .vec3?    then "::Garnet::Math::Vec3"
             in .color?   then "::Garnet::Color"
             in .enum?    then "::Garnet::Expression::EnumValue"
             in .list?    then "Array(#{type_name(type.element!)})"
             end
      type.optional? ? "#{name}?" : name
    end

    def emit(node : IR::Node) : String
      case node
      when IR::Const     then literal(node.value, node.type)
      when IR::Ref       then reference(node)
      when IR::ToFloat   then node.type.optional? ? "(#{emit(node.operand)}).try(&.to_f64)" : "(#{emit(node.operand)}).to_f64"
      when IR::Unary     then unary(node)
      when IR::Arith     then arith(node)
      when IR::Compare   then compare(node)
      when IR::Logic     then "(#{emit(node.left)} #{node.conjunction? ? "&&" : "||"} #{emit(node.right)})"
      when IR::IsNull    then "#{node.negate? ? "!" : ""}(#{emit(node.operand)}).nil?"
      when IR::Coalesce  then "#{RUNTIME}.coalesce(#{emit(node.left)}, #{emit(node.right)})"
      when IR::Ternary   then "(#{emit(node.condition)} ? #{emit(node.then_branch)} : #{emit(node.else_branch)})"
      when IR::ListNode  then list(node.items.map { |item| emit(item) }, node.type)
      when IR::Index     then "#{RUNTIME}.index(#{emit(node.target)}, #{emit(node.index)})"
      when IR::Component then component(node)
      when IR::Call      then call(node)
      else                    raise ArgumentError.new("Unknown IR node #{node.class}")
      end
    end

    private def literal(value : Value, type : Type) : String
      case value
      when Nil   then "nil"
      when Bool  then value.to_s
      when Int64 then value == Int64::MIN ? "Int64::MIN" : (value < 0 ? "(#{value}_i64)" : "#{value}_i64")
      when Float64
        return "Float64::NAN" if value.nan?
        return (value > 0 ? "Float64::INFINITY" : "(-Float64::INFINITY)") if value.infinite?
        value < 0 ? "(#{value}_f64)" : "#{value}_f64"
      when String    then value.inspect
      when EnumValue then "::Garnet::Expression::EnumValue.new(#{value.enum_name.inspect}, #{value.option.inspect})"
      when Garnet::Math::Vec2
        "::Garnet::Math::Vec2.new(#{f32(value.x)}, #{f32(value.y)})"
      when Garnet::Math::Vec3
        "::Garnet::Math::Vec3.new(#{f32(value.x)}, #{f32(value.y)}, #{f32(value.z)})"
      when Garnet::Color
        "::Garnet::Color.new(#{f32(value.red)}, #{f32(value.green)}, #{f32(value.blue)}, #{f32(value.alpha)})"
      else
        element = type.kind.list? ? type.element! : Type::UNKNOWN
        list(value.map { |item| literal(item, element) }, Type.list(element))
      end
    end

    private def f32(value : Float32) : String
      "#{value}_f32"
    end

    private def list(items : Array(String), type : Type) : String
      "[#{items.join(", ")}] of #{CrystalEmitter.type_name(type.element || Type::UNKNOWN)}"
    end

    private def reference(node : IR::Ref) : String
      if ref = @ref
        code = ref.call(node.path, node.declared)
        return node.unwrap? ? "(#{code}).not_nil!" : code
      end
      fetch = "#{@env}.fetch(::Garnet::Expression::Path.parse(#{node.path.key.inspect}))"
      cast(fetch, node.type, node.path.key)
    end

    # Code converting *code* (a `Value`) to the Crystal type of *type*.
    private def cast(code : String, type : Type, key : String) : String
      if type.optional?
        var = fresh
        "(#{code}).try { |#{var}| #{cast_present(var, type.non_null, key)} }"
      else
        cast_present("#{RUNTIME}.present(#{code}, #{key.inspect})", type, key)
      end
    end

    private def cast_present(code : String, type : Type, key : String) : String
      case type.kind
      when .float? then "#{RUNTIME}.to_f(#{code})"
      when .enum?  then "#{RUNTIME}.to_enum(#{code}, #{type.enum_name.inspect})"
      when .list?
        var = fresh
        "(#{code}).as(Array(::Garnet::Expression::Value)).map { |#{var}| #{cast(var, type.element!, key)} }"
      else
        "(#{code}).as(#{CrystalEmitter.type_name(type)})"
      end
    end

    private def fresh : String
      @counter += 1
      "__v#{@counter}"
    end

    private def unary(node : IR::Unary) : String
      operand = emit(node.operand)
      case node.op
      in .neg_int?, .neg_vec2?, .neg_vec3? then "#{RUNTIME}.neg(#{operand})"
      in .neg_float?                       then "(-(#{operand}))"
      in .not?                             then "(!#{operand})"
      end
    end

    private def arith(node : IR::Arith) : String
      left, right = emit(node.left), emit(node.right)
      name = case node.op
             in .add_float?, .sub_float?, .mul_float?, .add_string?
               return "(#{left} #{node.op.symbol} #{right})"
             in .add_int?, .add_vec2?, .add_vec3?   then "add"
             in .sub_int?, .sub_vec2?, .sub_vec3?   then "sub"
             in .mul_int?                           then "mul"
             in .scale_vec2?, .scale_vec3?          then "scale"
             in .div_float?, .div_vec2?, .div_vec3? then "div"
             in .floor_div_int?, .floor_div_float?  then "floor_div"
             in .mod_int?, .mod_float?              then "mod"
             in .pow?                               then "pow"
             end
      "#{RUNTIME}.#{name}(#{left}, #{right})"
    end

    private def compare(node : IR::Compare) : String
      left, right = emit(node.left), emit(node.right)
      if node.mode.exact? || (node.mode.float? && (node.op.eq? || node.op.ne?))
        function = node.mode.exact? ? "equal?" : "float_eq"
        return "#{node.op.ne? ? "!" : ""}#{RUNTIME}.#{function}(#{left}, #{right})"
      end
      "(#{left} #{node.op.symbol} #{right})"
    end

    private def component(node : IR::Component) : String
      field = case node.name
              when "r" then "red"
              when "g" then "green"
              when "b" then "blue"
              when "a" then "alpha"
              else          node.name
              end
      "(#{emit(node.target)}).#{field}.to_f64"
    end

    private def call(node : IR::Call) : String
      lowering = node.function.crystal
      unless lowering
        raise Error.new("`#{node.function.name}` has no Crystal lowering", code: "not_lowerable", span: node.span,
          actual: node.function.description)
      end
      lowering.call(node.args.map { |arg| emit(arg) })
    end
  end
end
