module Garnet::Expression
  # Type-checks an `AST` against a `Schema`, producing typed `IR`.
  #
  # The checker keeps going after an error, giving the failed subtree the
  # `Unknown` type (which is compatible with everything) so one mistake
  # reports once. All errors are collected in `#errors`.
  #
  # Optional values are narrowed by flow: in `x != null and x > 3`, the
  # second `x` is known not to be null; likewise in the `then` branch of
  # `x != null ? x : 0`, the `else` branch of `x == null ? 0 : x`, and the
  # right side of `x == null or x > 3`.
  class Checker
    getter errors = [] of Error

    def initialize(@schema : Schema)
      @narrowed = Set(String).new
    end

    # Checks *node*; when *expected* is given, the result must convert to it.
    def check(node : AST::Node, expected : Type? = nil) : IR::Node
      ir = visit(node)
      expected ? coerce(ir, expected, "The expression") : ir
    end

    private def visit(node : AST::Node) : IR::Node
      case node
      when AST::BoolLiteral   then const(node.value?, Type::BOOL, node.span)
      when AST::IntLiteral    then const(node.value, Type::INT, node.span)
      when AST::FloatLiteral  then const(node.value, Type::FLOAT, node.span)
      when AST::StringLiteral then const(node.value, Type::STRING, node.span)
      when AST::ColorLiteral  then const(Runtime.color(node.hex), Type::COLOR, node.span)
      when AST::NullLiteral   then const(nil, Type::NULL, node.span)
      when AST::EnumLiteral   then enum_literal(node)
      when AST::Ident         then name(node)
      when AST::Member        then name(node)
      when AST::Index         then index(node)
      when AST::Call          then call(node)
      when AST::Unary         then unary(node)
      when AST::Binary        then binary(node)
      when AST::Ternary       then conditional(node.condition, node.then_branch, node.else_branch, node.span)
      when AST::ListLiteral   then list(node)
      else                         raise ArgumentError.new("Unknown node #{node.class}")
      end
    end

    private def const(value : Value, type : Type, span : Span) : IR::Node
      IR::Const.new(value, type, span)
    end

    private def unknown(span : Span) : IR::Node
      IR::Const.new(nil, Type::UNKNOWN, span)
    end

    private def fail(code : String, message : String, span : Span, expected : String? = nil, actual : String? = nil) : IR::Node
      @errors << Error.new(message, code: code, span: span, expected: expected, actual: actual)
      unknown(span)
    end

    private def enum_literal(node : AST::EnumLiteral) : IR::Node
      type = @schema.enum?(node.enum_name)
      unless type
        hint = Levenshtein.find(node.enum_name, @schema.enums.keys).try { |name| "; did you mean `#{name}`?" }
        return fail("unknown_enum", "Unknown enum `#{node.enum_name}`#{hint}", node.span, actual: node.enum_name)
      end
      unless type.options.includes?(node.option)
        return fail("unknown_option", "`#{node.option}` isn't an option of enum `#{node.enum_name}`", node.span,
          expected: type.options.join(", "), actual: node.option)
      end
      const(EnumValue.new(node.enum_name, node.option), type, node.span)
    end

    # A name or dotted chain: the longest declared prefix becomes a variable
    # reference, and the remaining segments are members of its value.
    private def name(node : AST::Node) : IR::Node
      nodes = [] of AST::Node
      cursor = node.as(AST::Node)
      while cursor.is_a?(AST::Member)
        nodes.unshift(cursor)
        cursor = cursor.target
      end
      unless cursor.is_a?(AST::Ident)
        # A member of something other than a name, such as `vec2(1, 2).x`.
        raise ArgumentError.new("Expected a member access") unless node.is_a?(AST::Member)
        return member(visit(node.target), node.name, node.span)
      end
      nodes.unshift(cursor)
      segments = AST.chain(node) || raise ArgumentError.new("Expected a name")
      path = Path.new(segments)
      segments.size.downto(1) do |count|
        prefix = path.prefix(count)
        if type = @schema.lookup(prefix)
          ir = reference(prefix, type, nodes[count - 1].span)
          (count...segments.size).each { |i| ir = member(ir, segments[i], nodes[i].span) }
          return ir
        end
      end
      hint = @schema.suggest_variable(path.key).try { |suggestion| "; did you mean `#{suggestion}`?" }
      fail("unknown_variable", "Unknown variable `#{path.key}`#{hint}", node.span, actual: path.key)
    end

    private def reference(path : Path, type : Type, span : Span) : IR::Node
      if type.optional? && @narrowed.includes?(path.key)
        IR::Ref.new(path, type.non_null, span, unwrap: true)
      else
        IR::Ref.new(path, type, span)
      end
    end

    MEMBERS = {
      Type::Kind::Vec2  => %w[x y],
      Type::Kind::Vec3  => %w[x y z],
      Type::Kind::Color => %w[r g b a],
    }

    private def member(target : IR::Node, name : String, span : Span) : IR::Node
      type = target.type
      return unknown(span) if type.unknown?
      return optional(target, "`.#{name}`") if type.optional?
      members = MEMBERS[type.kind]?
      unless members && members.includes?(name)
        return fail("unknown_member", "#{type} has no member `#{name}`", span,
          expected: members ? members.join(", ") : "no members", actual: name)
      end
      IR::Component.new(target, name, target.span.to(span))
    end

    private def index(node : AST::Index) : IR::Node
      target = visit(node.target)
      position = visit(node.index)
      return unknown(node.span) if target.type.unknown?
      return optional(target, "indexing") if target.type.optional?
      unless target.type.kind.list?
        return fail("type_mismatch", "Only lists can be indexed, not #{target.type}", node.target.span,
          expected: "List", actual: target.type.to_s)
      end
      position = coerce(position, Type::INT, "A list index")
      IR::Index.new(target, position, target.type.element!, node.span)
    end

    private def call(node : AST::Call) : IR::Node
      name = node.callee.key
      functions = @schema.functions
      if name == "if" && !functions.has?("if")
        unless node.args.size == 3
          return fail("invalid_arguments", "`if` takes a condition and two values", node.span,
            expected: "if(Bool, T, T) -> T", actual: "#{node.args.size} arguments")
        end
        return conditional(node.args[0], node.args[1], node.args[2], node.span)
      end
      overloads = functions[name]?
      unless overloads
        node.args.each { |arg| visit(arg) }
        hint = @schema.suggest_function(name).try { |suggestion| "; did you mean `#{suggestion}`?" }
        return fail("unknown_function", "Unknown function `#{name}`#{hint}", node.span, actual: name)
      end
      args = node.args.map { |arg| visit(arg) }
      types = args.map(&.type)
      overloads.each do |function|
        if signature = function.typer.call(types)
          coerced = args.zip(signature.params).map { |arg, param| coerce(arg, param, "An argument of `#{name}`") }
          return IR::Call.new(function, coerced, signature.result, node.span)
        end
      end
      return unknown(node.span) if types.any?(&.contains_unknown?)
      actual = "#{name}(#{types.join(", ")})"
      expected = overloads.map(&.description).join(" or ")
      if types.any?(&.optional?) && overloads.any?(&.typer.call(types.map(&.non_null)))
        return fail("optional_not_handled", "`#{name}` doesn't accept optional arguments; handle null with `??` or `!= null` first",
          node.span, expected: expected, actual: actual)
      end
      fail("invalid_arguments", "No overload of `#{name}` accepts (#{types.join(", ")})", node.span, expected: expected, actual: actual)
    end

    private def unary(node : AST::Unary) : IR::Node
      operand = visit(node.operand)
      type = operand.type
      return unknown(node.span) if type.unknown?
      if node.op == "not"
        return IR::Unary.new(IR::Unary::Op::Not, coerce(operand, Type::BOOL, "The operand of `not`"), Type::BOOL, node.span)
      end
      return optional(operand, "`-`") if type.optional?
      op = case type.kind
           when .int?   then IR::Unary::Op::NegInt
           when .float? then IR::Unary::Op::NegFloat
           when .vec2?  then IR::Unary::Op::NegVec2
           when .vec3?  then IR::Unary::Op::NegVec3
           end
      return fail("type_mismatch", "Can't negate #{type}", node.span, expected: "a number or vector", actual: type.to_s) unless op
      IR::Unary.new(op, operand, type, node.span)
    end

    private def binary(node : AST::Binary) : IR::Node
      case node.op
      when "and", "or"          then logic(node)
      when "??"                 then coalesce(node)
      when "==", "!="           then equality(node)
      when "<", "<=", ">", ">=" then ordering(node)
      else                           arithmetic(node)
      end
    end

    private def logic(node : AST::Binary) : IR::Node
      conjunction = node.op == "and"
      left = coerce(visit(node.left), Type::BOOL, "The left side of `#{node.op}`")
      right = narrowed(facts(left, conjunction)) { coerce(visit(node.right), Type::BOOL, "The right side of `#{node.op}`") }
      IR::Logic.new(conjunction, left, right, node.span)
    end

    private def coalesce(node : AST::Binary) : IR::Node
      left = visit(node.left)
      right = visit(node.right)
      return unknown(node.span) if left.type.unknown? || right.type.unknown?
      return right if left.type.null?
      result = unify(left.type.non_null, right.type)
      unless result
        return fail("type_mismatch", "Both sides of `??` need the same type", node.right.span,
          expected: left.type.non_null.to_s, actual: right.type.to_s)
      end
      left = coerce(left, result.or_null, "The left side of `??`")
      right = coerce(right, result, "The right side of `??`")
      IR::Coalesce.new(left, right, result, node.span)
    end

    private def equality(node : AST::Binary) : IR::Node
      negate = node.op == "!="
      op = negate ? IR::Compare::Op::Ne : IR::Compare::Op::Eq
      left = visit(node.left)
      right = visit(node.right)
      return unknown(node.span) if left.type.unknown? || right.type.unknown?
      return const(!negate, Type::BOOL, node.span) if left.type.null? && right.type.null?
      return IR::IsNull.new(left, negate, node.span) if right.type.null?
      return IR::IsNull.new(right, negate, node.span) if left.type.null?
      right = coerce(right, left.type.non_null) if left.type.kind.enum? && right.type.kind.string? && right.is_a?(IR::Const)
      left = coerce(left, right.type.non_null) if right.type.kind.enum? && left.type.kind.string? && left.is_a?(IR::Const)
      enum_and_string = {left.type.kind, right.type.kind}.in?({Type::Kind::Enum, Type::Kind::String}, {Type::Kind::String, Type::Kind::Enum})
      if enum_and_string || !unify(left.type, right.type)
        return fail("type_mismatch", "Can't compare #{left.type} with #{right.type}", node.span,
          expected: left.type.to_s, actual: right.type.to_s)
      end
      mode = IR::Compare::Mode::Exact
      if !left.type.optional? && !right.type.optional?
        if left.type.kind.int? && right.type.kind.int?
          mode = IR::Compare::Mode::Int
        elsif left.type.numeric? && right.type.numeric?
          mode = IR::Compare::Mode::Float
          left = coerce(left, Type::FLOAT)
          right = coerce(right, Type::FLOAT)
        elsif left.type.kind.string? && right.type.kind.string?
          mode = IR::Compare::Mode::String
        end
      end
      IR::Compare.new(op, mode, left, right, node.span)
    end

    ORDERINGS = {"<" => IR::Compare::Op::Lt, "<=" => IR::Compare::Op::Le, ">" => IR::Compare::Op::Gt, ">=" => IR::Compare::Op::Ge}

    private def ordering(node : AST::Binary) : IR::Node
      left = visit(node.left)
      right = visit(node.right)
      return unknown(node.span) if left.type.unknown? || right.type.unknown?
      return optional(left, "`#{node.op}`") if left.type.optional?
      return optional(right, "`#{node.op}`") if right.type.optional?
      op = ORDERINGS[node.op]
      if left.type.kind.int? && right.type.kind.int?
        IR::Compare.new(op, IR::Compare::Mode::Int, left, right, node.span)
      elsif left.type.numeric? && right.type.numeric?
        IR::Compare.new(op, IR::Compare::Mode::Float, coerce(left, Type::FLOAT), coerce(right, Type::FLOAT), node.span)
      elsif left.type.kind.string? && right.type.kind.string?
        IR::Compare.new(op, IR::Compare::Mode::String, left, right, node.span)
      else
        fail("not_comparable", "Can't order #{left.type} and #{right.type}", node.span,
          expected: "two numbers or two strings", actual: "#{left.type} #{node.op} #{right.type}")
      end
    end

    alias ArithOp = IR::Arith::Op

    ARITHMETIC_EXPECTED = {
      "+"  => "two numbers, two strings or two vectors of the same size",
      "-"  => "two numbers or two vectors of the same size",
      "*"  => "two numbers, or a vector and a number",
      "/"  => "two numbers, or a vector and a number",
      "//" => "two numbers",
      "%"  => "two numbers",
      "^"  => "two numbers",
    }

    private def arithmetic(node : AST::Binary) : IR::Node
      left = visit(node.left)
      right = visit(node.right)
      return unknown(node.span) if left.type.unknown? || right.type.unknown?
      return optional(left, "`#{node.op}`") if left.type.optional?
      return optional(right, "`#{node.op}`") if right.type.optional?
      l, r = left.type.kind, right.type.kind
      ints = l.int? && r.int?
      numbers = left.type.numeric? && right.type.numeric?
      result = case node.op
               when "+"
                 if ints
                   {ArithOp::AddInt, left, right, Type::INT}
                 elsif numbers
                   floats(ArithOp::AddFloat, left, right)
                 elsif l.string? && r.string?
                   {ArithOp::AddString, left, right, Type::STRING}
                 elsif l.vec2? && r.vec2?
                   {ArithOp::AddVec2, left, right, Type::VEC2}
                 elsif l.vec3? && r.vec3?
                   {ArithOp::AddVec3, left, right, Type::VEC3}
                 end
               when "-"
                 if ints
                   {ArithOp::SubInt, left, right, Type::INT}
                 elsif numbers
                   floats(ArithOp::SubFloat, left, right)
                 elsif l.vec2? && r.vec2?
                   {ArithOp::SubVec2, left, right, Type::VEC2}
                 elsif l.vec3? && r.vec3?
                   {ArithOp::SubVec3, left, right, Type::VEC3}
                 end
               when "*"
                 if ints
                   {ArithOp::MulInt, left, right, Type::INT}
                 elsif numbers
                   floats(ArithOp::MulFloat, left, right)
                 elsif (l.vec2? || l.vec3?) && right.type.numeric?
                   {l.vec2? ? ArithOp::ScaleVec2 : ArithOp::ScaleVec3, left, coerce(right, Type::FLOAT), left.type}
                 elsif (r.vec2? || r.vec3?) && left.type.numeric?
                   {r.vec2? ? ArithOp::ScaleVec2 : ArithOp::ScaleVec3, right, coerce(left, Type::FLOAT), right.type}
                 end
               when "/"
                 if numbers
                   floats(ArithOp::DivFloat, left, right)
                 elsif (l.vec2? || l.vec3?) && right.type.numeric?
                   {l.vec2? ? ArithOp::DivVec2 : ArithOp::DivVec3, left, coerce(right, Type::FLOAT), left.type}
                 end
               when "//"
                 ints ? {ArithOp::FloorDivInt, left, right, Type::INT} : (numbers ? floats(ArithOp::FloorDivFloat, left, right) : nil)
               when "%"
                 ints ? {ArithOp::ModInt, left, right, Type::INT} : (numbers ? floats(ArithOp::ModFloat, left, right) : nil)
               when "^"
                 floats(ArithOp::Pow, left, right) if numbers
               end
      unless result
        return fail("type_mismatch", "Can't apply `#{node.op}` to #{left.type} and #{right.type}", node.span,
          expected: ARITHMETIC_EXPECTED[node.op], actual: "#{left.type} #{node.op} #{right.type}")
      end
      op, first, second, type = result
      IR::Arith.new(op, first, second, type, node.span)
    end

    private def floats(op : IR::Arith::Op, left : IR::Node, right : IR::Node) : Tuple(IR::Arith::Op, IR::Node, IR::Node, Type)
      {op, coerce(left, Type::FLOAT), coerce(right, Type::FLOAT), Type::FLOAT}
    end

    private def conditional(condition_node : AST::Node, then_node : AST::Node, else_node : AST::Node, span : Span) : IR::Node
      condition = coerce(visit(condition_node), Type::BOOL, "The condition")
      then_branch = narrowed(facts(condition, true)) { visit(then_node) }
      else_branch = narrowed(facts(condition, false)) { visit(else_node) }
      return unknown(span) if then_branch.type.unknown? || else_branch.type.unknown?
      type = unify(then_branch.type, else_branch.type)
      unless type
        return fail("type_mismatch", "The two branches have different types", else_node.span,
          expected: then_branch.type.to_s, actual: else_branch.type.to_s)
      end
      IR::Ternary.new(condition, coerce(then_branch, type), coerce(else_branch, type), type, span)
    end

    private def list(node : AST::ListLiteral) : IR::Node
      items = node.items.map { |item| visit(item) }
      element = Type::UNKNOWN
      items.each do |item|
        next if item.type.unknown?
        if unified = unify(element, item.type)
          element = unified
        else
          return fail("type_mismatch", "List items need the same type", item.span,
            expected: element.to_s, actual: item.type.to_s)
        end
      end
      IR::ListNode.new(items.map { |item| coerce(item, element) }, Type.list(element), node.span)
    end

    # Converts *ir* to *target*, inserting `ToFloat`, turning a string
    # literal into an enum option, or converting a list literal element by
    # element. Reports an error when no conversion applies.
    private def coerce(ir : IR::Node, target : Type, context : String = "The value") : IR::Node
      from = ir.type
      return ir if from.unknown? || target.unknown? || from == target
      if from.null?
        return const(nil, target, ir.span) if target.optional?
        return fail("type_mismatch", "#{context} can't be null", ir.span, expected: target.to_s, actual: "null")
      end
      return optional(ir, context.downcase, target) if from.optional? && !target.optional?
      f, t = from.non_null, target.non_null
      return ir if f == t || t.unknown?
      if f.kind.int? && t.kind.float?
        if ir.is_a?(IR::Const) && (value = ir.value).is_a?(Int64)
          return const(value.to_f64, from.optional? ? Type::FLOAT.or_null : Type::FLOAT, ir.span)
        end
        return IR::ToFloat.new(ir, ir.span)
      end
      if f.kind.string? && t.kind.enum?
        unless ir.is_a?(IR::Const) && (text = ir.value).is_a?(String)
          return fail("type_mismatch", "Only a string literal converts to #{t}", ir.span, expected: t.to_s, actual: f.to_s)
        end
        unless t.options.includes?(text)
          return fail("unknown_option", "#{text.inspect} isn't an option of enum `#{t.enum_name}`", ir.span,
            expected: t.options.join(", "), actual: text)
        end
        return const(EnumValue.new(t.enum_name!, text), t, ir.span)
      end
      if f.kind.list? && t.kind.list? && ir.is_a?(IR::ListNode)
        element = t.element!
        items = ir.items.map { |item| coerce(item, element, context) }
        return IR::ListNode.new(items, Type.list(element), ir.span)
      end
      fail("type_mismatch", "#{context} must be #{target}, not #{from}", ir.span, expected: target.to_s, actual: from.to_s)
    end

    private def optional(ir : IR::Node, use : String, target : Type? = nil) : IR::Node
      if ir.type.null?
        return fail("type_mismatch", "null can't be used with #{use}", ir.span, expected: target.try(&.to_s), actual: "null")
      end
      expected = (target || ir.type.non_null).to_s
      fail("optional_not_handled", "#{ir.to_source} may be null (#{ir.type}); handle it with `??` or `!= null` before #{use}",
        ir.span, expected: expected, actual: ir.type.to_s)
    end

    # The type both *a* and *b* convert to, or `nil`.
    private def unify(a : Type, b : Type) : Type?
      return b if a.unknown?
      return a if b.unknown?
      return b.or_null if a.null?
      return a.or_null if b.null?
      optional = a.optional? || b.optional?
      x, y = a.non_null, b.non_null
      type = if x == y
               x
             elsif (x.kind.int? || x.kind.float?) && (y.kind.int? || y.kind.float?)
               Type::FLOAT
             elsif x.kind.enum? && y.kind.string?
               x
             elsif x.kind.string? && y.kind.enum?
               y
             elsif x.kind.list? && y.kind.list?
               unify(x.element!, y.element!).try { |element| Type.list(element) }
             end
      type && optional ? type.or_null : type
    end

    # Variables known not to be null when *ir* evaluates to *truthy*.
    private def facts(ir : IR::Node, truthy : Bool) : Array(String)
      case ir
      when IR::IsNull
        operand = ir.operand
        operand.is_a?(IR::Ref) && ir.negate? == truthy ? [operand.path.key] : [] of String
      when IR::Logic
        if ir.conjunction? == truthy
          facts(ir.left, truthy) + facts(ir.right, truthy)
        else
          [] of String
        end
      when IR::Unary
        ir.op.not? ? facts(ir.operand, !truthy) : [] of String
      else
        [] of String
      end
    end

    private def narrowed(keys : Array(String), &)
      added = keys.reject { |key| @narrowed.includes?(key) }.uniq!
      added.each { |key| @narrowed << key }
      begin
        yield
      ensure
        added.each { |key| @narrowed.delete(key) }
      end
    end
  end
end
