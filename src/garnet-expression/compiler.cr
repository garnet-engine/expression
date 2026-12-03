module Garnet::Expression
  # Compiles typed `IR` into a tree of closures, specialized per operator
  # and operand type, for fast repeated evaluation.
  #
  # Errors raised while evaluating (division by zero, a missing variable)
  # carry the span of the node that failed.
  module Compiler
    alias Thunk = Proc(Environment, Value)

    alias Vec2 = Garnet::Math::Vec2
    alias Vec3 = Garnet::Math::Vec3

    def self.compile(node : IR::Node) : Thunk
      case node
      when IR::Const     then constant(node.value)
      when IR::Ref       then reference(node)
      when IR::ToFloat   then to_float(compile(node.operand))
      when IR::Unary     then unary(node, compile(node.operand))
      when IR::Arith     then arith(node, compile(node.left), compile(node.right))
      when IR::Compare   then compare(node, compile(node.left), compile(node.right))
      when IR::Logic     then logic(node, compile(node.left), compile(node.right))
      when IR::IsNull    then null_check(node, compile(node.operand))
      when IR::Coalesce  then coalesce(compile(node.left), compile(node.right))
      when IR::Ternary   then ternary(compile(node.condition), compile(node.then_branch), compile(node.else_branch))
      when IR::ListNode  then list(node.items.map { |item| compile(item) })
      when IR::Index     then index(node, compile(node.target), compile(node.index))
      when IR::Component then component(node, compile(node.target))
      when IR::Call      then call(node, node.args.map { |arg| compile(arg) })
      else                    raise ArgumentError.new("Unknown IR node #{node.class}")
      end
    end

    # Checks a value from the environment against the declared *type*,
    # converting `Int` to `Float` and option names to enum values.
    def self.conform(value : Value, type : Type, path : Path, unwrap : Bool = false) : Value
      if value.nil?
        return if type.optional? && !unwrap
        raise Error.new("No value for #{path.key}", code: "null_value", path: path.key, expected: type.non_null.to_s, actual: "null")
      end
      case type.kind
      when .bool?   then return value if value.is_a?(Bool)
      when .int?    then return value if value.is_a?(Int64)
      when .float?  then return value.to_f64 if value.is_a?(Float64 | Int64)
      when .string? then return value if value.is_a?(String)
      when .vec2?   then return value if value.is_a?(Vec2)
      when .vec3?   then return value if value.is_a?(Vec3)
      when .color?  then return value if value.is_a?(Garnet::Color)
      when .enum?
        option = value.is_a?(EnumValue) && value.enum_name == type.enum_name ? value.option : value.as?(String)
        if option && type.options.includes?(option)
          return value.is_a?(EnumValue) ? value : EnumValue.new(type.enum_name!, option)
        end
      when .list?
        if value.is_a?(Array)
          element = type.element!
          return value.map { |item| conform(item, element, path).as(Value) }
        end
      when .unknown?
        return value
      end
      raise Error.new("#{path.key} should be #{type.non_null}, not #{Expression.describe(value)}", code: "invalid_value",
        path: path.key, expected: type.non_null.to_s, actual: Expression.describe(value))
    end

    private def self.guard(span : Span, &)
      yield
    rescue error : Error
      raise error.at(span)
    end

    private def self.constant(value : Value) : Thunk
      Thunk.new { value }
    end

    private def self.reference(node : IR::Ref) : Thunk
      path, type, unwrap, span = node.path, node.declared, node.unwrap?, node.span
      Thunk.new { |env| guard(span) { conform(env.fetch(path), type, path, unwrap) } }
    end

    private def self.to_float(operand : Thunk) : Thunk
      Thunk.new do |env|
        value = operand.call(env)
        value.nil? ? nil : value.as(Int64).to_f64
      end
    end

    private def self.unary(node : IR::Unary, operand : Thunk) : Thunk
      span = node.span
      case node.op
      in .neg_int?   then Thunk.new { |env| guard(span) { Runtime.neg(operand.call(env).as(Int64)) } }
      in .neg_float? then Thunk.new { |env| -operand.call(env).as(Float64) }
      in .neg_vec2?  then Thunk.new { |env| Runtime.neg(operand.call(env).as(Vec2)) }
      in .neg_vec3?  then Thunk.new { |env| Runtime.neg(operand.call(env).as(Vec3)) }
      in .not?       then Thunk.new { |env| !operand.call(env).as(Bool) }
      end
    end

    private macro binary(a, b, expression)
      Thunk.new do |env|
        guard(span) do
          lhs = l.call(env).as({{ a }})
          rhs = r.call(env).as({{ b }})
          {{ expression }}
        end
      end
    end

    private def self.arith(node : IR::Arith, l : Thunk, r : Thunk) : Thunk
      span = node.span
      case node.op
      in .add_int?         then binary(Int64, Int64, Runtime.add(lhs, rhs))
      in .add_float?       then binary(Float64, Float64, lhs + rhs)
      in .add_string?      then binary(String, String, lhs + rhs)
      in .add_vec2?        then binary(Vec2, Vec2, Runtime.add(lhs, rhs))
      in .add_vec3?        then binary(Vec3, Vec3, Runtime.add(lhs, rhs))
      in .sub_int?         then binary(Int64, Int64, Runtime.sub(lhs, rhs))
      in .sub_float?       then binary(Float64, Float64, lhs - rhs)
      in .sub_vec2?        then binary(Vec2, Vec2, Runtime.sub(lhs, rhs))
      in .sub_vec3?        then binary(Vec3, Vec3, Runtime.sub(lhs, rhs))
      in .mul_int?         then binary(Int64, Int64, Runtime.mul(lhs, rhs))
      in .mul_float?       then binary(Float64, Float64, lhs * rhs)
      in .scale_vec2?      then binary(Vec2, Float64, Runtime.scale(lhs, rhs))
      in .scale_vec3?      then binary(Vec3, Float64, Runtime.scale(lhs, rhs))
      in .div_float?       then binary(Float64, Float64, Runtime.div(lhs, rhs))
      in .div_vec2?        then binary(Vec2, Float64, Runtime.div(lhs, rhs))
      in .div_vec3?        then binary(Vec3, Float64, Runtime.div(lhs, rhs))
      in .floor_div_int?   then binary(Int64, Int64, Runtime.floor_div(lhs, rhs))
      in .floor_div_float? then binary(Float64, Float64, Runtime.floor_div(lhs, rhs))
      in .mod_int?         then binary(Int64, Int64, Runtime.mod(lhs, rhs))
      in .mod_float?       then binary(Float64, Float64, Runtime.mod(lhs, rhs))
      in .pow?             then binary(Float64, Float64, Runtime.pow(lhs, rhs))
      end
    end

    private def self.compare(node : IR::Compare, l : Thunk, r : Thunk) : Thunk
      span = node.span
      case node.mode
      in .int?
        case node.op
        in .eq? then binary(Int64, Int64, lhs == rhs)
        in .ne? then binary(Int64, Int64, lhs != rhs)
        in .lt? then binary(Int64, Int64, lhs < rhs)
        in .le? then binary(Int64, Int64, lhs <= rhs)
        in .gt? then binary(Int64, Int64, lhs > rhs)
        in .ge? then binary(Int64, Int64, lhs >= rhs)
        end
      in .float?
        case node.op
        in .eq? then binary(Float64, Float64, Runtime.float_eq(lhs, rhs))
        in .ne? then binary(Float64, Float64, !Runtime.float_eq(lhs, rhs))
        in .lt? then binary(Float64, Float64, lhs < rhs)
        in .le? then binary(Float64, Float64, lhs <= rhs)
        in .gt? then binary(Float64, Float64, lhs > rhs)
        in .ge? then binary(Float64, Float64, lhs >= rhs)
        end
      in .string?
        case node.op
        in .eq? then binary(String, String, lhs == rhs)
        in .ne? then binary(String, String, lhs != rhs)
        in .lt? then binary(String, String, lhs < rhs)
        in .le? then binary(String, String, lhs <= rhs)
        in .gt? then binary(String, String, lhs > rhs)
        in .ge? then binary(String, String, lhs >= rhs)
        end
      in .exact?
        if node.op.eq?
          binary(Value, Value, Runtime.equal?(lhs, rhs))
        else
          binary(Value, Value, !Runtime.equal?(lhs, rhs))
        end
      end
    end

    private def self.logic(node : IR::Logic, l : Thunk, r : Thunk) : Thunk
      if node.conjunction?
        Thunk.new { |env| l.call(env).as(Bool) && r.call(env).as(Bool) }
      else
        Thunk.new { |env| l.call(env).as(Bool) || r.call(env).as(Bool) }
      end
    end

    private def self.null_check(node : IR::IsNull, operand : Thunk) : Thunk
      if node.negate?
        Thunk.new { |env| !operand.call(env).nil? }
      else
        Thunk.new { |env| operand.call(env).nil? }
      end
    end

    private def self.coalesce(l : Thunk, r : Thunk) : Thunk
      Thunk.new do |env|
        value = l.call(env)
        value.nil? ? r.call(env) : value
      end
    end

    private def self.ternary(condition : Thunk, yes : Thunk, no : Thunk) : Thunk
      Thunk.new { |env| condition.call(env).as(Bool) ? yes.call(env) : no.call(env) }
    end

    private def self.list(items : Array(Thunk)) : Thunk
      Thunk.new { |env| items.map { |item| item.call(env).as(Value) } }
    end

    private def self.index(node : IR::Index, target : Thunk, position : Thunk) : Thunk
      span = node.span
      Thunk.new { |env| guard(span) { Runtime.index(target.call(env).as(Array(Value)), position.call(env).as(Int64)) } }
    end

    private def self.component(node : IR::Component, target : Thunk) : Thunk
      case {node.target.type.kind, node.name}
      when {Type::Kind::Vec2, "x"}  then Thunk.new { |env| target.call(env).as(Vec2).x.to_f64 }
      when {Type::Kind::Vec2, "y"}  then Thunk.new { |env| target.call(env).as(Vec2).y.to_f64 }
      when {Type::Kind::Vec3, "x"}  then Thunk.new { |env| target.call(env).as(Vec3).x.to_f64 }
      when {Type::Kind::Vec3, "y"}  then Thunk.new { |env| target.call(env).as(Vec3).y.to_f64 }
      when {Type::Kind::Vec3, "z"}  then Thunk.new { |env| target.call(env).as(Vec3).z.to_f64 }
      when {Type::Kind::Color, "r"} then Thunk.new { |env| target.call(env).as(Garnet::Color).red.to_f64 }
      when {Type::Kind::Color, "g"} then Thunk.new { |env| target.call(env).as(Garnet::Color).green.to_f64 }
      when {Type::Kind::Color, "b"} then Thunk.new { |env| target.call(env).as(Garnet::Color).blue.to_f64 }
      when {Type::Kind::Color, "a"} then Thunk.new { |env| target.call(env).as(Garnet::Color).alpha.to_f64 }
      else                               raise ArgumentError.new("Unknown component #{node.name} of #{node.target.type}")
      end
    end

    private def self.call(node : IR::Call, args : Array(Thunk)) : Thunk
      impl, span = node.function.impl, node.span
      Thunk.new { |env| guard(span) { impl.call(args.map { |arg| arg.call(env).as(Value) }) } }
    end
  end
end
